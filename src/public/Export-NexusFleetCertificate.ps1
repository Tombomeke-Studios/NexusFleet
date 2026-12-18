function Export-NexusFleetCertificate {
    <#
    .SYNOPSIS
    Writes the public certificate of the NexusFleet CA to a file, for the orchestrator to trust (TLS to the agent proxy).

    .DESCRIPTION
    With Agent.Proxy.Tls.Enabled (K34) every node's agent proxy serves https with a certificate signed by the NexusFleet
    CA. NexusInfra's orchestrator calls the agents with Node's fetch, which only trusts a CA it is told about: give it
    the file this cmdlet writes, through NODE_EXTRA_CA_CERTS (docs/security.md shows the docker-compose.override.yml).
    Do that before the first installation with TLS, or the orchestrator cannot reach the nodes.

    The CA is made the first time (an ECDSA P-256 key, valid for 10 years), in the folder tls of your NexusFleet user
    folder. Its private key never leaves that folder (K43): the file written here holds only the public certificate
    (PEM), which is no secret. An existing file is replaced. Supports -WhatIf.

    .PARAMETER Path
    The file to write, e.g. ./nexusfleet-ca.pem. A missing folder is created.

    .EXAMPLE
    Export-NexusFleetCertificate -Path ./nexusfleet-ca.pem

    Makes the CA when there is none yet, and writes its certificate next to you; copy it to the NexusInfra server.

    .EXAMPLE
    Export-NexusFleetCertificate -Path /opt/nexusinfra/community/nexusfleet-ca.pem | Select-Object Thumbprint, NotAfter

    On the NexusInfra server itself: writes the file next to the compose file, and shows the fingerprint (SHA-256) to
    compare with the certificate of a node.

    .INPUTS
    None.

    .OUTPUTS
    NexusFleet.CaCertificate
    Path, Subject, Thumbprint (SHA-256, lower-case hex) and NotAfter (UTC) of the exported certificate.

    .NOTES
    The CA lives in <user folder>/tls: nexusfleet-ca.pem (public) and the key (Windows: nexusfleet-ca.key.clixml,
    DPAPI; Linux and macOS: nexusfleet-ca.key, mode 600). Keep a backup of that folder: a new CA means a new file
    for the orchestrator and a new certificate for every node.
    Logs: logs/<RunId>/run.log in your NexusFleet user folder, a line with the file and the CA's fingerprint.

    .LINK
    https://github.com/Tombomeke-Studios/NexusFleet/blob/dev/docs/user-guide.md#export-nexusfleetcertificate

    .LINK
    about_NexusFleet

    .LINK
    Install-NexusNode
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Path
    )

    $fullPath = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($Path)
    $config = Get-NexusConfig
    $run = Initialize-NexusRunContext -LogRoot $config.Log.Directory -KeepRuns $config.Log.KeepRuns
    if (-not $PSCmdlet.ShouldProcess($fullPath, 'Write the certificate of the NexusFleet CA (made the first time)')) {
        Write-NexusLog -Context $run -Message "Export of the NexusFleet CA certificate to $fullPath (plan only)"
        return
    }

    $authority = Get-NexusCertificateAuthority -Create
    $folder = Split-Path -Path $fullPath -Parent
    if ($folder -and -not (Test-Path -Path $folder)) {
        $null = New-Item -Path $folder -ItemType Directory
    }
    Set-Content -LiteralPath $fullPath -Value ($authority.ExportCertificatePem() + "`n") -NoNewline

    $thumbprint = $authority.GetCertHashString([System.Security.Cryptography.HashAlgorithmName]::SHA256).ToLowerInvariant()
    Write-NexusLog -Context $run -Message "Exported the NexusFleet CA certificate ($thumbprint) to $fullPath"
    [pscustomobject]@{
        PSTypeName = 'NexusFleet.CaCertificate'
        Path       = $fullPath
        Subject    = $authority.Subject
        Thumbprint = $thumbprint
        NotAfter   = $authority.NotAfter.ToUniversalTime()
    }
}
