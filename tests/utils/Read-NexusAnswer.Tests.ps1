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
}
