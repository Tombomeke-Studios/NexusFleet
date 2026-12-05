BeforeAll {
    foreach ($file in 'Merge-NexusHashtable', 'Get-NexusUserFolder', 'Get-NexusConfig', 'Get-NexusSecretStore', 'Test-NexusSecretStorage') {
        . (Join-Path -Path $PSScriptRoot -ChildPath "../../src/utils/$file.ps1")
    }
    Import-Module -Name Microsoft.PowerShell.SecretManagement
}

Describe 'Test-NexusSecretStorage' {
    BeforeEach {
        Mock -CommandName Get-NexusConfig -MockWith { @{ Secrets = @{ Store = 'SecretManagement' } } }
    }

    It 'is true for the file store (Secrets.Store File, Windows), without asking SecretManagement' {
        Mock -CommandName Get-NexusSecretStore -MockWith { 'File' }
        Mock -CommandName Get-SecretVault -MockWith { }

        Test-NexusSecretStorage | Should -BeTrue
        Should -Invoke -CommandName Get-SecretVault -Times 0 -Exactly
    }

    It 'is true when SecretManagement has a registered vault' {
        Mock -CommandName Get-SecretVault -MockWith { [pscustomobject]@{ Name = 'NexusFleet' } }

        Test-NexusSecretStorage | Should -BeTrue
    }

    It 'is false when SecretManagement has no vault' {
        Mock -CommandName Get-SecretVault -MockWith { }

        Test-NexusSecretStorage | Should -BeFalse
    }

    It 'is false when SecretManagement is not installed' {
        Mock -CommandName Get-Command -ParameterFilter { $Name -eq 'Get-SecretVault' } -MockWith { $null }

        Test-NexusSecretStorage | Should -BeFalse
    }
}
