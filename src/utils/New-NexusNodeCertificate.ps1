function New-NexusNodeCertificate {
    <#
    .SYNOPSIS
    Makes a certificate for one node's agent proxy, signed by the NexusFleet CA (K34).

    .DESCRIPTION
    A new key (ECDSA P-256) and a certificate for it, with the address the orchestrator uses to reach the node as
    subject alternative name (SAN): an IP address SAN when -Address is an IP address, else a DNS name SAN. Node (the
    orchestrator) checks the address of the agentUrl against exactly that. The certificate may only be used by a server
    (extended key usage serverAuth) and cannot sign other certificates.

    It is valid for -ValidDays, but never longer than the CA itself. The CA must exist (Get-NexusCertificateAuthority
    -Create, which Install-NexusNode calls before the hosts start); its key is read with Get-NexusCaKey.

    Returns CertificatePem, KeyPem (the private key: send it only over stdin, never on a command line or in a log),
    Thumbprint (SHA-256 of the certificate, lower-case hex) and NotAfter.

    .PARAMETER Address
    The node's address as the orchestrator calls it: the host of its agentUrl.

    .PARAMETER ValidDays
    How long the certificate is valid (config Agent.Proxy.Tls.ValidDays).

    .EXAMPLE
    $certificate = New-NexusNodeCertificate -Address '10.0.0.5' -ValidDays 365

    A certificate for https://10.0.0.5:9101.
    #>
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Makes a certificate in memory and returns it; nothing on disk or on a host changes here.')]
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Address,

        [Parameter(Mandatory)]
        [ValidateRange(1, 3650)]
        [int]$ValidDays
    )

    $ca = Get-NexusCertificateAuthority
    $caKey = Get-NexusCaKey

    $key = [System.Security.Cryptography.ECDsa]::Create([System.Security.Cryptography.ECCurve+NamedCurves]::nistP256)
    $request = [System.Security.Cryptography.X509Certificates.CertificateRequest]::new(
        'CN=NexusFleet agent proxy', $key, [System.Security.Cryptography.HashAlgorithmName]::SHA256)

    $names = [System.Security.Cryptography.X509Certificates.SubjectAlternativeNameBuilder]::new()
    $ip = $null
    if ([System.Net.IPAddress]::TryParse($Address, [ref]$ip)) {
        $names.AddIpAddress($ip)
    }
    else {
        $names.AddDnsName($Address)
    }
    $request.CertificateExtensions.Add($names.Build())
    $request.CertificateExtensions.Add([System.Security.Cryptography.X509Certificates.X509BasicConstraintsExtension]::new($false, $false, 0, $true))
    $request.CertificateExtensions.Add([System.Security.Cryptography.X509Certificates.X509KeyUsageExtension]::new('DigitalSignature', $true))
    $serverAuth = [System.Security.Cryptography.OidCollection]::new()
    $null = $serverAuth.Add([System.Security.Cryptography.Oid]::new('1.3.6.1.5.5.7.3.1'))
    $request.CertificateExtensions.Add([System.Security.Cryptography.X509Certificates.X509EnhancedKeyUsageExtension]::new($serverAuth, $false))
    $request.CertificateExtensions.Add([System.Security.Cryptography.X509Certificates.X509SubjectKeyIdentifierExtension]::new($request.PublicKey, $false))
    $request.CertificateExtensions.Add([System.Security.Cryptography.X509Certificates.X509AuthorityKeyIdentifierExtension]::CreateFromCertificate($ca, $true, $false))

    $now = [datetimeoffset]::UtcNow
    $notAfter = $now.AddDays($ValidDays)
    if ($notAfter -gt $ca.NotAfter) {
        $notAfter = [datetimeoffset]$ca.NotAfter
    }
    # A random, positive serial number of 16 bytes (the first bit 0 keeps it positive).
    $serial = [System.Security.Cryptography.RandomNumberGenerator]::GetBytes(16)
    $serial[0] = $serial[0] -band 0x7F
    $signer = [System.Security.Cryptography.X509Certificates.X509SignatureGenerator]::CreateForECDsa($caKey)
    $certificate = $request.Create($ca.SubjectName, $signer, $now.AddHours(-1), $notAfter, $serial)

    [pscustomobject]@{
        CertificatePem = $certificate.ExportCertificatePem() + "`n"
        KeyPem         = $key.ExportPkcs8PrivateKeyPem() + "`n"
        Thumbprint     = $certificate.GetCertHashString([System.Security.Cryptography.HashAlgorithmName]::SHA256).ToLowerInvariant()
        NotAfter       = $certificate.NotAfter.ToUniversalTime()
    }
}
