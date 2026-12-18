[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll are used in It blocks; the analyzer does not look across script blocks.')]
param()

# The NexusFleet CA and the node certificates of the agent proxy (K34, K43): Get-NexusCertificateAuthority,
# Save-NexusCaKey, Get-NexusCaKey, New-NexusNodeCertificate and Test-NexusNodeCertificate, with real .NET crypto in a
# TestDrive user folder.
BeforeAll {
    foreach ($file in 'Get-NexusUserFolder', 'Save-NexusCaKey', 'Get-NexusCaKey', 'Get-NexusCertificateAuthority',
        'New-NexusNodeCertificate', 'Test-NexusNodeCertificate') {
        . (Join-Path -Path $PSScriptRoot -ChildPath "../../src/utils/$file.ps1")
    }
    $savedUserFolder = $env:NEXUSFLEET_HOME
    $keyName = if ($IsWindows) { 'nexusfleet-ca.key.clixml' } else { 'nexusfleet-ca.key' }
}

AfterAll {
    $env:NEXUSFLEET_HOME = $savedUserFolder
}

Describe 'The NexusFleet CA' {
    BeforeEach {
        $env:NEXUSFLEET_HOME = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString('N'))
    }

    It 'is not made without -Create: NexusFleet.CaMissing' {
        { Get-NexusCertificateAuthority } | Should -Throw -ErrorId 'NexusFleet.CaMissing*'
        { Get-NexusCaKey } | Should -Throw -ErrorId 'NexusFleet.CaMissing*'
    }

    It 'is made once with -Create: an ECDSA P-256 CA of 10 years that may only sign certificates' {
        $ca = Get-NexusCertificateAuthority -Create

        $ca.Subject | Should -Match 'CN=NexusFleet CA'
        [System.Security.Cryptography.X509Certificates.ECDsaCertificateExtensions]::GetECDsaPublicKey($ca).KeySize | Should -Be 256
        $ca.NotAfter | Should -BeGreaterThan (Get-Date).AddYears(9)
        $constraints = $ca.Extensions | Where-Object { $_ -is [System.Security.Cryptography.X509Certificates.X509BasicConstraintsExtension] }
        $constraints.CertificateAuthority | Should -BeTrue
        $constraints.PathLengthConstraint | Should -Be 0
        $usage = $ca.Extensions | Where-Object { $_ -is [System.Security.Cryptography.X509Certificates.X509KeyUsageExtension] }
        $usage.KeyUsages | Should -Be ([System.Security.Cryptography.X509Certificates.X509KeyUsageFlags]'KeyCertSign, CrlSign')
        $ca.HasPrivateKey | Should -BeFalse -Because 'only the public certificate is returned'

        (Get-NexusCertificateAuthority -Create).Thumbprint | Should -Be $ca.Thumbprint -Because 'a second call keeps the CA'
    }

    It 'keeps its key in the tls folder of the user folder, and the key belongs to its certificate' {
        $ca = Get-NexusCertificateAuthority -Create

        Test-Path -Path (Join-Path -Path $env:NEXUSFLEET_HOME -ChildPath "tls/$keyName") | Should -BeTrue
        $key = Get-NexusCaKey
        $data = [byte[]](1, 2, 3)
        $signature = $key.SignData($data, [System.Security.Cryptography.HashAlgorithmName]::SHA256)
        [System.Security.Cryptography.X509Certificates.ECDsaCertificateExtensions]::GetECDsaPublicKey($ca).VerifyData($data, $signature, [System.Security.Cryptography.HashAlgorithmName]::SHA256) | Should -BeTrue
    }

    It 'never writes the key readable to others' {
        $null = Get-NexusCertificateAuthority -Create
        $file = Join-Path -Path $env:NEXUSFLEET_HOME -ChildPath "tls/$keyName"

        if ($IsWindows) {
            # DPAPI: a SecureString, no PEM text.
            Get-Content -Path $file -Raw | Should -Not -Match 'PRIVATE KEY'
        }
        else {
            [System.IO.File]::GetUnixFileMode($file) | Should -Be ([System.IO.UnixFileMode]'UserRead, UserWrite')
            [System.IO.File]::GetUnixFileMode((Split-Path -Path $file -Parent)) | Should -Be ([System.IO.UnixFileMode]'UserRead, UserWrite, UserExecute')
        }
    }

    It 'never overwrites a key' {
        $null = Get-NexusCertificateAuthority -Create
        $secure = [System.Net.NetworkCredential]::new('', 'not a key').SecurePassword

        { Save-NexusCaKey -KeyPem $secure } | Should -Throw '*never overwritten*'
    }

    It 'refuses a key that others may read: NexusFleet.CaKeyUnprotected' -Skip:$IsWindows {
        $null = Get-NexusCertificateAuthority -Create
        $file = Join-Path -Path $env:NEXUSFLEET_HOME -ChildPath 'tls/nexusfleet-ca.key'
        [System.IO.File]::SetUnixFileMode($file, [System.IO.UnixFileMode]'UserRead, UserWrite, GroupRead, OtherRead')

        { Get-NexusCaKey } | Should -Throw -ErrorId 'NexusFleet.CaKeyUnprotected*'
    }
}

