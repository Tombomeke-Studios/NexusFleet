[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll are used in AfterAll; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force -PassThru
    $savedUserFolder = $env:NEXUSFLEET_HOME
}

AfterAll {
    $env:NEXUSFLEET_HOME = $savedUserFolder
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'Export-NexusFleetCertificate' {
    BeforeEach {
        $env:NEXUSFLEET_HOME = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString('N'))
    }

    It 'makes the CA the first time and writes only its public certificate' {
        $path = Join-Path -Path $TestDrive -ChildPath 'out/nexusfleet-ca.pem'

        $result = Export-NexusFleetCertificate -Path $path

        $result.PSObject.TypeNames | Should -Contain 'NexusFleet.CaCertificate'
        $text = Get-Content -Path $path -Raw
        $text | Should -Match '^-----BEGIN CERTIFICATE-----'
        $text | Should -Not -Match 'PRIVATE KEY'
        $certificate = [System.Security.Cryptography.X509Certificates.X509Certificate2]::CreateFromPem($text)
        $result.Thumbprint | Should -Be $certificate.GetCertHashString([System.Security.Cryptography.HashAlgorithmName]::SHA256).ToLowerInvariant()
        $result.Subject | Should -Match 'NexusFleet CA'
        $result.Path | Should -Be $path
    }

    It 'exports the same CA every time' {
        $one = Export-NexusFleetCertificate -Path (Join-Path -Path $TestDrive -ChildPath 'one.pem')
        $two = Export-NexusFleetCertificate -Path (Join-Path -Path $TestDrive -ChildPath 'two.pem')

        $two.Thumbprint | Should -Be $one.Thumbprint
    }

    Context '-ServerFolder (K53)' {
        BeforeEach {
            $folder = Join-Path -Path $env:NEXUSFLEET_HOME -ChildPath 'server'
        }

        It 'writes a broker certificate for that address, signed by the CA, with its key and settings' {
            $null = Export-NexusFleetCertificate -ServerFolder $folder -BrokerHost 'broker.example.com'

            $ca = [System.Security.Cryptography.X509Certificates.X509Certificate2]::CreateFromPem((Get-Content -Path "$folder/nexusfleet-ca.pem" -Raw))
            $pem = Get-Content -Path "$folder/broker-tls/broker.crt" -Raw
            & $module { param($Pem, $Ca) Test-NexusNodeCertificate -CertificatePem $Pem -Address 'broker.example.com' -Authority $Ca -RenewDays 1000 } $pem $ca | Should -BeNullOrEmpty
            { [System.Security.Cryptography.X509Certificates.X509Certificate2]::CreateFromPem($pem, (Get-Content -Path "$folder/broker-tls/broker.key" -Raw)) } | Should -Not -Throw
            Get-Content -Path "$folder/broker-tls/tls.conf" -Raw | Should -Match 'listeners.ssl.default = 5671'
        }

        It 'writes files Linux can read, and mounts every file it writes' {
            $null = Export-NexusFleetCertificate -ServerFolder $folder -BrokerHost '10.0.0.2'

            $override = Get-Content -Path "$folder/docker-compose.override.yml" -Raw
            foreach ($file in Get-ChildItem -Path $folder -Recurse -File) {
                Get-Content -Path $file.FullName -Raw | Should -Not -Match "`r"
                if ($file.Name -ne 'docker-compose.override.yml') { $override | Should -Match ([regex]::Escape("/$($file.Name):")) }
            }
        }

        It 'refuses an address that every node would look for on itself' {
            { Export-NexusFleetCertificate -ServerFolder $folder -BrokerHost 'localhost' } | Should -Throw -ErrorId 'NexusFleet.BrokerHostLoopback*'
            Test-Path -Path $folder | Should -BeFalse
        }
    }

    It 'makes nothing with -WhatIf, and logs the dry run' {
        $path = Join-Path -Path $TestDrive -ChildPath 'whatif.pem'

        Export-NexusFleetCertificate -Path $path -WhatIf | Should -BeNullOrEmpty

        Test-Path -Path $path | Should -BeFalse
        Test-Path -Path (Join-Path -Path $env:NEXUSFLEET_HOME -ChildPath 'tls/nexusfleet-ca.pem') | Should -BeFalse
        Get-ChildItem -Path (Join-Path -Path $env:NEXUSFLEET_HOME -ChildPath 'logs') -Recurse -Filter 'run.log' |
            Get-Content -Raw | Should -Match 'plan only'
    }
}
