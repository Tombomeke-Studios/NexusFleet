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

    It 'is the port of the platform''s own agent for another platform (K38): PortainerAgent.Port for Portainer' {
        $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force -PassThru
        $config = @{
            Platform       = 'Portainer'
            Agent          = @{ Port = 9100; Proxy = @{ Enabled = $false; Port = 9101 } }
            PortainerAgent = @{ Port = 9001 }
        }

        & $module { param($Config) Get-NexusAgentPort -Config $Config } $config | Should -Be 9001
        Remove-Module -Name NexusFleet -Force
    }
}
