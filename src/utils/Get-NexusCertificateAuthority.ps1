function Get-NexusCertificateAuthority {
    <#
    .SYNOPSIS
    The certificate of the NexusFleet CA, which signs the certificate of every agent proxy (K34); -Create makes it once.

    .DESCRIPTION
    NexusFleet has one certificate authority (CA) per user, in the folder tls of the user folder (Get-NexusUserFolder):
    tls/nexusfleet-ca.pem is its public certificate, the file the orchestrator must trust (Export-NexusFleetCertificate);
    its private key is kept by Save-NexusCaKey (K43) and never leaves the user folder.

    With -Create and no CA yet, a new one is made with .NET (CertificateRequest, no openssl, the same on Windows, Linux
    and macOS):
      - key       ECDSA on the curve P-256: small, fast, and accepted by Node (the orchestrator) and Caddy;
      - lifetime  -Years (default 10): the orchestrator is told about the CA once, so it should last;
      - it may sign certificates (basic constraints CA, path length 0: no CA below it) and nothing else (key usage
        keyCertSign and cRLSign).
    The key is stored first, the certificate last: a certificate file without a key cannot be left behind.

    Without -Create a missing CA is the error NexusFleet.CaMissing.

    .PARAMETER Create
    Make the CA when there is none yet.

    .PARAMETER Years
    The lifetime of a new CA, in years.

    .EXAMPLE
    $ca = Get-NexusCertificateAuthority -Create
    $ca.Subject; $ca.NotAfter

    The CA, made the first time.
    #>
    [CmdletBinding()]
    [OutputType([System.Security.Cryptography.X509Certificates.X509Certificate2])]
    param(
        [switch]$Create,

        [ValidateRange(1, 30)]
        [int]$Years = 10
    )

    $file = Join-Path -Path (Get-NexusUserFolder) -ChildPath 'tls/nexusfleet-ca.pem'
    if (-not (Test-Path -LiteralPath $file)) {
        if (-not $Create) {
            $exception = [System.IO.FileNotFoundException]::new(
                "There is no NexusFleet CA yet ($file). Fix: run Export-NexusFleetCertificate once to make it, then give the orchestrator its certificate (docs/security.md).")
            $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                    $exception, 'NexusFleet.CaMissing', 'ObjectNotFound', $file))
        }

        $key = [System.Security.Cryptography.ECDsa]::Create([System.Security.Cryptography.ECCurve+NamedCurves]::nistP256)
        # The computer's name in the CA's name, so two CAs (two computers) can be told apart.
        $nameBuilder = [System.Security.Cryptography.X509Certificates.X500DistinguishedNameBuilder]::new()
        $nameBuilder.AddOrganizationName('NexusFleet')
        $nameBuilder.AddCommonName("NexusFleet CA ($([Environment]::MachineName))")
        $request = [System.Security.Cryptography.X509Certificates.CertificateRequest]::new(
            $nameBuilder.Build(), $key, [System.Security.Cryptography.HashAlgorithmName]::SHA256)
        $request.CertificateExtensions.Add([System.Security.Cryptography.X509Certificates.X509BasicConstraintsExtension]::new($true, $true, 0, $true))
        $request.CertificateExtensions.Add([System.Security.Cryptography.X509Certificates.X509KeyUsageExtension]::new('KeyCertSign, CrlSign', $true))
        $request.CertificateExtensions.Add([System.Security.Cryptography.X509Certificates.X509SubjectKeyIdentifierExtension]::new($request.PublicKey, $false))
        # An hour back: a computer whose clock is a little behind still accepts it at once.
        $now = [datetimeoffset]::UtcNow
        $certificate = $request.CreateSelfSigned($now.AddHours(-1), $now.AddYears($Years))

        Save-NexusCaKey -KeyPem ([System.Net.NetworkCredential]::new('', $key.ExportPkcs8PrivateKeyPem()).SecurePassword)
        Set-Content -LiteralPath $file -Value ($certificate.ExportCertificatePem() + "`n") -NoNewline
        Write-Verbose "Made the NexusFleet CA $($certificate.Subject), valid until $($certificate.NotAfter): $file"
    }

    [System.Security.Cryptography.X509Certificates.X509Certificate2]::CreateFromPem((Get-Content -LiteralPath $file -Raw))
}
