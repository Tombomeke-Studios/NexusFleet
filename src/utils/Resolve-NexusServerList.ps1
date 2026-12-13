function Resolve-NexusServerList {
    <#
    .SYNOPSIS
    The servers a backup cmdlet works on: the ones it was handed, else the platform's servers with the filters.

    .DESCRIPTION
    The backup cmdlets take servers from the pipeline (Get-NexusServer) or, without input, ask the platform for its
    servers (the connector's GetServers, with -Node, -Name and -Status). An empty pipeline means no servers, never
    "every server": Get-NexusServer -Node x | Backup-NexusFleet must not back up the whole fleet when node x has no
    servers.

    .PARAMETER Server
    The servers the cmdlet was handed (NexusFleet.Server objects), possibly none.

    .PARAMETER FromPipeline
    The cmdlet was given pipeline input ($MyInvocation.ExpectingInput), even when that input was empty.

    .PARAMETER Session
    The connection (Get-NexusSession).

    .PARAMETER Config
    The configuration (Get-NexusConfig); its Platform chooses the connector.

    .PARAMETER Node
    Only the servers on this node.

    .PARAMETER Name
    Only the servers whose name contains this text.

    .PARAMETER Status
    Only the servers with this status, for example running.

    .EXAMPLE
    Resolve-NexusServerList -Server $collected -FromPipeline:$MyInvocation.ExpectingInput -Session $session -Config $config -Status running
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [AllowEmptyCollection()]
        [object[]]$Server = @(),

        [switch]$FromPipeline,

        [Parameter(Mandatory)]
        [pscustomobject]$Session,

        [Parameter(Mandatory)]
        [hashtable]$Config,

        [string]$Node,

        [string]$Name,

        [string]$Status
    )

    if ($FromPipeline -or $Server.Count -gt 0) {
        foreach ($item in $Server) {
            $item
        }
        return
    }
    $filter = @{ Session = $Session; Node = $Node; Status = $Status; Name = $Name }
    Invoke-NexusPlatformOperation -Name 'GetServers' -Config $Config -Context $filter
}
