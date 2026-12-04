[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll are used in It blocks; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../../NexusFleet.psd1') -Force -PassThru
}

AfterAll {
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'The NexusInfra connector' {
    It 'is registered with its config sections' {
        $connector = & $module { Get-NexusConnector -Name 'NexusInfra' }

        $connector.ConfigSection | Should -Be @('Api', 'Agent', 'Broker', 'Health', 'Servers')
    }

    It 'is the platform of the default config' {
        (& $module { Get-NexusConfig -LocalPath (Join-Path -Path $TestDrive -ChildPath 'none.psd1') }).Platform | Should -Be 'NexusInfra'
    }

    It 'runs the shared Docker step and its own four steps, in this order' {
        $steps = & $module { Get-NexusStep -Connector 'NexusInfra' }

        $steps.Name | Should -Be @('Docker', 'RegisterNode', 'AgentContainer', 'VerifyHealthy', 'AgentReachable')
        ($steps | Where-Object Name -NE 'Docker').Connector | Should -Be @('NexusInfra', 'NexusInfra', 'NexusInfra', 'NexusInfra')
    }
}
