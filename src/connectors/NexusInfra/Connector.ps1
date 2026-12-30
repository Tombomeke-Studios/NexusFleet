# The NexusInfra connector (K15, docs/connectors.md): the platform NexusFleet was built for. Its installation steps are
# the other files in this folder (Register-NexusStep -Connector 'NexusInfra'); the config sections below hold its values.
# The operations are what the engine asks of the platform (status, drift, removal, servers, backups), through
# Invoke-NexusPlatformOperation. Each gets one hashtable: Session, Config and its own values.
Register-NexusConnector -Name 'NexusInfra' -Description 'NexusInfra: self-hosted server panel with node agents' `
    -ConfigSection 'Api', 'Agent', 'Broker', 'Health', 'Servers', 'Backup' -Operation @{

    # Checks that the token may manage nodes, for Connect-NexusFleet. $Context.Api is the Invoke-NexusApi splat.
    #   GET /me     the account must be a platform administrator (role admin or owner)
    #   GET /users  a read-only route behind the same admin check as the node routes: 200 with the admin scope,
    #               403 without it
    #   GET /config the features of this control plane, e.g. agent-link (docs/agent-link.md), and its public address
    #               (panelUrl, PANEL_URL; NexusInfra #577). NexusInfra 0.4.0 lists none; a failure here only means "none"
    # The write scope cannot be checked without changing something: a token without it fails on the first change.
    Connect            = {
        param([hashtable]$Context)
        $api = $Context.Api
        $me = Invoke-NexusApi @api -Method GET -Path '/me'
        if ($me.platformRole -notin 'admin', 'owner') {
            $message = "The account $($me.email) is not a platform administrator (role: $($me.platformRole)); " +
            'NexusFleet manages nodes, which needs an admin or owner account.'
            throw [System.Management.Automation.ErrorRecord]::new(
                [System.InvalidOperationException]::new($message), 'NexusFleet.NotPlatformAdmin', 'PermissionDenied', $me.email)
        }

        try {
            $null = Invoke-NexusApi @api -Method GET -Path '/users'
        }
        catch {
            $caught = $_
            if ($caught.FullyQualifiedErrorId -like 'NexusApi.Forbidden*') {
                $message = 'The API token does not have the admin scope. Create a token with the scopes write and admin.'
                throw [System.Management.Automation.ErrorRecord]::new(
                    [System.InvalidOperationException]::new($message, $caught.Exception), 'NexusFleet.TokenMissingAdminScope', 'PermissionDenied', $api.BaseUrl)
            }
            throw
        }

        $features = @()
        $panelUrl = $null
        try {
            $platformConfig = Invoke-NexusApi @api -Method GET -Path '/config'
            $features = @($platformConfig.features | Where-Object { $_ })
            # Only a plain http(s) address that is not this computer's own: it is what the nodes are told.
            $offered = $platformConfig.panelUrl
            if ($offered -is [string] -and $offered -match '^https?://[^\s/]+' -and -not (Test-NexusLoopbackHost -Name ([uri]$offered).Host)) {
                $panelUrl = $offered.TrimEnd('/')
            }
        }
        catch {
            Write-Verbose "GET /config failed, so no extra features are assumed: $($_.Exception.Message)"
        }
        [pscustomobject]@{ User = $me.email; Role = $me.platformRole; Features = $features; PanelUrl = $panelUrl }
    }

    # GET /nodes, each record as a NexusFleet.PlatformNode. Only this block reads NexusInfra's own field names.
    # Takes a node into maintenance or out of it, for Update-NexusNode (K39): NexusInfra places no new servers on a
    # node in maintenance. $Context.Id is the node id, $Context.Maintenance $true or $false.
    SetMaintenance     = {
        param([hashtable]$Context)
        $api = Get-NexusApiParameter -Session $Context.Session
        $null = Invoke-NexusApi @api -Method PATCH -Path "/nodes/$($Context.Id)/maintenance" -Body @{ maintenance = [bool]$Context.Maintenance }
    }

    GetNodes           = {
        param([hashtable]$Context)
        $api = Get-NexusApiParameter -Session $Context.Session
        $records = @(Invoke-NexusApi @api -Method GET -Path '/nodes')
        foreach ($record in $records) {
            # A node that never sent a heartbeat has lastHeartbeat 1970-01-01: that is "never", not a time.
            # Invoke-RestMethod already turns an ISO-8601 text into a [datetime]; a mock may give the text.
            $lastSeen = $null
            if ($record.lastHeartbeat) {
                $parsed = if ($record.lastHeartbeat -is [datetime]) {
                    $record.lastHeartbeat.ToUniversalTime()
                }
                else {
                    [datetime]::Parse("$($record.lastHeartbeat)", [cultureinfo]::InvariantCulture,
                        [System.Globalization.DateTimeStyles]::AdjustToUniversal -bor [System.Globalization.DateTimeStyles]::AssumeUniversal)
                }
                if ($parsed.Year -gt 1970) { $lastSeen = $parsed }
            }

            # NexusInfra 0.4.0 names no connection: then the orchestrator calls the agent directly.
            $connection = if ($record.connection) { $record.connection } else { 'direct' }

            # An outbound node is only controllable while its agent link is up (docs/agent-link.md).
            $problems = @()
            if ($connection -eq 'outbound' -and -not $record.linked) {
                $problems += 'its agent link is down: NexusInfra hears its heartbeats but cannot send it anything'
            }

            [pscustomobject]@{
                PSTypeName  = 'NexusFleet.PlatformNode'
                Id          = $record.id
                Name        = $record.id
                Location    = $record.location
                Health      = $record.health
                LastSeen    = $lastSeen
                Maintenance = [bool]$record.maintenance
                Connection  = $connection
                Linked      = if ($connection -eq 'outbound') { [bool]$record.linked } else { $null }
                AgentUrl    = $record.agentUrl
                CpuPercent  = $record.cpuPercent
                RamUsedMb   = $record.ramUsedMb
                RamTotalMb  = $record.ramTotalMb
                Problem     = $problems
                Raw         = $record
            }
        }
    }

    # DELETE /nodes/<id>. NexusInfra refuses (409) while the node hosts a running server.
    RemoveNode         = {
        param([hashtable]$Context)
        $api = Get-NexusApiParameter -Session $Context.Session
        try {
            $null = Invoke-NexusApi @api -Method DELETE -Path "/nodes/$($Context.Id)"
        }
        catch {
            $caught = $_
            if ($caught.FullyQualifiedErrorId -like 'NexusApi.Conflict*') {
                $refused = [System.InvalidOperationException]::new("node $($Context.Id) still hosts a running server")
                throw [System.Management.Automation.ErrorRecord]::new($refused, 'NexusFleet.NodeInUse', 'ResourceBusy', $Context.Id)
            }
            throw
        }
        'Removed'
    }

    # Revokes a node's own access to the broker (K45): deletes its user nexusfleet-<node>, which also closes the
    # connections of that user at once. Only with Broker.PerNodeUser; Context.Name is the node, Context.PlanOnly only
    # says what would happen. Answers NotUsed, Absent, WouldRemove or Removed.
    RemoveNodeAccess   = {
        param([hashtable]$Context)
        $config = $Context.Config
        if (-not $config.Broker.PerNodeUser) {
            return 'NotUsed'
        }
        $userName = Get-NexusBrokerUserName -NodeName $Context.Name
        $user = Get-NexusBrokerUser -Config $config -Name $userName
        if (-not $user.Exists) {
            return 'Absent'
        }
        if ($Context.PlanOnly) {
            return 'WouldRemove'
        }
        $quoted = ConvertTo-NexusShellArgument -Value $userName
        $null = Invoke-NexusBrokerCommand -Config $config -Purpose "delete the broker user $userName" -Script "rmq delete_user $quoted"
        # Its queues too: they would keep receiving messages nobody reads. There may be none.
        foreach ($queue in "nexusinfra.node-commands.$($Context.Name)", "nexusinfra.node-agent.$($Context.Name)") {
            $null = Invoke-NexusBrokerCommand -Config $config -Purpose "delete the queue $queue" `
                -Script "rmq delete_queue $(ConvertTo-NexusShellArgument -Value $queue) >/dev/null 2>&1 || true"
        }
        'Removed'
    }

    # GET /deployments page after page (Servers.PageSize), with NexusInfra's filters. Its servers are deployments.
    GetServers         = {
        param([hashtable]$Context)
        $api = Get-NexusApiParameter -Session $Context.Session
        $pageSize = $Context.Config.Servers.PageSize

        # The filters as NexusInfra names them, escaped so a space or & in a name cannot break the query.
        $filter = ''
        if ($Context.Node) { $filter += "&nodeId=$([uri]::EscapeDataString($Context.Node))" }
        if ($Context.Status) { $filter += "&status=$([uri]::EscapeDataString($Context.Status))" }
        if ($Context.Name) { $filter += "&q=$([uri]::EscapeDataString($Context.Name))" }

        # Page after page, until every server NexusInfra counted (total) has been read.
        $offset = 0
        do {
            $page = Invoke-NexusApi @api -Method GET -Path "/deployments?limit=$pageSize&offset=$offset$filter"
            $items = @($page.items)
            foreach ($item in $items) {
                [pscustomobject]@{
                    PSTypeName = 'NexusFleet.Server'
                    Id         = $item.id
                    Name       = $item.name
                    Status     = $item.status
                    Node       = $item.nodeId
                    Type       = $item.type
                }
            }
            $offset += $items.Count
        } while ($items.Count -gt 0 -and $offset -lt $page.total)
    }

    # POST /deployments/bulk in batches of Servers.BulkMaxIds (NexusInfra takes at most 100 ids). One answer per id:
    # Id, Name, Success, Status, Error. A failed batch gives its error to every id of it; the next batch still runs.
    InvokeServerAction = {
        param([hashtable]$Context)
        $api = Get-NexusApiParameter -Session $Context.Session
        $ids = @($Context.Ids)
        $batchSize = $Context.Config.Servers.BulkMaxIds
        for ($start = 0; $start -lt $ids.Count; $start += $batchSize) {
            $batch = @($ids[$start..([math]::Min($start + $batchSize, $ids.Count) - 1)])
            $answers = @()
            $batchError = $null
            try {
                $response = Invoke-NexusApi @api -Method POST -Path '/deployments/bulk' -Body @{ action = $Context.Action; ids = $batch }
                $answers = @($response.results)
            }
            catch {
                $batchError = $_.Exception.Message
            }
            foreach ($serverId in $batch) {
                $answer = $answers | Where-Object id -EQ $serverId | Select-Object -First 1
                if ($answer) {
                    [pscustomobject]@{ Id = $serverId; Name = $answer.name; Success = [bool]$answer.ok; Status = $answer.status; Error = $answer.error }
                }
                else {
                    $why = if ($batchError) { $batchError } else { 'NexusInfra gave no result for this server' }
                    [pscustomobject]@{ Id = $serverId; Name = $null; Success = $false; Status = $null; Error = $why }
                }
            }
        }
    }

    # POST /deployments/<id>/migrate: moves a stopped server, with its data and backups, to the node TargetId (#188).
    # NexusInfra answers at once and copies in the background; meanwhile GET /deployments/<id> says migrating = true.
    # This waits until that is over (Maintenance.MoveTimeoutSeconds). Whether it worked shows in where the server lives
    # then: NexusInfra changes nodeId only when everything arrived, and otherwise records why in the server's events.
    MoveServer         = {
        param([hashtable]$Context)
        $api = Get-NexusApiParameter -Session $Context.Session
        $config = $Context.Config
        $path = "/deployments/$([uri]::EscapeDataString($Context.ServerId))"
        $null = Invoke-NexusApi @api -Method POST -Path "$path/migrate" -Body @{ nodeId = $Context.TargetId }

        $clock = [System.Diagnostics.Stopwatch]::StartNew()
        $server = Invoke-NexusApi @api -Method GET -Path $path
        while ($server.migrating) {
            if ($clock.Elapsed.TotalSeconds -ge $config.Maintenance.MoveTimeoutSeconds) {
                $message = "server $($Context.ServerId) was not moved to $($Context.TargetId) within $($config.Maintenance.MoveTimeoutSeconds) s. " +
                'NexusInfra may still be copying: look at the server in the panel before you start it. For large servers, raise Maintenance.MoveTimeoutSeconds.'
                throw [System.Management.Automation.ErrorRecord]::new(
                    [System.TimeoutException]::new($message), 'NexusFleet.MoveTimeout', 'OperationTimeout', $Context.ServerId)
            }
            Start-Sleep -Seconds $config.Health.PollIntervalSeconds
            $server = Invoke-NexusApi @api -Method GET -Path $path
        }
        if ($server.nodeId -ne $Context.TargetId) {
            # The events are in order of time, so the last one is about this move.
            $failure = $server.events | Where-Object event -EQ 'migration-failed' | Select-Object -Last 1
            $why = if ($failure) { $failure.message } else { 'NexusInfra did not say why' }
            throw [System.InvalidOperationException]::new("the move failed: $why")
        }
        'Moved'
    }

    # GET /deployments/<id>/backups: the backups NexusInfra keeps of one server (newest first). A backup is a tar of the
    # server's data on its node, in the agent's backups volume (Agent.BackupVolume), sometimes also off-site.
    GetBackups         = {
        param([hashtable]$Context)
        $api = Get-NexusApiParameter -Session $Context.Session
        $serverId = [uri]::EscapeDataString($Context.ServerId)
        $records = @(Invoke-NexusApi @api -Method GET -Path "/deployments/$serverId/backups")
        foreach ($record in $records) {
            [pscustomobject]@{
                Id        = $record.id
                Name      = $record.name
                Path      = $record.path
                SizeBytes = $record.sizeBytes
                CreatedAt = ConvertTo-NexusUtcTime -Value $record.createdAt
                # stored or failed: the copy to the node's off-site bucket; empty when the node has none.
                Offsite   = $record.offsite
            }
        }
    }

    # POST /deployments/<id>/backups: NexusInfra asks the node's agent for a tar of the server's data directory and
    # answers only when it is written, so this request gets its own time-out (Backup.TimeoutSeconds). NexusInfra then
    # applies the server's retention policy itself: Expired is how many old backups that removed.
    # A server that is not running is refused (409); that error passes through as it is.
    InvokeBackup       = {
        param([hashtable]$Context)
        $api = Get-NexusApiParameter -Session $Context.Session
        $api.TimeoutSeconds = $Context.Config.Backup.TimeoutSeconds
        $serverId = [uri]::EscapeDataString($Context.ServerId)
        $record = Invoke-NexusApi @api -Method POST -Path "/deployments/$serverId/backups" -Body @{}
        [pscustomobject]@{
            Id        = $record.id
            Name      = $record.name
            Path      = $record.path
            SizeBytes = $record.sizeBytes
            CreatedAt = ConvertTo-NexusUtcTime -Value $record.createdAt
            Offsite   = $record.offsite
            Expired   = [int]$record.expired
        }
    }

    # GET /deployments/<id>: the server's own retention policy, backupRetention { keepLast, keepDays }. A limit that
    # is not set becomes 0, as in the config. (The owner's plan may add a ceiling NexusInfra does not show here.)
    GetBackupRetention = {
        param([hashtable]$Context)
        $api = Get-NexusApiParameter -Session $Context.Session
        $serverId = [uri]::EscapeDataString($Context.ServerId)
        $server = Invoke-NexusApi @api -Method GET -Path "/deployments/$serverId"
        $keepLast = 0
        $keepDays = 0
        if ($server.backupRetention.keepLast) { $keepLast = [int]$server.backupRetention.keepLast }
        if ($server.backupRetention.keepDays) { $keepDays = [int]$server.backupRetention.keepDays }
        [pscustomobject]@{ KeepLast = $keepLast; KeepDays = $keepDays }
    }

    # PUT /deployments/<id>/backups/retention: sets the policy; 0 is sent as null (no limit), because NexusInfra
    # refuses 0. NexusInfra applies it at once and answers how many backups it removed (expired).
    SetBackupRetention = {
        param([hashtable]$Context)
        $api = Get-NexusApiParameter -Session $Context.Session
        $serverId = [uri]::EscapeDataString($Context.ServerId)
        $body = @{ keepLast = $null; keepDays = $null }
        if ($Context.KeepLast -gt 0) { $body.keepLast = $Context.KeepLast }
        if ($Context.KeepDays -gt 0) { $body.keepDays = $Context.KeepDays }
        $answer = Invoke-NexusApi @api -Method PUT -Path "/deployments/$serverId/backups/retention" -Body $body
        [pscustomobject]@{ KeepLast = $Context.KeepLast; KeepDays = $Context.KeepDays; Expired = [int]$answer.expired }
    }

    # The agent's two secrets for Install-NexusNode (K28): the broker URL (RABBITMQ_URL) and INTERNAL_API_TOKEN.
    # $Context.Given holds what was passed as parameters; the rest is stored (Set-NexusAgentSecret) or read from
    # NexusInfra's .env (K23), both through Get-NexusAgentSecret. A broker URL with a typo would only fail at the very
    # end, when the node never becomes healthy: it is checked now, before any host is touched.
    GetSecrets         = {
        param([hashtable]$Context)
        $config = $Context.Config
        $found = Get-NexusAgentSecret -Config $config -RabbitMqUrl $Context.Given.RabbitMqUrl -InternalApiToken $Context.Given.InternalApiToken
        if ($config.Broker.Tls) {
            $found.RabbitMqUrl = ConvertTo-NexusTlsBrokerUrl -Url $found.RabbitMqUrl -Port $config.Broker.Port
        }
        Assert-NexusBrokerUrl -Url $found.RabbitMqUrl -ExpectedHost $config.Broker.Host
        @{ RabbitMqUrl = $found.RabbitMqUrl; InternalApiToken = $found.InternalApiToken }
    }

    # The preflight checks only NexusInfra needs, for Test-NexusHost: each has a Name, a shell Test that succeeds when
    # all is well (the engine runs it on the host), the Pass and Fail details, and the Fix for a failure.
    #   Broker     the agent sends its heartbeats to the broker, so the host must reach it (config Broker)
    #   AgentLink  only for reach outbound: the control plane must support the agent link, and the host must reach
    #              the link's address, because that agent connects to the control plane itself (docs/agent-link.md)
    ResolveHosts       = {
        param([hashtable]$Context)
        Resolve-NexusAgentRoute -HostInfo $Context.HostInfo -Config $Context.Config
    }
    GetWarnings        = {
        param([hashtable]$Context)
        Get-NexusTrafficWarning -HostInfo $Context.HostInfo -Config $Context.Config -Session $Context.Session
    }
    GetHostChecks      = {
        param([hashtable]$Context)
        $config = $Context.Config
        # Broker host and port were validated by Get-NexusConfig, so they are safe in a shell test.
        $broker = "$($config.Broker.Host):$($config.Broker.Port)"
        if (Test-NexusLoopbackHost -Name $config.Broker.Host) {
            # localhost is the host itself: asking it would only prove the host has no broker of its own. This is what
            # happens when NexusFleet runs on the control plane with Api.BaseUrl http://localhost:9400.
            [pscustomobject]@{
                Name = 'Broker'
                Test = $null
                Pass = $null
                Fail = "Broker.Host is $($config.Broker.Host), this computer's own address: the agent would look for the broker on its own machine"
                Fix  = "Fix: set PANEL_URL in NexusInfra's .env to the panel's public address and connect again (NexusInfra then tells NexusFleet that address); or set Broker.Host to the address the nodes reach the control plane on: in $(Join-Path -Path (Get-NexusUserFolder) -ChildPath 'config.psd1'), add Broker = @{ Host = 'nexus.example.com' }."
            }
        }
        else {
            [pscustomobject]@{
                Name = 'Broker'
                Test = "timeout 3 bash -c '</dev/tcp/$($config.Broker.Host)/$($config.Broker.Port)'"
                Pass = "broker $broker reachable from the host"
                Fail = "broker $broker is not reachable from the host (the agent needs it for heartbeats)"
                Fix  = "Fix: on the control plane, publish the broker on an address this host can reach ($(if ($config.Broker.Tls) { 'the TLS files of docs/security.md#tls-to-the-broker' } else { "BROKER_BIND in NexusInfra's .env" })) and let port $($config.Broker.Port) through its firewall; Broker.Host in the config must be that address."
            }
        }

        # With a broker user per node (K45), NexusFleet must be able to run rabbitmqctl on the control plane. Checked
        # from this computer (not from the host): a check whose Test is 'true' passes, one without a Test fails.
        if ($config.Broker.PerNodeUser) {
            $check = [pscustomobject]@{
                Name = 'BrokerUsers'
                Test = 'true'
                Pass = "broker users can be managed on $($config.ControlPlane.Host)"
                Fail = $null
                Fix  = $null
            }
            try {
                $null = Invoke-NexusBrokerCommand -Config $config -Purpose 'reach the broker' -Script 'rmq list_users >/dev/null'
            }
            catch {
                # The message ends with its own Fix: sentence; the check keeps the two apart.
                $fail, $fix = $_.Exception.Message -split ' Fix: ', 2
                $check.Test = $null
                $check.Fail = $fail
                $check.Fix = "Fix: $fix"
            }
            $check
        }

        if ($Context.HostInfo.Reach -eq 'outbound') {
            # The link's host and port. Only a plain host name or address goes into the shell test; anything else
            # would be a way to run something else on the host.
            $linkHost = $null
            if ($Context.LinkUrl) {
                $uri = [uri]$Context.LinkUrl
                if ($uri.DnsSafeHost -match '^[A-Za-z0-9.:-]+$') {
                    $linkHost = $uri.DnsSafeHost
                    $linkPort = $uri.Port
                }
            }
            $check = [pscustomobject]@{ Name = 'AgentLink'; Test = $null; Pass = $null; Fail = $null; Fix = $null }
            if ($Context.LinkUnsupported) {
                $check.Fail = 'the control plane does not support the agent link (it lists no agent-link feature); use reach direct, or a NexusInfra with the agent link'
            }
            elseif (-not $linkHost) {
                $check.Fail = "no agent link URL to check (got '$($Context.LinkUrl)'); set Agent.Link.Url or Api.BaseUrl in the config"
            }
            elseif (Test-NexusLoopbackHost -Name $linkHost) {
                $check.Fail = "the agent link URL $($Context.LinkUrl) points to this computer's own address: the agent would dial its own machine"
                $check.Fix = "Fix: set PANEL_URL in NexusInfra's .env to the panel's public address and connect again; or set Agent.Link.Url to the address the nodes reach the panel on: in $(Join-Path -Path (Get-NexusUserFolder) -ChildPath 'config.psd1'), add Agent = @{ Link = @{ Url = 'wss://nexus.example.com/agent-link' } }."
            }
            else {
                $check.Test = "timeout 3 bash -c '</dev/tcp/$linkHost/$linkPort'"
                $check.Pass = "agent link $($linkHost):$linkPort reachable from the host"
                $check.Fail = "agent link $($linkHost):$linkPort is not reachable from the host (the agent connects to the control plane there)"
            }
            $check
        }
    }
}
