BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/Get-NexusAgentPort.ps1')
}

Describe 'Get-NexusAgentPort' {
    It 'is the agent''s own port when the agent proxy is off' {
        $config = @{ Agent = @{ Port = 9100; Proxy = @{ Enabled = $false; Port = 9101 } } }

        Get-NexusAgentPort -Config $config | Should -Be 9100
    }

    It 'is the proxy''s port when the agent proxy is on (K33): the control plane calls the proxy' {
        $config = @{ Agent = @{ Port = 9100; Proxy = @{ Enabled = $true; Port = 9101 } } }

        Get-NexusAgentPort -Config $config | Should -Be 9101
    }
}
