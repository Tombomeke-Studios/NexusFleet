function Get-NexusPublicUrl {
    <#
    .SYNOPSIS
    Returns the panel address the nodes are told: the session's PublicUrl, else the address connected to.

    .DESCRIPTION
    The agent link URL and the broker's host are given to every node, so they must be an address the nodes reach.
    Connect-NexusFleet keeps that as PublicUrl on the session: the panel's public address (NexusInfra's panelUrl)
    when NexusFleet talks to the panel on localhost, as on the control plane itself (K25), and otherwise the address
    connected to. A session made before PublicUrl existed (or a test's fake session) has none: then BaseUrl.

    .PARAMETER Session
    The connection (Get-NexusSession).

    .EXAMPLE
    Get-NexusAgentLinkUrl -Link $config.Agent.Link -BaseUrl (Get-NexusPublicUrl -Session $session)

    The agent link URL as the nodes reach it, also when NexusFleet runs on the control plane.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [pscustomobject]$Session
    )

    # A plain read: .PSObject.Properties is not safe when parallel runspaces share the session (#315).
    if ($Session.PublicUrl) {
        return $Session.PublicUrl
    }
    $Session.BaseUrl
}
