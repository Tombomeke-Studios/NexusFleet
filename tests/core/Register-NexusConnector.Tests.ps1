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

    It 'keeps the platform operations it is given' {
        Register-NexusConnector -Name 'NexusInfra' -Operation @{ GetNodes = { 'nodes' } }

        $connector = Get-NexusConnector -Name 'NexusInfra'
        & $connector.Operation.GetNodes | Should -Be 'nodes'
        $connector.Operation.Keys | Should -Be @('GetNodes')
    }

    It 'has no operations when it is given none' {
        Register-NexusConnector -Name 'NexusInfra'

        (Get-NexusConnector -Name 'NexusInfra').Operation.Count | Should -Be 0
    }

    It 'refuses an operation name it does not know (a typo would hide the operation)' {
        { Register-NexusConnector -Name 'NexusInfra' -Operation @{ GetNode = { } } } |
            Should -Throw -ExpectedMessage "*unknown operation 'GetNode'*GetNodes*"
    }

    It 'refuses an operation that is not a script block' {
        { Register-NexusConnector -Name 'NexusInfra' -Operation @{ GetNodes = 'GET /nodes' } } |
            Should -Throw -ExpectedMessage "*'GetNodes' must be a script block*"
    }

    It 'keeps the config section of its agent container, Agent when none is given (K27)' {
        Register-NexusConnector -Name 'NexusInfra'
        Register-NexusConnector -Name 'Portainer' -AgentSection 'PortainerAgent'

        (Get-NexusConnector -Name 'NexusInfra').AgentSection | Should -Be 'Agent'
        (Get-NexusConnector -Name 'Portainer').AgentSection | Should -Be 'PortainerAgent'
    }

    It 'knows the operation GetSecrets (the agent secrets of a platform, K28)' {
        Register-NexusConnector -Name 'NexusInfra' -Operation @{ GetSecrets = { @{} } }

        (Get-NexusConnector -Name 'NexusInfra').Operation.Keys | Should -Be @('GetSecrets')
    }
}
