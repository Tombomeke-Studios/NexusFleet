function Get-NexusMoveTarget {
    <#
    .SYNOPSIS
    The nodes a server can move to, the best one first.

    .DESCRIPTION
    Used by Update-NexusNode -Servers Move (#188). A node can take a server when it is healthy, not in maintenance, has
    no problem of its own (such as an agent link that is down), and is not the node the server leaves. The node with the
    fewest servers comes first; with the same number, the name decides, so the choice is always the same.

    Returns the names of the nodes, or nothing when there is none.

    .PARAMETER Node
    The name of the node the server leaves.

    .PARAMETER Config
    The NexusFleet config (Get-NexusConfig).

    .PARAMETER Session
    The connection from Connect-NexusFleet.

    .EXAMPLE
    Get-NexusMoveTarget -Node 'node-web01' -Config (Get-NexusConfig) -Session (Get-NexusSession)
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$Node,

        [Parameter(Mandatory)]
        [hashtable]$Config,

        [Parameter(Mandatory)]
        [PSTypeName('NexusFleet.Session')]
        [pscustomobject]$Session
    )

    $servers = @(Get-NexusServer)
    $targets = Invoke-NexusPlatformOperation -Name 'GetNodes' -Config $Config -Context @{ Session = $Session } |
        Where-Object { $_.Name -ne $Node -and $_.Health -eq 'healthy' -and -not $_.Maintenance -and -not $_.Problem } |
        Sort-Object -Property @{ Expression = { $name = $_.Name; @($servers | Where-Object Node -EQ $name).Count } }, Name
    foreach ($target in $targets) {
        $target.Name
    }
}
