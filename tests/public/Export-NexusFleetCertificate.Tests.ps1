[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll are used in AfterAll; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    $null = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force -PassThru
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

    It 'makes nothing with -WhatIf, and logs the dry run' {
        $path = Join-Path -Path $TestDrive -ChildPath 'whatif.pem'

        Export-NexusFleetCertificate -Path $path -WhatIf | Should -BeNullOrEmpty

        Test-Path -Path $path | Should -BeFalse
        Test-Path -Path (Join-Path -Path $env:NEXUSFLEET_HOME -ChildPath 'tls/nexusfleet-ca.pem') | Should -BeFalse
        Get-ChildItem -Path (Join-Path -Path $env:NEXUSFLEET_HOME -ChildPath 'logs') -Recurse -Filter 'run.log' |
            Get-Content -Raw | Should -Match 'plan only'
    }
}
