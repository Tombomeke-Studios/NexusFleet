function Resolve-NexusAddress {
    <#
    .SYNOPSIS
    Returns the IP address of a host name, or nothing when it cannot be found.

    .DESCRIPTION
    Agent.Proxy.AllowFrom takes IP addresses only. The guided setup uses this to propose one. IPv4 first, because that
    is what most nodes are reached on. An IP address is returned as it is.

    .PARAMETER Name
    The host name or IP address.

    .EXAMPLE
    Resolve-NexusAddress -Name 'panel.example.com'
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowEmptyString()]
        [string]$Name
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
    $addresses | Sort-Object -Property { $_.AddressFamily -ne 'InterNetwork' } | Select-Object -First 1 | ForEach-Object { $_.ToString() }
}
