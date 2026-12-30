function ConvertTo-NexusNodeStatus {
    <#
    .SYNOPSIS
    Merges what the platform knows about a node with what ssh saw on its host, into one NexusFleet.NodeStatus.

    .DESCRIPTION
    Every part is optional, because a node can be on the platform without being in the inventory, a host can be in
    the inventory without being registered, and a host is only looked at when Get-NexusFleetStatus checks hosts.
    The node comes from the connector's GetNodes operation as a NexusFleet.PlatformNode, so nothing here reads a
    platform's own fields (K15, docs/connectors.md).
    Ok is $true when nothing is wrong; Problem lists what is, in plain words:
      - not registered on the platform
      - the platform reports it degraded / offline
      - the problems the connector found itself (Problem of the PlatformNode, e.g. NexusInfra's agent link)
      - the inventory and the platform disagree on how the agent is reached (reach direct or outbound)
      - the host cannot be reached
      - the agent container is missing or not running
    Maintenance is shown but is not a problem: it is a choice.

    .PARAMETER Platform
    The platform's name (the config key Platform), used in the problem texts.

    .PARAMETER Name
    The node's name (= the host name in the inventory).

    .PARAMETER Node
    The NexusFleet.PlatformNode from GetNodes, or $null when the platform does not know the node.

    .PARAMETER HostInfo
    The host from the inventory, or $null when the node is not in the inventory.

    .PARAMETER HostStatus
    What Get-NexusHostStatus saw, or $null when the host was not checked.

    .PARAMETER PanelError
    Set when reading the nodes failed: then nothing is known about registration and health.

    .EXAMPLE
    ConvertTo-NexusNodeStatus -Platform 'NexusInfra' -Name 'node-web01' -Node $node -HostInfo $host -HostStatus $seen
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Platform,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Name,

        [AllowNull()]
        [object]$Node,

        [AllowNull()]
        [object]$HostInfo,

        [AllowNull()]
        [object]$HostStatus,

        [string]$PanelError
    )

    $problems = [System.Collections.Generic.List[string]]::new()

    if ($PanelError) {
        $health = 'unknown'
        $problems.Add("$Platform could not be asked: $PanelError")
    }
    elseif (-not $Node) {
        $health = 'not registered'
        $problems.Add("not registered in $Platform")
    }
    else {
        $health = $Node.Health
        if ($health -ne 'healthy') {
            $problems.Add("$Platform reports it $health")
        }
        foreach ($problem in $Node.Problem) {
            $problems.Add($problem)
        }
        # The inventory and the platform must agree on how the agent is reached. A node that the platform calls
        # directly while its agent waits to dial out (or the other way round) cannot be controlled. A host without a
        # reach is direct; a platform that names no connection is not compared.
        if ($HostInfo -and $Node.Connection) {
            $wanted = if ($HostInfo.Reach) { $HostInfo.Reach } else { 'direct' }
            if ($Node.Connection -ne $wanted) {
                $problems.Add("the inventory says reach $wanted, but $Platform has it as $($Node.Connection) (run Install-NexusNode for it again)")
            }
        }
    }

    # How the platform reaches the agent; without a word from it, what the inventory wants, else direct.
    $connection = if ($Node -and $Node.Connection) { $Node.Connection } elseif ($HostInfo -and $HostInfo.Reach) { $HostInfo.Reach } else { 'direct' }

    if ($HostStatus) {
        if (-not $HostStatus.Reachable) {
            $problems.Add($HostStatus.Error)
        }
        elseif ($HostStatus.AgentState -eq 'unknown') {
            $problems.Add('the agent container could not be looked at: the ssh user may not use sudo without a password')
        }
        elseif ($HostStatus.AgentState -ne 'running') {
            $problems.Add("the agent container is $($HostStatus.AgentState)")
        }
    }

    [pscustomobject]@{
        PSTypeName    = 'NexusFleet.NodeStatus'
        Name          = $Name
        Ok            = $problems.Count -eq 0
        Health        = $health
        Problem       = $problems -join '; '
        InInventory   = [bool]$HostInfo
        Registered    = if ($PanelError) { $null } else { [bool]$Node }
        Maintenance   = if ($Node) { $Node.Maintenance } else { $null }
        LastHeartbeat = if ($Node) { $Node.LastSeen } else { $null }
        Location      = if ($Node -and $Node.Location) { $Node.Location } elseif ($HostInfo) { $HostInfo.Location } else { $null }
        Connection    = $connection
        Linked        = if ($Node) { $Node.Linked } else { $null }
        AgentUrl      = if ($Node -and $Node.AgentUrl) { $Node.AgentUrl } elseif ($HostInfo) { $HostInfo.AgentUrl } else { $null }
        CpuPercent    = if ($Node) { $Node.CpuPercent } else { $null }
        RamUsedMb     = if ($Node) { $Node.RamUsedMb } else { $null }
        RamTotalMb    = if ($Node) { $Node.RamTotalMb } else { $null }
        Address       = if ($HostInfo) { $HostInfo.Address } else { $null }
        Reachable     = if ($HostStatus) { $HostStatus.Reachable } else { $null }
        Docker        = if ($HostStatus) { $HostStatus.Docker } else { $null }
        AgentState    = if ($HostStatus) { $HostStatus.AgentState } else { $null }
        AgentRestarts = if ($HostStatus) { $HostStatus.AgentRestarts } else { $null }
        UptimeSeconds = if ($HostStatus) { $HostStatus.UptimeSeconds } else { $null }
        DiskFreeMB    = if ($HostStatus) { $HostStatus.DiskFreeMB } else { $null }
    }
}
