[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll are used in It blocks; the analyzer does not look across script blocks.')]
param()

Describe 'Get-NexusAgentConfig' {
    BeforeAll {
        . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/core/Register-NexusConnector.ps1')
        . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/core/Get-NexusConnector.ps1')
        . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/core/Get-NexusAgentConfig.ps1')
        Register-NexusConnector -Name 'NexusInfra'
        Register-NexusConnector -Name 'Portainer' -AgentSection 'PortainerAgent'
        $config = @{
            Platform       = 'NexusInfra'
            Agent          = @{ ContainerName = 'nexusinfra-node-agent' }
            PortainerAgent = @{ ContainerName = 'portainer_agent' }
        }
    }

    It 'gives the agent section of the platform the config chooses' {
        (Get-NexusAgentConfig -Config $config).ContainerName | Should -Be 'nexusinfra-node-agent'

        $config.Platform = 'Portainer'
        (Get-NexusAgentConfig -Config $config).ContainerName | Should -Be 'portainer_agent'
    }

    It 'stops with NexusFleet.UnknownPlatform for a platform no connector has' {
        $config.Platform = 'Nomad'

        { Get-NexusAgentConfig -Config $config } | Should -Throw -ErrorId 'NexusFleet.UnknownPlatform*'
    }
}
