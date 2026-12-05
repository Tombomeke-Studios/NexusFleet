# The NexusInfra connector (K15, docs/connectors.md): the platform NexusFleet was built for. Its installation steps are
# the other files in this folder (Register-NexusStep -Connector 'NexusInfra'); the config sections below hold its values.
# The operations are what the engine asks of the platform (status, drift, removal), through
# Invoke-NexusPlatformOperation. Each gets one hashtable: Session, Config and its own values.
Register-NexusConnector -Name 'NexusInfra' -Description 'NexusInfra: self-hosted server panel with node agents' `
    -ConfigSection 'Api', 'Agent', 'Broker', 'Health', 'Servers' -Operation @{

    # Checks that the token may manage nodes, for Connect-NexusFleet. $Context.Api is the Invoke-NexusApi splat.
    #   GET /me     the account must be a platform administrator (role admin or owner)
    #   GET /users  a read-only route behind the same admin check as the node routes: 200 with the admin scope,
    #               403 without it
    #   GET /config the features of this control plane, e.g. agent-link (docs/agent-link.md). NexusInfra 0.4.0
    #               lists none; a failure here only means "none"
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
        try {
            $features = @((Invoke-NexusApi @api -Method GET -Path '/config').features | Where-Object { $_ })
        }
        catch {
            Write-Verbose "GET /config failed, so no extra features are assumed: $($_.Exception.Message)"
        }
        [pscustomobject]@{ User = $me.email; Role = $me.platformRole; Features = $features }
    }

    # GET /nodes, each record as a NexusFleet.PlatformNode. Only this block reads NexusInfra's own field names.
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
}