Describe 'Node certificates' {
    BeforeAll {
        $env:NEXUSFLEET_HOME = Join-Path -Path $TestDrive -ChildPath 'node-certificates'
        $ca = Get-NexusCertificateAuthority -Create
    }

    It 'names an IP address as an IP address SAN, signed by the CA, for a server only' {
        $made = New-NexusNodeCertificate -Address '10.0.0.5' -ValidDays 365
        $certificate = [System.Security.Cryptography.X509Certificates.X509Certificate2]::CreateFromPem($made.CertificatePem)

        $certificate.MatchesHostname('10.0.0.5', $false, $false) | Should -BeTrue
        $certificate.MatchesHostname('10.0.0.6', $false, $false) | Should -BeFalse
        $certificate.Issuer | Should -Be $ca.Subject
        $usage = $certificate.Extensions | Where-Object { $_ -is [System.Security.Cryptography.X509Certificates.X509EnhancedKeyUsageExtension] }
        @($usage.EnhancedKeyUsages.Value) | Should -Be @('1.3.6.1.5.5.7.3.1')
        ($certificate.Extensions | Where-Object { $_ -is [System.Security.Cryptography.X509Certificates.X509BasicConstraintsExtension] }).CertificateAuthority | Should -BeFalse
        $made.NotAfter | Should -BeGreaterThan ([datetime]::UtcNow.AddDays(364))
        $made.Thumbprint | Should -Be $certificate.GetCertHashString([System.Security.Cryptography.HashAlgorithmName]::SHA256).ToLowerInvariant()
        $made.KeyPem | Should -Match 'BEGIN PRIVATE KEY'
    }

    It 'names a host name as a DNS SAN' {
        $made = New-NexusNodeCertificate -Address 'node1.example.com' -ValidDays 30
        $certificate = [System.Security.Cryptography.X509Certificates.X509Certificate2]::CreateFromPem($made.CertificatePem)

        $certificate.MatchesHostname('node1.example.com', $false, $false) | Should -BeTrue
    }

    It 'gives every certificate its own key' {
        $one = New-NexusNodeCertificate -Address '10.0.0.5' -ValidDays 365
        $two = New-NexusNodeCertificate -Address '10.0.0.5' -ValidDays 365

        $one.KeyPem | Should -Not -Be $two.KeyPem
    }

    It 'is never valid longer than the CA' {
        $made = New-NexusNodeCertificate -Address '10.0.0.5' -ValidDays 3650

        $made.NotAfter | Should -Not -BeGreaterThan $ca.NotAfter.ToUniversalTime()
    }

    Context 'Test-NexusNodeCertificate' {
        It 'finds nothing wrong with a fresh certificate for the address' {
            $made = New-NexusNodeCertificate -Address '10.0.0.5' -ValidDays 365

            @(Test-NexusNodeCertificate -CertificatePem $made.CertificatePem -Address '10.0.0.5' -Authority $ca -RenewDays 30) | Should -HaveCount 0
        }

        It 'says when there is no certificate' {
            Test-NexusNodeCertificate -CertificatePem '' -Address '10.0.0.5' -Authority $ca -RenewDays 30 | Should -Be 'there is no readable certificate'
        }

        It 'says when the certificate is for another address' {
            $made = New-NexusNodeCertificate -Address '10.0.0.5' -ValidDays 365

            Test-NexusNodeCertificate -CertificatePem $made.CertificatePem -Address '10.0.0.9' -Authority $ca -RenewDays 30 |
                Should -Be 'the certificate is not for 10.0.0.9'
        }

        It 'renews a certificate that expires within RenewDays' {
            $made = New-NexusNodeCertificate -Address '10.0.0.5' -ValidDays 20

            Test-NexusNodeCertificate -CertificatePem $made.CertificatePem -Address '10.0.0.5' -Authority $ca -RenewDays 30 |
                Should -Match 'expires on .*, within 30 days'
        }

        It 'refuses a certificate of another CA' {
            $made = New-NexusNodeCertificate -Address '10.0.0.5' -ValidDays 365
            $env:NEXUSFLEET_HOME = Join-Path -Path $TestDrive -ChildPath 'other-ca'
            try {
                $other = Get-NexusCertificateAuthority -Create
            }
            finally {
                $env:NEXUSFLEET_HOME = Join-Path -Path $TestDrive -ChildPath 'node-certificates'
            }

            Test-NexusNodeCertificate -CertificatePem $made.CertificatePem -Address '10.0.0.5' -Authority $other -RenewDays 30 |
                Should -Match 'not one of this NexusFleet CA'
        }
    }
}
