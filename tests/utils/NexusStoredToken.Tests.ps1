[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll are used in It blocks and mocks; the analyzer does not look across script blocks.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Test data: a fake token, never a real secret.')]
param()

# Get-NexusStoredToken and Save-NexusStoredToken: the only two functions that know where secrets live (K20).
BeforeAll {
    foreach ($file in 'Merge-NexusHashtable', 'Get-NexusUserFolder', 'Get-NexusConfig', 'Get-NexusSecretStore', 'Get-NexusStoredToken', 'Save-NexusStoredToken') {
        . (Join-Path -Path $PSScriptRoot -ChildPath "../../src/utils/$file.ps1")
    }
    Import-Module -Name Microsoft.PowerShell.SecretManagement

    $token = ConvertTo-SecureString -String 'nxi_StoredTokenForTests' -AsPlainText -Force
    $savedUserFolder = $env:NEXUSFLEET_HOME
}

AfterAll {
    $env:NEXUSFLEET_HOME = $savedUserFolder
}

Describe 'Get-NexusStoredToken and Save-NexusStoredToken' {
    BeforeEach {
        # A fresh user folder per test, so a file of one test is never seen by the next.
        $env:NEXUSFLEET_HOME = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString('N'))
        Mock -CommandName Get-NexusConfig -MockWith { @{ Secrets = @{ Store = 'Auto' } } }
    }

    Context 'in a file (Secrets.Store File, the default on Windows)' {
        BeforeEach {
            Mock -CommandName Get-NexusSecretStore -MockWith { 'File' }
            Mock -CommandName Set-Secret -MockWith { }
        }

        It 'stores the secret in secrets/NAME.clixml of the user folder and reads it back' {
            Save-NexusStoredToken -SecretName 'NexusFleet-ApiToken' -Token $token

            Test-Path -Path (Join-Path -Path $env:NEXUSFLEET_HOME -ChildPath 'secrets/NexusFleet-ApiToken.clixml') | Should -BeTrue
            $read = Get-NexusStoredToken -SecretName 'NexusFleet-ApiToken'
            $read | Should -BeOfType [securestring]
            [System.Net.NetworkCredential]::new('', $read).Password | Should -Be 'nxi_StoredTokenForTests'
            Should -Invoke -CommandName Set-Secret -Times 0 -Exactly
        }

        It 'never writes the secret as readable text on Windows (DPAPI)' {
            Save-NexusStoredToken -SecretName 'NexusFleet-ApiToken' -Token $token

            $text = Get-Content -Path (Join-Path -Path $env:NEXUSFLEET_HOME -ChildPath 'secrets/NexusFleet-ApiToken.clixml') -Raw
            $text | Should -Match '<SS>'
            if ($IsWindows) {
                # Only Windows encrypts it; on Linux and macOS Secrets.Store File is refused (Get-NexusSecretStore).
                $text | Should -Not -Match 'nxi_StoredTokenForTests'
            }
        }

        It 'never opens the vault when the config says File (an old vault asks for its password)' {
            Mock -CommandName Get-NexusConfig -MockWith { @{ Secrets = @{ Store = 'File' } } }
            Mock -CommandName Get-Secret -MockWith { $token }

            { Get-NexusStoredToken -SecretName 'NexusFleet-ApiToken' } | Should -Throw -ErrorId 'NexusFleet.TokenNotStored*'
            Should -Invoke -CommandName Get-Secret -Times 0 -Exactly
        }

        It 'still finds a secret stored earlier with SecretManagement when there is no file, and says it looks there' {
            Mock -CommandName Get-Secret -MockWith { $token }

            $result = Get-NexusStoredToken -SecretName 'NexusFleet-ApiToken' -WarningVariable warned -WarningAction SilentlyContinue

            "$warned" | Should -Match "may ask for its password.*Secrets.Store = 'File'"
            $result | Should -BeOfType [securestring]
            Should -Invoke -CommandName Get-Secret -Times 1 -Exactly -ParameterFilter { $Name -eq 'NexusFleet-ApiToken' }
        }

        It 'explains how to store it when there is no file and no SecretManagement' {
            Mock -CommandName Get-Command -ParameterFilter { $Name -eq 'Get-Secret' } -MockWith { $null }

            { Get-NexusStoredToken -SecretName 'NexusFleet-RabbitMqUrl' -Label 'RABBITMQ_URL' -StoreHint 'Set-NexusAgentSecret' } |
                Should -Throw -ErrorId 'NexusFleet.TokenNotStored*' -ExpectedMessage "No RABBITMQ_URL stored under 'NexusFleet-RabbitMqUrl'. Store it with: Set-NexusAgentSecret"
        }

        It 'explains a file that cannot be read (another account or computer)' {
            $folder = New-Item -Path (Join-Path -Path $env:NEXUSFLEET_HOME -ChildPath 'secrets') -ItemType Directory -Force
            Set-Content -Path (Join-Path -Path $folder.FullName -ChildPath 'NexusFleet-ApiToken.clixml') -Value 'not xml'

            { Get-NexusStoredToken -SecretName 'NexusFleet-ApiToken' } |
                Should -Throw -ErrorId 'NexusFleet.TokenNotStored*' -ExpectedMessage '*cannot be read*Store it again with: Connect-NexusInfra*'
        }

        It 'explains a file it cannot write' {
            Mock -CommandName Export-Clixml -MockWith { throw 'Access to the path is denied.' }

            { Save-NexusStoredToken -SecretName 'NexusFleet-ApiToken' -Token $token } |
                Should -Throw -ErrorId 'NexusFleet.TokenNotSaved*' -ExpectedMessage "*Could not store the API token in*Access to the path is denied*"
        }
    }

    Context 'with SecretManagement (Secrets.Store SecretManagement, the default on Linux and macOS)' {
        BeforeEach {
            Mock -CommandName Get-NexusSecretStore -MockWith { 'SecretManagement' }
        }

        It 'returns the secret stored under the secret name' {
            Mock -CommandName Get-Secret -MockWith { $token }

            $result = Get-NexusStoredToken -SecretName 'NexusFleet-ApiToken'

            $result | Should -BeOfType [securestring]
            Should -Invoke -CommandName Get-Secret -ParameterFilter { $Name -eq 'NexusFleet-ApiToken' }
        }

        It 'does not read a file, even when one exists' {
            Mock -CommandName Get-Secret -MockWith { $token }
            $folder = New-Item -Path (Join-Path -Path $env:NEXUSFLEET_HOME -ChildPath 'secrets') -ItemType Directory -Force
            Set-Content -Path (Join-Path -Path $folder.FullName -ChildPath 'NexusFleet-ApiToken.clixml') -Value 'not xml'

            $null = Get-NexusStoredToken -SecretName 'NexusFleet-ApiToken'

            Should -Invoke -CommandName Get-Secret -Times 1 -Exactly
        }

        It 'explains how to store a token when none is found' {
            Mock -CommandName Get-Secret -MockWith { throw 'The secret NexusFleet-ApiToken was not found.' }

            { Get-NexusStoredToken -SecretName 'NexusFleet-ApiToken' } |
                Should -Throw -ErrorId 'NexusFleet.TokenNotStored*' -ExpectedMessage '*NexusFleet-ApiToken*Connect-NexusInfra*'
        }

        It 'refuses a stored secret that is not a SecureString' {
            Mock -CommandName Get-Secret -MockWith { 'plain text' }

            { Get-NexusStoredToken -SecretName 'NexusFleet-ApiToken' } | Should -Throw -ExpectedMessage '*not a SecureString*'
        }

        It 'explains how to install SecretManagement when it is missing (reading)' {
            Mock -CommandName Get-Command -ParameterFilter { $Name -eq 'Get-Secret' } -MockWith { $null }

            { Get-NexusStoredToken -SecretName 'NexusFleet-ApiToken' } |
                Should -Throw -ErrorId 'NexusFleet.SecretManagementMissing*' -ExpectedMessage '*Install-Module Microsoft.PowerShell.SecretManagement*'
        }

        It 'stores the secret under the secret name' {
            Mock -CommandName Set-Secret -MockWith { }

            Save-NexusStoredToken -SecretName 'NexusFleet-ApiToken' -Token $token

            Should -Invoke -CommandName Set-Secret -ParameterFilter { $Name -eq 'NexusFleet-ApiToken' -and $SecureStringSecret -is [securestring] }
            Test-Path -Path (Join-Path -Path $env:NEXUSFLEET_HOME -ChildPath 'secrets') | Should -BeFalse
        }

        It 'explains why it does not use a file when SecretManagement is missing (storing)' {
            Mock -CommandName Get-Command -ParameterFilter { $Name -eq 'Set-Secret' } -MockWith { $null }
            Mock -CommandName Set-Secret -MockWith { }

            { Save-NexusStoredToken -SecretName 'NexusFleet-ApiToken' -Token $token } |
                Should -Throw -ErrorId 'NexusFleet.SecretManagementMissing*' -ExpectedMessage '*not encrypted on Linux and macOS*Install-Module Microsoft.PowerShell.SecretManagement*'
            Should -Invoke -CommandName Set-Secret -Times 0 -Exactly
        }

        It 'explains how to register a vault when storing fails' {
            Mock -CommandName Set-Secret -MockWith { throw 'There are currently no extension vaults registered.' }

            { Save-NexusStoredToken -SecretName 'NexusFleet-ApiToken' -Token $token } |
                Should -Throw -ErrorId 'NexusFleet.TokenNotSaved*' -ExpectedMessage '*Register-SecretVault*no extension vaults registered*'
        }
    }
}

Describe 'Get-NexusSecretStore' {
    It 'chooses <Expected> for <Store> on Windows=<OnWindows>' -ForEach @(
        @{ Store = 'Auto'; OnWindows = $true; Expected = 'File' }
        @{ Store = 'Auto'; OnWindows = $false; Expected = 'SecretManagement' }
        @{ Store = 'File'; OnWindows = $true; Expected = 'File' }
        @{ Store = 'SecretManagement'; OnWindows = $true; Expected = 'SecretManagement' }
        @{ Store = 'SecretManagement'; OnWindows = $false; Expected = 'SecretManagement' }
    ) {
        Get-NexusSecretStore -Store $Store -OnWindows $OnWindows | Should -Be $Expected
    }

    It 'refuses File on Linux and macOS, where Export-Clixml does not encrypt' {
        { Get-NexusSecretStore -Store 'File' -OnWindows $false } |
            Should -Throw -ErrorId 'NexusFleet.SecretFileUnsupported*' -ExpectedMessage '*not encrypted*'
    }

    It 'uses this machine''s OS when -OnWindows is not given' {
        Get-NexusSecretStore -Store 'Auto' | Should -Be $(if ($IsWindows) { 'File' } else { 'SecretManagement' })
    }
}
