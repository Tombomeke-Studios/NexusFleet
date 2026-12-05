# The NexusInfra connector (K15, docs/connectors.md): the platform NexusFleet was built for. Its installation steps are
# the other files in this folder (Register-NexusStep -Connector 'NexusInfra'); the config sections below hold its values.
# The operations are what the engine asks of the platform (status, drift, removal), through
# Invoke-NexusPlatformOperation. Each gets one hashtable: Session, Config and its own values.
Register-NexusConnector -Name 'NexusInfra' -Description 'NexusInfra: self-hosted server panel with node agents' `
    -ConfigSection 'Api', 'Agent', 'Broker', 'Health', 'Servers' -Operation @{

    # GET /nodes, each record as a NexusFleet.PlatformNode. Only this block reads NexusInfra's own field names.
    GetNodes   = {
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
    RemoveNode = {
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
}
