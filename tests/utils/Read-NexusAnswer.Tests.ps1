[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in It blocks are used in mocks; the analyzer does not look across script blocks.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Test data: a fake secret, never a real one.')]
param()

BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/Test-NexusInputRedirected.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/Read-NexusInputLine.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/tui/Test-NexusScreen.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/Read-NexusAnswer.ps1')
}

Describe 'Read-NexusAnswer' {
    BeforeEach {
        # A terminal, unless a test says otherwise.
        Mock -CommandName Test-NexusInputRedirected -MockWith { $false }
        # Without menus: a choice is asked as text (the menu is tested in tests/tui/Select-NexusItem.Tests.ps1).
        Mock -CommandName Test-NexusScreen -MockWith { $false }
    }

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

    Context 'input from a pipe or a file (#226)' {
        BeforeEach {
            Mock -CommandName Test-NexusInputRedirected -MockWith { $true }
        }

        It 'reads a secret as a line it does not show, never with Read-Host (that ends PowerShell or shows it)' {
            Mock -CommandName Read-Host -MockWith { 'wrong' }
            Mock -CommandName Read-NexusInputLine -MockWith { 'nxi_piped' }

            $answer = Read-NexusAnswer -Prompt 'API token' -AsSecureString

            $answer | Should -BeOfType [securestring]
            [System.Net.NetworkCredential]::new('', $answer).Password | Should -Be 'nxi_piped'
            Should -Invoke -CommandName Read-Host -Times 0 -Exactly
        }

        It 'stops with NexusFleet.InputEnded at the end of the input, for <Kind>' -ForEach @(
            @{ Kind = 'a secret'; Ask = @{ Prompt = 'API token'; AsSecureString = $true } }
            @{ Kind = 'a choice'; Ask = @{ Prompt = 'Try again'; Choice = 'retry', 'skip' } }
            @{ Kind = 'a plain question'; Ask = @{ Prompt = 'SSH user'; Default = 'azureuser' } }
        ) {
            Mock -CommandName Read-Host -MockWith { $null }
            Mock -CommandName Read-NexusInputLine -MockWith { $null }

            { Read-NexusAnswer @Ask } | Should -Throw -ErrorId 'NexusFleet.InputEnded*'
        }
    }
}
