Describe 'Register-NexusConnector and Get-NexusConnector' {
    BeforeEach {
        # Loading the file starts an empty registry, like loading the module does.
        . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/core/Register-NexusConnector.ps1')
        . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/core/Get-NexusConnector.ps1')
    }

    It 'returns the registered connectors sorted by name' {
        Register-NexusConnector -Name 'Portainer'
        Register-NexusConnector -Name 'NexusInfra'

        (Get-NexusConnector).Name | Should -Be @('NexusInfra', 'Portainer')
    }

    It 'builds a NexusFleet.Connector with its description and config sections' {
        Register-NexusConnector -Name 'NexusInfra' -Description 'Panel' -ConfigSection 'Api', 'Agent'

        $connector = Get-NexusConnector -Name 'NexusInfra'
        $connector.PSObject.TypeNames | Should -Contain 'NexusFleet.Connector'
        $connector.Description | Should -Be 'Panel'
        $connector.ConfigSection | Should -Be @('Api', 'Agent')
    }

    It 'refuses a second connector with the same name' {
        Register-NexusConnector -Name 'NexusInfra'

        { Register-NexusConnector -Name 'NexusInfra' } | Should -Throw -ExpectedMessage "*'NexusInfra'*already registered*"
    }

    It 'refuses a name that is not letters and digits (it is a config value and a folder name)' {
        { Register-NexusConnector -Name 'nexus infra' } | Should -Throw
    }

    It 'names the platforms there are when asked for one no connector has' {
        Register-NexusConnector -Name 'NexusInfra'

        { Get-NexusConnector -Name 'NexusInfr' } | Should -Throw -ErrorId 'NexusFleet.UnknownPlatform*' -ExpectedMessage "*'NexusInfr'*config key Platform*Known platforms: NexusInfra*"
    }
}
