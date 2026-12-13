function Test-NexusAddressRange {
    <#
    .SYNOPSIS
    Tells whether a text is one IP address or one CIDR range, e.g. 10.0.0.2 or 192.168.1.0/24.

    .DESCRIPTION
    The allowlist of the agent proxy (config Agent.Proxy.AllowFrom, K33) goes into a Caddyfile on every host, so each
    entry must be exactly one address or range: no host names (Caddy's remote_ip matcher does not resolve them), no
    spaces, nothing a Caddyfile would read as more than one value. An IPv4 address has four numbers 0-255; anything
    with a colon must be an IPv6 address. A range adds /0-32 (IPv4) or /0-128 (IPv6).

    .PARAMETER Value
    The text to check.

    .EXAMPLE
    Test-NexusAddressRange -Value '192.168.1.0/24'

    Returns $true.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [AllowEmptyString()]
        [string]$Value
    )

    $address, $prefix = $Value -split '/', 2
    $parsed = $null
    if ($address -match '^\d{1,3}(\.\d{1,3}){3}$') {
        # Four numbers: each one at most 255. [IPAddress]::TryParse alone would also take '5' (as 0.0.0.5).
        $maxPrefix = 32
        $valid = @($address.Split('.') | Where-Object { [int]$_ -gt 255 }).Count -eq 0
    }
    elseif ($address -match '^[0-9A-Fa-f:.]+$' -and $address -match ':') {
        $maxPrefix = 128
        $valid = [System.Net.IPAddress]::TryParse($address, [ref]$parsed)
    }
    else {
        return $false
    }

    if ($null -ne $prefix) {
        $valid = $valid -and $prefix -match '^\d{1,3}$' -and [int]$prefix -le $maxPrefix
    }
    $valid
}
