function Get-NexusAgentProxyHash {
    <#
    .SYNOPSIS
    The SHA-256 (lower-case hex) of the agent proxy's Caddyfile as the config asks for it (K33).

    .DESCRIPTION
    The step AgentProxy writes the Caddyfile of ConvertTo-NexusCaddyfile to the host and labels the proxy container
    with this hash. Its Test compares the label (what runs) and the sha256sum of the file on the host (what would run
    after a restart) with this value: a changed allowlist, port or TLS setting (K34) changes the hash, so the proxy is made again.

    .PARAMETER Config
    The NexusFleet config (Get-NexusConfig).

    .EXAMPLE
    Get-NexusAgentProxyHash -Config (Get-NexusConfig)
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [hashtable]$Config
    )

    $text = ConvertTo-NexusCaddyfile -Port $Config.Agent.Proxy.Port -TargetPort $Config.Agent.Port -AllowFrom $Config.Agent.Proxy.AllowFrom -Tls:($Config.Agent.Proxy.Tls.Enabled -eq $true)
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($text)
    [System.Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
}
