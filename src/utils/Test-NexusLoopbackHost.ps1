function Test-NexusLoopbackHost {
    <#
    .SYNOPSIS
    Tells whether a host name or address is the computer's own (localhost, 127.x.x.x, ::1).

    .DESCRIPTION
    An address the nodes are given (the broker, the agent link) must be one they reach the control plane on. A
    loopback address means "this machine" on every computer, so on a node it points at the node itself. That is the
    natural mistake when NexusFleet runs on the control plane, where the panel answers on http://localhost:9400 and
    Broker.Host is derived from that address.

    .PARAMETER Name
    A host name or IP address, IPv6 with or without brackets.

    .EXAMPLE
    Test-NexusLoopbackHost -Name 'localhost'

    Returns $true.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [AllowEmptyString()]
        [string]$Name
    )

    $plain = $Name.Trim('[', ']')
    if ($plain -eq 'localhost' -or $plain -like '*.localhost') {
        return $true
    }
    $address = $null
    if ([System.Net.IPAddress]::TryParse($plain, [ref]$address)) {
        return [System.Net.IPAddress]::IsLoopback($address)
    }
    $false
}
