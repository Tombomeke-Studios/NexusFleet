function Get-NexusServer {
    <#
    .SYNOPSIS
    Lists the servers (deployments) NexusInfra runs, optionally only those of one node, status or name.

    .DESCRIPTION
    Asks NexusInfra for its servers (GET /deployments) and returns one object per server. NexusInfra answers in
    pages; Get-NexusServer reads every page (Servers.PageSize per request), so you always get the whole list.

    The filters are applied by NexusInfra itself: -Node (the node the server runs on), -Status (for example running)
    and -Name (a part of the name). Without filters you get every server your token may see.

    The result goes straight into Invoke-NexusFleetAction: that is how you start, stop or restart a group of
    servers, for example every server of one node before the node is removed.

    Nothing is changed.

    .PARAMETER Node
    Only the servers on this node (its name in the inventory, which is its id in NexusInfra).

    .PARAMETER Status
    Only the servers with exactly this status, for example running or stopped.

    .PARAMETER Name
    Only the servers whose name contains this text (upper and lower case do not matter).

    .EXAMPLE
    Get-NexusServer | Format-Table Name, Status, Node

    Shows every server with its status and node.

    .EXAMPLE
    Get-NexusServer -Node node-home01 -Status running

    The running servers on one node.

    .EXAMPLE
    Get-NexusServer -Name minecraft | Invoke-NexusFleetAction -Action restart

    Restarts every server with minecraft in its name.

    .INPUTS
    None
    Get-NexusServer takes no pipeline input.

    .OUTPUTS
    NexusFleet.Server
    Id, Name, Status, Node (the id of the node, empty when the server has none yet) and Type.

    .NOTES
    Needs Connect-NexusInfra first (error NexusFleet.NotConnected otherwise). Logs: logs/<RunId>/run.log in your
    NexusFleet user folder, one line with how many servers were listed.
    The servers come from the platform's connector (docs/connectors.md); a platform without servers stops with
    NexusFleet.OperationNotSupported.

    .LINK
    https://github.com/Tombomeke-Studios/NexusFleet/blob/dev/docs/user-guide.md#get-nexusserver

    .LINK
    about_NexusFleet

    .LINK
    Invoke-NexusFleetAction
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [ValidatePattern('^[a-z][a-z0-9-]{0,62}$')]
        [string]$Node,

        [ValidatePattern('^[a-z]+$')]
        [string]$Status,

        [ValidateNotNullOrEmpty()]
        [string]$Name
    )

    $session = Get-NexusSession
    $config = Get-NexusConfig

    # The platform reads its servers (NexusInfra: GET /deployments, page after page). A platform without servers
    # stops with NexusFleet.OperationNotSupported.
    $filter = @{ Session = $session; Node = $Node; Status = $Status; Name = $Name }
    $run = Initialize-NexusRunContext -LogRoot $config.Log.Directory -KeepRuns $config.Log.KeepRuns -Secret ([System.Net.NetworkCredential]::new('', $session.Token).Password)
    $asked = @(
        if ($Node) { "node $($Node -join ', ')" }
        if ($Status) { "status $($Status -join ', ')" }
        if ($Name) { "name like '$Name'" }
    )
    try {
        $servers = @(Invoke-NexusPlatformOperation -Name 'GetServers' -Config $config -Context $filter)
    }
    catch {
        $caught = $_
        Write-NexusLog -Context $run -Level Error -Message "Listing servers failed: $($caught.Exception.Message)"
        $PSCmdlet.ThrowTerminatingError($caught)
    }
    Write-NexusLog -Context $run -Message "Listed $($servers.Count) server(s)$(if ($asked) { " ($($asked -join '; '))" })"
    foreach ($server in $servers) {
        $server
    }
}
