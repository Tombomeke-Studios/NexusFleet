BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/Get-NexusAgentScheme.ps1')
}

Describe 'Get-NexusAgentScheme' {
    It 'is <Scheme> with the proxy <Proxy> and TLS <Tls>' -ForEach @(
        @{ Proxy = $false; Tls = $false; Scheme = 'http' }
        @{ Proxy = $true; Tls = $false; Scheme = 'http' }
        @{ Proxy = $true; Tls = $true; Scheme = 'https' }
        @{ Proxy = $false; Tls = $true; Scheme = 'http' }
    ) {
        Get-NexusAgentScheme -Config @{ Agent = @{ Proxy = @{ Enabled = $Proxy; Tls = @{ Enabled = $Tls } } } } | Should -Be $Scheme
    }

    It 'is http for a config without a Tls section' {
        Get-NexusAgentScheme -Config @{ Agent = @{ Proxy = @{ Enabled = $true } } } | Should -Be 'http'
    }
}
