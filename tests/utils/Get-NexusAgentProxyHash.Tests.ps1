BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/ConvertTo-NexusCaddyfile.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/Get-NexusAgentProxyHash.ps1')
    function Get-TestConfig {
        param([string[]]$AllowFrom = @('10.0.0.2'), [int]$Port = 9101, [bool]$Tls = $false)
        @{ Agent = @{ Port = 9100; Proxy = @{ Port = $Port; AllowFrom = $AllowFrom; Tls = @{ Enabled = $Tls } } } }
    }
}

Describe 'Get-NexusAgentProxyHash' {
    It 'is the SHA-256 of the Caddyfile, as sha256sum on the host prints it' {
        $text = ConvertTo-NexusCaddyfile -Port 9101 -TargetPort 9100 -AllowFrom '10.0.0.2'
        $expected = (Get-FileHash -InputStream ([System.IO.MemoryStream]::new([System.Text.Encoding]::UTF8.GetBytes($text))) -Algorithm SHA256).Hash.ToLowerInvariant()

        Get-NexusAgentProxyHash -Config (Get-TestConfig) | Should -BeExactly $expected
    }

    It 'changes when the allowlist or the port changes' {
        $hash = Get-NexusAgentProxyHash -Config (Get-TestConfig)

        Get-NexusAgentProxyHash -Config (Get-TestConfig -AllowFrom '10.0.0.3') | Should -Not -Be $hash
        Get-NexusAgentProxyHash -Config (Get-TestConfig -Port 9200) | Should -Not -Be $hash
    }

    It 'changes when TLS is turned on (K34)' {
        Get-NexusAgentProxyHash -Config (Get-TestConfig -Tls $true) | Should -Not -Be (Get-NexusAgentProxyHash -Config (Get-TestConfig))
    }
}
