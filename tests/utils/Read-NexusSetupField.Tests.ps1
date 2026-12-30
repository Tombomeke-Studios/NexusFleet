[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeEach/It are used in mocks; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    foreach ($file in 'Read-NexusAnswer', 'Write-NexusSetupMessage', 'Get-NexusNodeName', 'Copy-NexusHashtable', 'Get-NexusDefaultAgentUrl', 'ConvertTo-NexusHostList', 'Read-NexusSetupField') {
        . (Join-Path -Path $PSScriptRoot -ChildPath "../../src/utils/$file.ps1")
    }
}

Describe 'Read-NexusSetupField' {
    BeforeEach {
        $messages = [System.Collections.Generic.List[string]]::new()
        Mock -CommandName Write-NexusSetupMessage -MockWith { $messages.Add($Message) }
    }

    It 'returns a valid answer at once' {
        Mock -CommandName Read-NexusAnswer -MockWith { '20.31.4.5' }

        Read-NexusSetupField -Field 'address' -Prompt 'Address' -AgentPort 9100 | Should -Be '20.31.4.5'
        $messages | Should -HaveCount 0
    }

    It 'shows the inventory''s rule for a wrong <Field> and asks again' -ForEach @(
        @{ Field = 'address'; Wrong = '-oProxyCommand=x'; Right = '20.31.4.5'; Expected = "  address '-oProxyCommand=x' is not a host name, IPv4 or IPv6 address. Please try again." }
        @{ Field = 'user'; Wrong = 'Azure User'; Right = 'azureuser'; Expected = "  user 'Azure User' is not a Linux user name. Please try again." }
        @{ Field = 'name'; Wrong = 'Node 1'; Right = 'node-1'; Expected = "  name 'Node 1' must be lowercase letters, digits and dashes, starting with a letter (max 63). Please try again." }
        @{ Field = 'port'; Wrong = '70000'; Right = '22'; Expected = "  port '70000' must be a whole number 1-65535. Please try again." }
    ) {
        $answers = [System.Collections.Generic.Queue[string]]::new([string[]]@($Wrong, $Right))
        Mock -CommandName Read-NexusAnswer -MockWith { $answers.Dequeue() }

        Read-NexusSetupField -Field $Field -Prompt 'Question' -AgentPort 9100 | Should -Be $Right
        Should -Invoke -CommandName Read-NexusAnswer -Times 2 -Exactly
        $messages | Should -Be @($Expected)
    }

    It 'returns a port as a number, and asks again for text or a port out of range' {
        $answers = [System.Collections.Generic.Queue[string]]::new([string[]]@('ssh', '70000', '2222'))
        Mock -CommandName Read-NexusAnswer -MockWith { $answers.Dequeue() }

        $port = Read-NexusSetupField -Field 'port' -Prompt 'SSH port' -Default '22' -AgentPort 9100

        $port | Should -Be 2222
        $port | Should -BeOfType [int]
        $messages | Should -HaveCount 2
        $messages[0] | Should -Be "  port 'ssh' must be a whole number 1-65535. Please try again."
        Should -Invoke -CommandName Read-NexusAnswer -ParameterFilter { $Prompt -eq 'SSH port' -and $Default -eq '22' }
    }
}
