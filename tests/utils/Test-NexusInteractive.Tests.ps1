BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/Test-NexusInteractive.ps1')
}

Describe 'Test-NexusInteractive' {
    It 'returns a boolean' {
        Test-NexusInteractive | Should -BeOfType [bool]
    }
}
