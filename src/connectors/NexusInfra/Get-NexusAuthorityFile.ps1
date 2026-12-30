function Get-NexusAuthorityFile {
    <#
    .SYNOPSIS
    Returns the public certificate of the NexusFleet CA as the file an agent gets: its content in base64 and its hash.

    .DESCRIPTION
    With Broker.Tls (K53) the agent trusts the broker's certificate through this file. The step AgentContainer compares
    Hash (SHA-256, as sha256sum prints it) with the file on the host, so a new CA reaches every agent.
    Without a CA (a dry run before the first installation) the hash matches no file.

    .EXAMPLE
    (Get-NexusAuthorityFile).Hash
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param()

    $file = [pscustomobject]@{ Base64 = $null; Hash = 'no CA yet' }
    try {
        $authority = Get-NexusCertificateAuthority
    }
    catch {
        Write-Verbose "There is no NexusFleet CA yet: $($_.Exception.Message)"
        return $file
    }
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($authority.ExportCertificatePem() + "`n")
    $file.Base64 = [Convert]::ToBase64String($bytes)
    $file.Hash = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
    $file
}
