function Resolve-NexusAddress {
    <#
    .SYNOPSIS
    Returns the IP address of a host name (or every one), or nothing when it cannot be found.

    .DESCRIPTION
    Agent.Proxy.AllowFrom takes IP addresses only; Resolve-NexusAgentRoute fills it with this. IPv4 first, because that
    is what most nodes are reached on. An IP address is returned as it is.

    .PARAMETER Name
    The host name or IP address.

    .PARAMETER All
    Every address, not only the first.

    .EXAMPLE
    Resolve-NexusAddress -Name 'panel.example.com'
    #>
    [CmdletBinding()]
    [OutputType([string], [object[]])]
    param(
        [AllowEmptyString()]
        [string]$Name,

        [switch]$All
    )

    if (-not $Name) {
        return
    }
    try {
        $addresses = [System.Net.Dns]::GetHostAddresses($Name)
    }
    catch {
        Write-Verbose "No address found for ${Name}: $($_.Exception.Message)"
        return
    }
    # Without the scope of a link-local IPv6 address (%eth0), which only means something on this computer.
    $found = @($addresses | Sort-Object -Property { $_.AddressFamily -ne 'InterNetwork' } | ForEach-Object { $_.ToString() -replace '%.*$', '' })
    if ($All) {
        return $found
    }
    $found | Select-Object -First 1
}
