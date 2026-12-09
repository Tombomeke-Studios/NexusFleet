BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/Test-NexusInputRedirected.ps1')
}

Describe 'Test-NexusInputRedirected' {
    It 'answers what the console says' {
        Test-NexusInputRedirected | Should -Be ([System.Console]::IsInputRedirected)
    }
}
