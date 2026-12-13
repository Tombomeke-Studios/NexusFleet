[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks and mocks; the analyzer does not look across script blocks.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Test data: fake secrets, never real ones.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force -PassThru
    $config = & $module { Get-NexusConfig }
    $config.Broker.Host = '10.0.0.2'
    $config.Broker.Port = 5672

    $password = ConvertTo-SecureString -String 'p@ss:word/1' -AsPlainText -Force
    $internal = ConvertTo-SecureString -String 'internal-T0ken' -AsPlainText -Force

    # The plain text of a SecureString, for the assertions.
    function ConvertFrom-TestSecret {
        param([securestring]$Secret)
        [System.Net.NetworkCredential]::new('', $Secret).Password
    }
}

AfterAll {
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'Set-NexusAgentSecret' {
    BeforeEach {
        $stored = @{}
        $runContext = & $module { param($Root) Initialize-NexusRunContext -LogRoot $Root } $TestDrive
        Mock -ModuleName NexusFleet -CommandName Initialize-NexusRunContext -MockWith { $runContext }
        Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith { $config }
        Mock -ModuleName NexusFleet -CommandName Get-NexusSecretStore -MockWith { 'File' }
        Mock -ModuleName NexusFleet -CommandName Save-NexusStoredToken -MockWith { $stored[$SecretName] = $Token }
        Mock -ModuleName NexusFleet -CommandName Read-NexusAnswer -MockWith { throw "unexpected question: $Prompt" }
    }

    It 'never asks anything when every parameter is given (other tools can call it)' {
        $result = Set-NexusAgentSecret -BrokerUser 'nexusinfra' -BrokerPassword $password -InternalApiToken $internal

        Should -Invoke -ModuleName NexusFleet -CommandName Read-NexusAnswer -Times 0 -Exactly
        $result.PSObject.TypeNames | Should -Contain 'NexusFleet.AgentSecret'
        $result.Saved | Should -BeTrue
        $result.Store | Should -Be 'File'
    }

    It 'builds the broker URL from Broker.Host and Broker.Port, with the user and password encoded' {
        $null = Set-NexusAgentSecret -BrokerUser 'nexusinfra' -BrokerPassword $password -InternalApiToken $internal

        ConvertFrom-TestSecret $stored['NexusFleet-RabbitMqUrl'] | Should -Be 'amqp://nexusinfra:p%40ss%3Aword%2F1@10.0.0.2:5672'
        ConvertFrom-TestSecret $stored['NexusFleet-InternalApiToken'] | Should -Be 'internal-T0ken'
    }

    It 'puts an IPv6 broker host in brackets' {
        $ipv6 = @{ Broker = @{ Host = 'fd00::2'; Port = 5672 }; Secrets = $config.Secrets; Agent = $config.Agent; Log = $config.Log }
        Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith { $ipv6 }

        $null = Set-NexusAgentSecret -BrokerUser 'nexusinfra' -BrokerPassword $password -InternalApiToken $internal

        ConvertFrom-TestSecret $stored['NexusFleet-RabbitMqUrl'] | Should -BeLike 'amqp://nexusinfra:*@`[fd00::2`]:5672'
    }

    It 'asks only what is missing: the user (default nexusinfra), the password and the token, the secrets hidden' {
        Mock -ModuleName NexusFleet -CommandName Read-NexusAnswer -ParameterFilter { $Prompt -like 'Broker user*' } -MockWith { $Default }
        Mock -ModuleName NexusFleet -CommandName Read-NexusAnswer -ParameterFilter { $Prompt -like 'Broker password*' } -MockWith { $password }
        Mock -ModuleName NexusFleet -CommandName Read-NexusAnswer -ParameterFilter { $Prompt -eq 'INTERNAL_API_TOKEN' } -MockWith { $internal }

        $result = Set-NexusAgentSecret

        $result.BrokerUser | Should -Be 'nexusinfra'
        Should -Invoke -ModuleName NexusFleet -CommandName Read-NexusAnswer -Times 1 -Exactly -ParameterFilter { $Prompt -like 'Broker user*' -and $Default -eq 'nexusinfra' }
        Should -Invoke -ModuleName NexusFleet -CommandName Read-NexusAnswer -Times 1 -Exactly -ParameterFilter { $Prompt -like 'Broker password*' -and $AsSecureString }
        Should -Invoke -ModuleName NexusFleet -CommandName Read-NexusAnswer -Times 1 -Exactly -ParameterFilter { $Prompt -eq 'INTERNAL_API_TOKEN' -and $AsSecureString }
        ConvertFrom-TestSecret $stored['NexusFleet-RabbitMqUrl'] | Should -Be 'amqp://nexusinfra:p%40ss%3Aword%2F1@10.0.0.2:5672'
    }

    It 'refuses an empty <Name>, and stores nothing' -ForEach @(
        @{ Name = 'broker password' }
        @{ Name = 'INTERNAL_API_TOKEN' }
    ) {
        Mock -ModuleName NexusFleet -CommandName Read-NexusAnswer -MockWith { [securestring]::new() }

        $arguments = @{ BrokerUser = 'nexusinfra' }
        if ($Name -ne 'broker password') { $arguments.BrokerPassword = $password }
        { Set-NexusAgentSecret @arguments } | Should -Throw -ErrorId 'NexusFleet.AgentSecretEmpty*' -ExpectedMessage "*$Name*"
        Should -Invoke -ModuleName NexusFleet -CommandName Save-NexusStoredToken -Times 0 -Exactly
    }

    It 'refuses a password with the brackets of an example, and stores nothing' {
        $example = ConvertTo-SecureString -String '<RABBITMQ_PASS>' -AsPlainText -Force

        { Set-NexusAgentSecret -BrokerUser 'nexusinfra' -BrokerPassword $example -InternalApiToken $internal } |
            Should -Throw -ErrorId 'NexusFleet.BrokerUrlInvalid*'
        Should -Invoke -ModuleName NexusFleet -CommandName Save-NexusStoredToken -Times 0 -Exactly
    }

    It 'checks but stores nothing with -WhatIf' {
        $result = Set-NexusAgentSecret -BrokerUser 'nexusinfra' -BrokerPassword $password -InternalApiToken $internal -WhatIf

        $result.Saved | Should -BeFalse
        Should -Invoke -ModuleName NexusFleet -CommandName Save-NexusStoredToken -Times 0 -Exactly
    }

    It 'never shows a secret in its output or its log' {
        $result = Set-NexusAgentSecret -BrokerUser 'nexusinfra' -BrokerPassword $password -InternalApiToken $internal

        ($result | Out-String) | Should -Not -Match 'p@ss|internal-T0ken'
        $log = Get-Content -Path (Join-Path -Path $runContext.LogDirectory -ChildPath 'run.log') -Raw
        $log | Should -Match 'Agent secrets for broker 10\.0\.0\.2:5672 as user nexusinfra stored \(File\)'
        $log | Should -Not -Match 'p@ss|p%40ss|internal-T0ken'
    }

    Context 'Portainer: -AgentSecret (K28)' {
        It 'stores the AGENT_SECRET under Portainer.AgentSecretName without asking anything' {
            $agentSecret = ConvertTo-SecureString -String 'portainer-Agent-S3cret' -AsPlainText -Force

            $result = Set-NexusAgentSecret -AgentSecret $agentSecret

            $stored.Keys | Should -Be @('NexusFleet-PortainerAgentSecret')
            ConvertFrom-TestSecret $stored['NexusFleet-PortainerAgentSecret'] | Should -Be 'portainer-Agent-S3cret'
            $result.Saved | Should -BeTrue
            $result.BrokerHost | Should -BeNullOrEmpty
            Should -Invoke -ModuleName NexusFleet -CommandName Read-NexusAnswer -Times 0 -Exactly
        }

        It 'refuses an empty AGENT_SECRET' {
            { Set-NexusAgentSecret -AgentSecret ([securestring]::new()) } | Should -Throw -ErrorId 'NexusFleet.AgentSecretEmpty*'
        }

        It 'stores nothing with -WhatIf, and never shows the secret in its log' {
            $agentSecret = ConvertTo-SecureString -String 'portainer-Agent-S3cret' -AsPlainText -Force

            $result = Set-NexusAgentSecret -AgentSecret $agentSecret -WhatIf

            $result.Saved | Should -BeFalse
            Should -Invoke -ModuleName NexusFleet -CommandName Save-NexusStoredToken -Times 0 -Exactly
            Get-Content -Path (Join-Path -Path $runContext.LogDirectory -ChildPath 'run.log') -Raw | Should -Not -Match 'portainer-Agent-S3cret'
        }

        It 'cannot be combined with the NexusInfra parameters' {
            $agentSecret = ConvertTo-SecureString -String 'portainer-Agent-S3cret' -AsPlainText -Force

            { Set-NexusAgentSecret -AgentSecret $agentSecret -BrokerUser 'nexusinfra' } | Should -Throw -ErrorId 'AmbiguousParameterSet*'
        }
    }
}
