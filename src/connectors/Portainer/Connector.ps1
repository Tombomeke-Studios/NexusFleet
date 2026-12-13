# The Portainer connector (K15, K27, docs/connectors.md): the second platform, Portainer CE 2.x. A host becomes an
# "agent environment" of Portainer: the Portainer agent runs on it (port 9001), and Portainer calls the agent there.
# Its installation steps are the other *.ps1 files in this folder (Register-NexusStep -Connector 'Portainer'). Api
# describes the Portainer server (Api.BaseUrl ends with /api); Portainer and PortainerAgent hold its own values.
# Every call to Portainer goes through Invoke-NexusPortainerApi (the API key in the X-API-Key header).
Register-NexusConnector -Name 'Portainer' -Description 'Portainer CE: container management with an agent on every host' `
    -ConfigSection 'Api', 'Portainer', 'PortainerAgent' -AgentSection 'PortainerAgent' -Operation @{

    # Checks that the API key may manage environments, for Connect-NexusFleet. $Context.Api is the Invoke-NexusApi splat.
    #   GET /users/me      the user of the API key; Role 1 is a Portainer administrator (2 is a standard user), and
    #                      only an administrator may create and remove environments
    #   GET /system/status the version, only for the log; a failure here changes nothing
    Connect            = {
        param([hashtable]$Context)
        $config = $Context.Config
        $me = Invoke-NexusPortainerApi -Api $Context.Api -Config $config -Method GET -Path '/users/me'
        # An address without /api answers with Portainer's web page, not with a user.
        if (-not ($me.PSObject.Properties['Username'] -and $me.PSObject.Properties['Role'])) {
            $message = "$($Context.Api.BaseUrl)/users/me did not answer like Portainer's API. Api.BaseUrl must be the " +
            "Portainer address with /api at the end, e.g. https://portainer.example.com:9443/api."
            throw [System.Management.Automation.ErrorRecord]::new(
                [System.InvalidOperationException]::new($message), 'NexusFleet.NotPortainer', 'InvalidResult', $Context.Api.BaseUrl)
        }
        if ($me.Role -ne 1) {
            $message = "The Portainer user $($me.Username) of this API key is not an administrator (role $($me.Role)); " +
            'NexusFleet creates and removes environments, which needs an administrator. Create the API key as an administrator.'
            throw [System.Management.Automation.ErrorRecord]::new(
                [System.InvalidOperationException]::new($message), 'NexusFleet.NotPlatformAdmin', 'PermissionDenied', $me.Username)
        }
        try {
            $status = Invoke-NexusPortainerApi -Api $Context.Api -Config $config -Method GET -Path '/system/status'
            Write-Verbose "Portainer $($status.Version)"
        }
        catch {
            Write-Verbose "GET /system/status failed, which changes nothing: $($_.Exception.Message)"
        }
        [pscustomobject]@{ User = $me.Username; Role = 'administrator'; Features = @(); PanelUrl = $null }
    }

    # GET /endpoints, each environment as a NexusFleet.PlatformNode. Only this block reads Portainer's own field names.
    #   Status    1 = up, 2 = down (Portainer's last look at the environment)
    #   Type      2 = an agent on Docker, the kind NexusFleet makes; 4 and 7 are Edge agents, which dial out
    GetNodes           = {
        param([hashtable]$Context)
        $api = Get-NexusApiParameter -Session $Context.Session
        $environments = @(Invoke-NexusPortainerApi -Api $api -Config $Context.Config -Method GET -Path '/endpoints?excludeSnapshots=true')
        foreach ($environment in $environments) {
            $health = switch ($environment.Status) {
                1 { 'healthy' }
                2 { 'offline' }
                default { 'unknown' }
            }
            [pscustomobject]@{
                PSTypeName  = 'NexusFleet.PlatformNode'
                Id          = $environment.Id
                Name        = $environment.Name
                Location    = $null
                Health      = $health
                LastSeen    = $null
                Maintenance = $null
                Connection  = if ($environment.Type -in 4, 7) { 'outbound' } else { 'direct' }
                Linked      = $null
                AgentUrl    = $environment.URL
                CpuPercent  = $null
                RamUsedMb   = $null
                RamTotalMb  = $null
                Problem     = @()
                Raw         = $environment
            }
        }
    }

    # DELETE /endpoints/<id>. Portainer never refuses because of what runs there: the containers keep running on the
    # host, Portainer only stops managing them.
    RemoveNode         = {
        param([hashtable]$Context)
        $api = Get-NexusApiParameter -Session $Context.Session
        $null = Invoke-NexusPortainerApi -Api $api -Config $Context.Config -Method DELETE -Path "/endpoints/$($Context.Id)"
        'Removed'
    }

    # The containers of every agent environment (GET /endpoints/<id>/docker/containers/json?all=1, Docker's API
    # through Portainer), as NexusFleet.Server objects. A server id is <environment id>:<container id>, so an action
    # knows where to send it. The Portainer agent itself is left out: stopping it would cut the environment off.
    GetServers         = {
        param([hashtable]$Context)
        $config = $Context.Config
        $api = Get-NexusApiParameter -Session $Context.Session
        $environments = @(Invoke-NexusPortainerApi -Api $api -Config $config -Method GET -Path '/endpoints?excludeSnapshots=true' |
                Where-Object { $_.Type -eq 2 -and (-not $Context.Node -or $_.Name -eq $Context.Node) })
        foreach ($environment in $environments) {
            try {
                $containers = @(Invoke-NexusPortainerApi -Api $api -Config $config -Method GET -Path "/endpoints/$($environment.Id)/docker/containers/json?all=1")
            }
            catch {
                Write-Warning "Portainer could not list the containers of $($environment.Name): $($_.Exception.Message)"
                continue
            }
            foreach ($container in $containers) {
                $name = "$(@($container.Names)[0])".TrimStart('/')
                if ($name -eq $config.PortainerAgent.ContainerName) { continue }
                if ($Context.Status -and $container.State -ne $Context.Status) { continue }
                if ($Context.Name -and $name -notlike "*$($Context.Name)*") { continue }
                [pscustomobject]@{
                    PSTypeName = 'NexusFleet.Server'
                    Id         = "$($environment.Id):$($container.Id.Substring(0, 12))"
                    Name       = $name
                    Status     = $container.State
                    Node       = $environment.Name
                    Type       = 'container'
                }
            }
        }
    }

    # One Docker action per server (POST /endpoints/<env>/docker/containers/<id>/<action>): Docker has no bulk call.
    # One answer per id: Id, Name, Success, Status, Error. A 304 means the container already is in that state, which
    # is a success. A failure is that server's answer; the next server still runs.
    InvokeServerAction = {
        param([hashtable]$Context)
        $api = Get-NexusApiParameter -Session $Context.Session
        foreach ($serverId in @($Context.Ids)) {
            $answer = [pscustomobject]@{ Id = $serverId; Name = $null; Success = $false; Status = $null; Error = $null }
            if ($serverId -notmatch '^(\d+):([0-9a-f]{12,64})$') {
                $answer.Error = "'$serverId' is not a Portainer server id (<environment id>:<container id>, as Get-NexusServer gives it)"
                $answer
                continue
            }
            $path = "/endpoints/$($Matches[1])/docker/containers/$($Matches[2])/$($Context.Action)"
            try {
                $null = Invoke-NexusPortainerApi -Api $api -Config $Context.Config -Method POST -Path $path
                $answer.Success = $true
            }
            catch {
                $caught = $_
                if ($caught.FullyQualifiedErrorId -like 'NexusApi.NotModified*') {
                    $answer.Success = $true
                    $answer.Status = 304
                }
                else {
                    $answer.Error = $caught.Exception.Message
                }
            }
            $answer
        }
    }

    # The preflight check only Portainer needs, for Test-NexusHost (Name, Test, Pass, Fail, Fix; the engine runs Test
    # on the host):
    #   AgentPort  nothing but the Portainer agent may listen on PortainerAgent.Port, or the agent cannot start
    # And a host with reach outbound fails at once: Portainer calls its agents, and an Edge agent is not supported.
    GetHostChecks      = {
        param([hashtable]$Context)
        $agent = $Context.Config.PortainerAgent
        if ($Context.HostInfo.Reach -eq 'outbound') {
            [pscustomobject]@{
                Name = 'Reach'
                Test = $null
                Pass = $null
                Fail = 'reach outbound is not supported for Portainer: Portainer calls its agents, so the host must be reachable on port ' + $agent.Port
                Fix  = "Fix: set reach to direct for this host in the inventory, and let port $($agent.Port) through to the Portainer server."
            }
            return
        }
        # Port and container name were validated by Get-NexusConfig, so they are safe in a shell test.
        $name = ConvertTo-NexusShellArgument -Value $agent.ContainerName
        [pscustomobject]@{
            Name = 'AgentPort'
            Test = "! timeout 2 bash -c '</dev/tcp/127.0.0.1/$($agent.Port)' || sudo -n docker inspect $name >/dev/null"
            Pass = "port $($agent.Port) is free, or the Portainer agent has it"
            Fail = "something else listens on port $($agent.Port), which the Portainer agent needs"
            Fix  = "Fix: stop what listens on port $($agent.Port) on this host, or choose another port with PortainerAgent.Port."
        }
    }

    # The agent's one secret for Install-NexusNode (K28): the AGENT_SECRET of the Portainer server. Passed
    # (-AgentSecret), else stored with Set-NexusAgentSecret -AgentSecret.
    GetSecrets         = {
        param([hashtable]$Context)
        $secret = $Context.Given.AgentSecret
        if (-not $secret) {
            $secret = Get-NexusStoredToken -SecretName $Context.Config.Portainer.AgentSecretName -Label 'AGENT_SECRET' `
                -StoreHint 'Set-NexusAgentSecret -AgentSecret, or pass -AgentSecret'
        }
        @{ AgentSecret = $secret }
    }
}
