function Test-NexusNodeCertificate {
    <#
    .SYNOPSIS
    Checks a node certificate as the orchestrator would, and says in plain words what is wrong with it (K34).

    .DESCRIPTION
    Returns one sentence per problem; nothing means the certificate can stay. The checks:
      - it can be read (PEM text of one certificate);
      - it is signed by this NexusFleet CA: an X509Chain with only -Authority as the trusted root, without revocation
        checks (a NexusFleet CA publishes no revocation list). A certificate of another or an older CA fails here;
      - it names -Address (the host of the node's agentUrl) as a subject alternative name;
      - it is not valid for less than -RenewDays any more: then it is renewed before it expires.

    .PARAMETER CertificatePem
    The certificate as PEM text, as read from the host.

    .PARAMETER Address
    The address the orchestrator calls the node on.

    .PARAMETER Authority
    The NexusFleet CA's certificate (Get-NexusCertificateAuthority).

    .PARAMETER RenewDays
    Renew a certificate that is valid for fewer days than this (config Agent.Proxy.Tls.RenewDays).

    .EXAMPLE
    Test-NexusNodeCertificate -CertificatePem $pem -Address '10.0.0.5' -Authority (Get-NexusCertificateAuthority) -RenewDays 30

    Nothing when the certificate on the host is good.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowEmptyString()]
        [string]$CertificatePem,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Address,

        [Parameter(Mandatory)]
        [System.Security.Cryptography.X509Certificates.X509Certificate2]$Authority,

        [Parameter(Mandatory)]
        [ValidateRange(0, 3650)]
        [int]$RenewDays
    )

    try {
        $certificate = [System.Security.Cryptography.X509Certificates.X509Certificate2]::CreateFromPem($CertificatePem)
    }
    catch {
        return 'there is no readable certificate'
    }

    $chain = [System.Security.Cryptography.X509Certificates.X509Chain]::new()
    $chain.ChainPolicy.TrustMode = [System.Security.Cryptography.X509Certificates.X509ChainTrustMode]::CustomRootTrust
    $null = $chain.ChainPolicy.CustomTrustStore.Add($Authority)
    $chain.ChainPolicy.RevocationMode = [System.Security.Cryptography.X509Certificates.X509RevocationMode]::NoCheck
    if (-not $chain.Build($certificate)) {
        $reasons = @($chain.ChainStatus | ForEach-Object { $_.StatusInformation.Trim() }) -join ' '
        "the certificate is not one of this NexusFleet CA, or not valid now ($reasons)"
    }
    # The same check Node does on the address of the URL: IP address SANs for an address, DNS SANs for a name.
    if (-not $certificate.MatchesHostname($Address, $false, $false)) {
        "the certificate is not for $Address"
    }
    $left = $certificate.NotAfter.ToUniversalTime() - [datetime]::UtcNow
    if ($left.TotalDays -lt $RenewDays) {
        "the certificate expires on $($certificate.NotAfter.ToUniversalTime().ToString('yyyy-MM-dd')), within $RenewDays days"
    }
}
