[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in It blocks are used in mocks; the analyzer does not look across script blocks.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Test data: a fake secret, never a real one.')]
param()

BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/Read-NexusAnswer.ps1')
}

Describe 'Read-NexusAnswer' {
    It 'asks the question as the prompt and returns the trimmed answer' {
        Mock -CommandName Read-Host -MockWith { '  azureuser ' }

        Read-NexusAnswer -Prompt 'SSH user' | Should -Be 'azureuser'
        Should -Invoke -CommandName Read-Host -Times 1 -Exactly -ParameterFilter { $Prompt -eq 'SSH user' -and -not $AsSecureString }
    }

    It 'shows the default in brackets and returns it for an empty answer' {
        Mock -CommandName Read-Host -MockWith { '' }

        Read-NexusAnswer -Prompt 'SSH user' -Default 'azureuser' | Should -Be 'azureuser'
        Should -Invoke -CommandName Read-Host -ParameterFilter { $Prompt -eq 'SSH user [azureuser]' }
    }

    It 'returns what was typed instead of the default' {
        Mock -CommandName Read-Host -MockWith { 'ubuntu' }

        Read-NexusAnswer -Prompt 'SSH user' -Default 'azureuser' | Should -Be 'ubuntu'
    }

    It 'asks a secret hidden and returns it as a SecureString' {
        Mock -CommandName Read-Host -MockWith { ConvertTo-SecureString -String 'nxi_typed' -AsPlainText -Force }

        $answer = Read-NexusAnswer -Prompt 'API token' -AsSecureString

        $answer | Should -BeOfType [securestring]
        Should -Invoke -CommandName Read-Host -Times 1 -Exactly -ParameterFilter { $Prompt -eq 'API token' -and $AsSecureString }
    }

    Context 'with -Choice' {
        It 'shows the choices and the default, and returns the choice for <Typed>' -ForEach @(
            @{ Typed = 'skip'; Expected = 'skip' }
            @{ Typed = 'S'; Expected = 'skip' }
            @{ Typed = ' Retry '; Expected = 'retry' }
            @{ Typed = ''; Expected = 'retry' }
        ) {
            $answer = $Typed
            Mock -CommandName Read-Host -MockWith { $answer }

            Read-NexusAnswer -Prompt 'Try again' -Choice 'retry', 'skip' -Default 'retry' | Should -Be $Expected
            Should -Invoke -CommandName Read-Host -Times 1 -Exactly -ParameterFilter { $Prompt -eq 'Try again (retry/skip) [retry]' }
        }

        It 'asks again, with a warning, until the answer is one of the choices' {
            $answers = [System.Collections.Generic.Queue[string]]::new([string[]]@('maybe', '', 'n'))
            Mock -CommandName Read-Host -MockWith { $answers.Dequeue() }

            $result = Read-NexusAnswer -Prompt 'Continue' -Choice 'yes', 'no' -WarningVariable warnings -WarningAction SilentlyContinue

            $result | Should -Be 'no'
            Should -Invoke -CommandName Read-Host -Times 3 -Exactly -ParameterFilter { $Prompt -eq 'Continue (yes/no)' }
            $warnings | Should -HaveCount 2
            "$($warnings[0])" | Should -Be 'Please answer one of: yes, no.'
        }
    }
}
