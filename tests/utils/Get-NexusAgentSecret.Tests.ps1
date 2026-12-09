# Where a run's agent secrets come from (K23): given > stored by Set-NexusAgentSecret > NexusInfra's .env.
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll are used in It blocks and mocks; the analyzer does not look across script blocks.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Test data: fake secrets, never real ones.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force -PassThru
    $given = ConvertTo-SecureString -String 'given' -AsPlainText -Force
    $stored = ConvertTo-SecureString -String 'stored' -AsPlainText -Force
    $fromEnv = ConvertTo-SecureString -String 'from-env' -AsPlainText -Force
    $names = @{ RabbitMqUrl = 'NexusFleet-RabbitMqUrl'; InternalApiToken = 'NexusFleet-InternalApiToken' }
    $withEnv = @{ Agent = @{ SecretNames = $names }; ControlPlane = @{ EnvFile = '/srv/.env' } }
    $withoutEnv = @{ Agent = @{ SecretNames = $names }; ControlPlane = @{ EnvFile = '' } }

    function Get-StoreError {
        param([string]$ErrorId)
        [System.Management.Automation.ErrorRecord]::new([System.InvalidOperationException]::new('nothing stored'), $ErrorId, 'ObjectNotFound', $null)
    }
    function Read-Plain {
        param([securestring]$Value)
        [System.Net.NetworkCredential]::new('', $Value).Password
    }
}

AfterAll {
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'Get-NexusAgentSecret' {
    BeforeEach {
        Mock -ModuleName NexusFleet -CommandName Get-NexusControlPlaneSecret -MockWith { @{ RabbitMqUrl = $fromEnv; InternalApiToken = $fromEnv } }
    }

    It 'uses given values and asks nothing else' {
        Mock -ModuleName NexusFleet -CommandName Get-NexusStoredToken -MockWith { $stored }

        $secrets = & $module { param($Config, $Value) Get-NexusAgentSecret -Config $Config -RabbitMqUrl $Value -InternalApiToken $Value } $withEnv $given

        Read-Plain $secrets.RabbitMqUrl | Should -Be 'given'
        Should -Invoke -ModuleName NexusFleet -CommandName Get-NexusStoredToken -Times 0 -Exactly
        Should -Invoke -ModuleName NexusFleet -CommandName Get-NexusControlPlaneSecret -Times 0 -Exactly
    }

    It 'prefers what Set-NexusAgentSecret stored over the .env (a value set by hand)' {
        Mock -ModuleName NexusFleet -CommandName Get-NexusStoredToken -MockWith { $stored }

        $secrets = & $module { param($Config) Get-NexusAgentSecret -Config $Config } $withEnv

        Read-Plain $secrets.InternalApiToken | Should -Be 'stored'
        Should -Invoke -ModuleName NexusFleet -CommandName Get-NexusControlPlaneSecret -Times 0 -Exactly
    }

    It 'reads the .env once when nothing is stored' {
        Mock -ModuleName NexusFleet -CommandName Get-NexusStoredToken -MockWith { throw (Get-StoreError -ErrorId 'NexusFleet.TokenNotStored') }

        $secrets = & $module { param($Config) Get-NexusAgentSecret -Config $Config } $withEnv

        Read-Plain $secrets.RabbitMqUrl | Should -Be 'from-env'
        Read-Plain $secrets.InternalApiToken | Should -Be 'from-env'
        Should -Invoke -ModuleName NexusFleet -CommandName Get-NexusControlPlaneSecret -Times 1 -Exactly
    }

    It 'names every way, the .env first, when nothing is stored and no .env is set (<Store>, #225)' -ForEach @(
        @{ Store = 'NexusFleet.TokenNotStored' }
        @{ Store = 'NexusFleet.SecretManagementMissing' }
    ) {
        Mock -ModuleName NexusFleet -CommandName Get-NexusStoredToken -MockWith { throw (Get-StoreError -ErrorId $Store) }

        { & $module { param($Config) Get-NexusAgentSecret -Config $Config } $withoutEnv } |
            Should -Throw -ErrorId 'NexusFleet.AgentSecretMissing*' -ExpectedMessage "*Fix, the simplest first*.env*Start-NexusFleetSetup*ControlPlane.EnvFile*Set-NexusAgentSecret*-RabbitMqUrl*"
    }

    It 'never hides a vault that fails behind the .env' {
        Mock -ModuleName NexusFleet -CommandName Get-NexusStoredToken -MockWith { throw (Get-StoreError -ErrorId 'NexusFleet.SecretFileUnsupported') }

        { & $module { param($Config) Get-NexusAgentSecret -Config $Config } $withEnv } | Should -Throw -ErrorId 'NexusFleet.SecretFileUnsupported*'
        Should -Invoke -ModuleName NexusFleet -CommandName Get-NexusControlPlaneSecret -Times 0 -Exactly
    }
}
