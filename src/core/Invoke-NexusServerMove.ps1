function Invoke-NexusServerMove {
    <#
    .SYNOPSIS
    Moves one stopped server, with its data, to another node, and returns the name of that node.

    .DESCRIPTION
    Used by Update-NexusNode -Servers Move (#188). Asks the platform to move the server (the connector's MoveServer) to
    the first node of Get-NexusMoveTarget. When that node refuses, for example because a port is taken there, the next
    one is tried. NexusInfra copies first and only then changes where the server lives, so after a failed move the
    server is unchanged on its own node.

    Throws when no node takes the server, with the answer of every node that was tried. A move that takes too long is
    not tried on another node: NexusInfra may still be copying.

    .PARAMETER Server
    The NexusFleet.Server to move. It must be stopped.

    .PARAMETER Config
    The NexusFleet config (Get-NexusConfig).

    .PARAMETER Session
    The connection from Connect-NexusFleet.

    .EXAMPLE
    Invoke-NexusServerMove -Server $server -Config (Get-NexusConfig) -Session (Get-NexusSession)
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [PSTypeName('NexusFleet.Server')]
        [pscustomobject]$Server,

        [Parameter(Mandatory)]
        [hashtable]$Config,

        [Parameter(Mandatory)]
        [PSTypeName('NexusFleet.Session')]
        [pscustomobject]$Session
    )

    $refusals = @()
    foreach ($target in @(Get-NexusMoveTarget -Node $Server.Node -Config $Config -Session $Session)) {
        try {
            $null = Invoke-NexusPlatformOperation -Name 'MoveServer' -Config $Config -Context @{ Session = $Session; ServerId = $Server.Id; TargetId = $target }
            return $target
        }
        catch {
            $caught = $_
            if ($caught.FullyQualifiedErrorId -like 'NexusFleet.MoveTimeout*') {
                throw
            }
            $refusals += "${target}: $($caught.Exception.Message)"
        }
    }
    if ($refusals.Count -eq 0) {
        throw "server $($Server.Name) cannot move: there is no other healthy node that is not in maintenance"
    }
    throw "server $($Server.Name) could not move to another node ($($refusals -join '; '))"
}
