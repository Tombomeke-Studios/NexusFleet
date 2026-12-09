BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/Test-NexusInputRedirected.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/Test-NexusInteractive.ps1')
}

Describe 'Test-NexusInteractive' {
    It 'is false when the input comes from a pipe or a file: nobody can answer' {
        Mock -CommandName Test-NexusInputRedirected -MockWith { $true }

        Test-NexusInteractive | Should -BeFalse
    }

    It 'does not depend on the PowerShell host, so the VS Code terminal counts too (#227)' {
        Mock -CommandName Test-NexusInputRedirected -MockWith { $false }

        Test-NexusInteractive | Should -Be ([System.Environment]::UserInteractive)
    }
}
