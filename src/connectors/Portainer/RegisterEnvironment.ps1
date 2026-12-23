# Step 25 for Portainer: the host as an agent environment of Portainer, named like the host in the inventory, with
# the agent's address tcp://<host>:<port> of the host's agentUrl (by default <address>:<PortainerAgent.Port>, K38)
# and the group Portainer.GroupId.
# POST /endpoints (a multipart form, EndpointCreationType 2 = agent): Portainer calls the agent while it creates the
# environment, so this runs after the agent (step 20). TLS on, without checking certificates: the agent makes its
# own certificate, and Portainer signs its requests to the agent instead (the AGENT_SECRET).
Register-NexusStep -Connector 'Portainer' -Name 'RegisterEnvironment' -Order 25 -Description 'Host registered as a Portainer agent environment (POST /endpoints)' -Test {
    param($Context)
    $hostInfo = $Context.HostInfo
    $environments = @(Invoke-NexusPortainerApi -Api $Context.Api -Config $Context.Config -Method GET -Path '/endpoints?excludeSnapshots=true')
    $environment = $environments | Where-Object Name -EQ $hostInfo.Name | Select-Object -First 1
    # For Rollback: delete only an environment this run created; give one it changed its old address back.
    $Context.State.Previous = $environment

    # Where Portainer calls the agent (K38): the host and port of the inventory's agentUrl, which by default is
    # <address>:<PortainerAgent.Port>, and another address for a host behind a port forward or NAT. Only its host and
    # port count: Portainer always talks TLS to an agent (tcp:// with TLS below). [uri] keeps an IPv6 host in brackets.
    # A URL without a port gets PortainerAgent.Port, not its scheme's 80 or 443: the scheme says nothing about the
    # agent. [uri] cannot tell "https://host" from "https://host:443" (both report 443), so the text is read: a port is
    # a colon and digits right after the host (an IPv6 host ends in "]").
    $Context.State.Url = if ($hostInfo.AgentUrl) {
        $agentUri = [uri]$hostInfo.AgentUrl
        $port = if ($hostInfo.AgentUrl -match '^[a-z][a-z0-9+.-]*://(\[[^\]]*\]|[^/:?#]*):\d+') { $agentUri.Port } else { $Context.Config.PortainerAgent.Port }
        "tcp://$($agentUri.Host):$port"
    }
    else {
        $address = if ($hostInfo.Address -match ':') { "[$($hostInfo.Address)]" } else { $hostInfo.Address }
        "tcp://$($address):$($Context.Config.PortainerAgent.Port)"
    }

    $differs = @(
        if (-not $environment) { 'the environment is not registered' }
        else {
            if ($environment.Type -ne 2) { "it is an environment of type $($environment.Type), not an agent environment (2)" }
            if ($environment.URL -ne $Context.State.Url) { "its URL is '$($environment.URL)', not '$($Context.State.Url)'" }
            if ($environment.GroupId -ne $Context.Config.Portainer.GroupId) { "its group is $($environment.GroupId), not $($Context.Config.Portainer.GroupId)" }
        }
    )
    if ($differs.Count -gt 0) {
        $Context.State.Detail = $differs -join '; '
    }
    $differs.Count -eq 0
} -Apply {
    param($Context)
    $config = $Context.Config
    $environment = $Context.State.Previous
    if (-not $environment) {
        $form = @{
            Name                 = $Context.HostInfo.Name
            EndpointCreationType = '2'
            URL                  = $Context.State.Url
            GroupID              = "$($config.Portainer.GroupId)"
            TLS                  = 'true'
            TLSSkipVerify        = 'true'
            TLSSkipClientVerify  = 'true'
        }
        # Portainer calls the agent while it creates the environment, and the agent that step 20 started a moment ago
        # may not answer yet: then Portainer answers 500 ("Unable to get environment type") and keeps nothing (found
        # in the Portainer lab). So a 500 is tried again every PollIntervalSeconds, for at most VerifyTimeoutSeconds.
        # Any other error (409: the name is taken) stops at once.
        $attempts = [math]::Max(1, [math]::Ceiling($config.Portainer.VerifyTimeoutSeconds / $config.Portainer.PollIntervalSeconds))
        for ($attempt = 1; $attempt -le $attempts; $attempt++) {
            try {
                $created = Invoke-NexusPortainerApi -Api $Context.Api -Config $config -Method POST -Path '/endpoints' -Form $form
                break
            }
            catch {
                $caught = $_
                if ($attempt -eq $attempts -or $caught.FullyQualifiedErrorId -notlike 'NexusApi.HttpError*') {
                    throw $caught
                }
                Start-Sleep -Seconds $config.Portainer.PollIntervalSeconds
            }
        }
        $Context.State.CreatedId = $created.Id
        return
    }
    # Another kind of environment under this name is not NexusFleet's to replace.
    if ($environment.Type -ne 2) {
        throw "Portainer already has an environment named $($Context.HostInfo.Name) that is not an agent environment (type $($environment.Type)); rename or remove it in Portainer first"
    }
    # The address or group changed: PUT keeps the environment itself (its access rules, its stacks).
    $null = Invoke-NexusPortainerApi -Api $Context.Api -Config $config -Method PUT -Path "/endpoints/$($environment.Id)" `
        -Body @{ URL = $Context.State.Url; GroupID = $config.Portainer.GroupId }
    $Context.State.Updated = $true
} -Rollback {
    param($Context)
    if ($Context.State.CreatedId) {
        $null = Invoke-NexusPortainerApi -Api $Context.Api -Config $Context.Config -Method DELETE -Path "/endpoints/$($Context.State.CreatedId)"
        return
    }
    $old = $Context.State.Previous
    if ($Context.State.Updated -and $old) {
        $null = Invoke-NexusPortainerApi -Api $Context.Api -Config $Context.Config -Method PUT -Path "/endpoints/$($old.Id)" `
            -Body @{ URL = $old.URL; GroupID = $old.GroupId }
    }
}
