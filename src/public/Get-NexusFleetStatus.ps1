function Get-NexusFleetStatus {
    <#
    .SYNOPSIS
    Shows the status of every node: what NexusInfra reports, merged with what SSH sees on the hosts.

    .DESCRIPTION
    Asks NexusInfra once for all nodes (GET /nodes): health (healthy, degraded or offline, from the time of the last
    heartbeat), the last heartbeat, maintenance, CPU and RAM. When hosts come in from Import-NexusInventory, each host
    is also looked at over SSH, in parallel: is it reachable, which Docker version, the agent container's state and
    restart count, uptime and free disk space. Nothing is changed.

    Both sides together say why a node is not well. NexusInfra only sees that heartbeats stopped ("offline"); the
    host then says whether the agent container exited, is missing, or the host itself is unreachable.

    The result is one status per node: first the hosts of the inventory, in their order, then the nodes NexusInfra
    knows but the inventory does not. Ok says whether all is well; Problem says what is not, in plain words, e.g.
    "NexusInfra reports it offline; the agent container is exited". Maintenance is shown, but is not a problem.

    Nothing in this command stops the run: an unreachable host is reported in its status, and when NexusInfra itself
    cannot be asked, the hosts are still looked at (Health 'unknown') and a warning says why.

    .PARAMETER InputObject
    The hosts to look at over SSH: NexusFleet.Host objects from Import-NexusInventory, through the pipeline. Without
    input: the hosts recorded in your user folder (Add-NexusNode, the guided setup); when none are recorded, only
    NexusInfra's view is shown, and a warning when that is empty too.

    .PARAMETER ThrottleLimit
    How many hosts are looked at the same time (1-256). Default: Preflight.ThrottleLimit from the config. 1 looks at
    them one after the other.

    .EXAMPLE
    Get-NexusFleetStatus | Format-Table Name, Ok, Health, LastHeartbeat, Problem

    Your recorded hosts (the ones Add-NexusNode or the guided setup added), each with what NexusInfra and the host
    itself say, then the nodes only NexusInfra knows. Without recorded hosts: NexusInfra's view only, without SSH.

    .EXAMPLE
    Import-NexusInventory ./config/inventory.json | Get-NexusFleetStatus | Format-Table Name, Ok, Health, AgentState, Problem

    Every host of the inventory, with what NexusInfra and the host itself say.

    .EXAMPLE
    Import-NexusInventory ./config/inventory.json | Get-NexusFleetStatus | Where-Object { -not $_.Ok }

    Only the nodes that need attention.

    .EXAMPLE
    Import-NexusInventory ./config/inventory.json | Get-NexusFleetStatus | Export-NexusFleetStatus -Path ./status.csv

    Writes the status of the fleet to a CSV file.

    .INPUTS
    NexusFleet.Host
    The hosts from Import-NexusInventory (optional).

    .OUTPUTS
    NexusFleet.NodeStatus
    Name, Ok, Health, Problem, InInventory, Registered, Maintenance, LastHeartbeat (UTC, empty when the node never sent
    one), Location, Connection (direct or outbound), Linked (outbound only: is the agent link up), AgentUrl,
    CpuPercent, RamUsedMb, RamTotalMb, and from the host: Address, Reachable, Docker,
    AgentState (running, exited, ... or missing), AgentRestarts, UptimeSeconds, DiskFreeMB.

    .NOTES
    Needs Connect-NexusInfra first (error NexusFleet.NotConnected otherwise); reading nodes needs no extra scope.
    Looking at hosts needs what Test-NexusHost needs (SSH with a key, sudo without a password for docker inspect).
    Logs: logs/<RunId>/run.log in your NexusFleet user folder: how many nodes are ok, and a warning when the platform
    could not be read.

    .LINK
    https://github.com/Tombomeke-Studios/NexusFleet/blob/dev/docs/user-guide.md#get-nexusfleetstatus

    .LINK
    about_NexusFleet

    .LINK
    Export-NexusFleetStatus

    .LINK
    Install-NexusNode
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(ValueFromPipeline)]
        [PSTypeName('NexusFleet.Host')]
        [pscustomobject[]]$InputObject,

        [ValidateRange(1, 256)]
        [int]$ThrottleLimit
    )

    begin {
        $hosts = [System.Collections.Generic.List[object]]::new()
    }

    process {
        foreach ($item in $InputObject) {
            $hosts.Add($item)
        }
    }

    end {
        # Nothing piped in and no -InputObject: the hosts Add-NexusNode recorded in your user folder, when there are
        # any (K21, #228). Without them, only what the platform knows is shown.
        if ($hosts.Count -eq 0 -and -not $MyInvocation.ExpectingInput) {
            $recorded = Join-Path -Path (Get-NexusUserFolder) -ChildPath 'inventory.json'
            if (Test-Path -LiteralPath $recorded) {
                try {
                    foreach ($item in Import-NexusInventory -Path $recorded) {
                        $hosts.Add($item)
                    }
                }
                catch {
                    # A broken file is said as it is, not shown as "no hosts".
                    $PSCmdlet.ThrowTerminatingError($_)
                }
            }
        }

        $session = Get-NexusSession
        $config = Get-NexusConfig
        if (-not $PSBoundParameters.ContainsKey('ThrottleLimit')) {
            $ThrottleLimit = $config.Preflight.ThrottleLimit
        }
        $run = Initialize-NexusRunContext -LogRoot $config.Log.Directory -KeepRuns $config.Log.KeepRuns -Secret ([System.Net.NetworkCredential]::new('', $session.Token).Password)
        Write-NexusLog -Context $run -Message "Fleet status: $($config.Platform) and $($hosts.Count) host(s)"

        # 1. The platform's view (the connector's GetNodes: NexusFleet.PlatformNode objects). A failure here is
        #    reported, not fatal: the hosts can still be looked at.
        $nodes = @()
        $panelError = $null
        try {
            $nodes = @(Invoke-NexusPlatformOperation -Name 'GetNodes' -Config $config -Context @{ Session = $session })
        }
        catch {
            $panelError = $_.Exception.Message
            Write-Warning "$($config.Platform) could not be asked for the nodes; only the hosts are checked: $panelError"
            Write-NexusLog -Context $run -Level Warning -Message "Reading the nodes failed: $panelError"
        }

        # 2. The hosts, over ssh, $ThrottleLimit at a time (see Invoke-NexusHostLoop); one status per host, always.
        $loop = @{
            InputObject     = @($hosts | ForEach-Object { @{ HostInfo = $_ } })
            FunctionName    = 'Get-NexusHostStatus'
            Parameter       = @{ Config = $config; RunContext = $run }
            FailureFunction = 'ConvertTo-NexusHostStatusFailure'
            ThrottleLimit   = $ThrottleLimit
            Activity        = 'NexusFleet status'
        }
        $seen = @(Invoke-NexusHostLoop @loop)

        # 3. One status per node: the inventory first, in its order, then the nodes only the platform knows.
        $results = foreach ($hostInfo in $hosts) {
            $node = $nodes | Where-Object Name -EQ $hostInfo.Name | Select-Object -First 1
            $hostStatus = $seen | Where-Object Host -EQ $hostInfo.Name | Select-Object -First 1
            ConvertTo-NexusNodeStatus -Platform $config.Platform -Name $hostInfo.Name -Node $node -HostInfo $hostInfo -HostStatus $hostStatus -PanelError $panelError
        }
        $results = @($results) + @(foreach ($node in $nodes | Where-Object { $_.Name -notin $hosts.Name } | Sort-Object -Property Name) {
                ConvertTo-NexusNodeStatus -Platform $config.Platform -Name $node.Name -Node $node -HostInfo $null -HostStatus $null
            })

        if (@($results).Count -eq 0) {
            Write-Warning "No nodes yet: $($config.Platform) knows none, and no host is recorded. Add one with Add-NexusNode or Start-NexusFleetSetup."
        }
        $okCount = @($results | Where-Object Ok).Count
        Write-NexusLog -Context $run -Message "Fleet status: $okCount of $($results.Count) node(s) ok"
        foreach ($result in $results) {
            $result
        }
    }
}
