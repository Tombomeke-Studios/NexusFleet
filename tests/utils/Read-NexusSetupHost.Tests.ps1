[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeEach/It are used in mocks; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    foreach ($file in 'Read-NexusAnswer', 'Write-NexusSetupMessage', 'Copy-NexusHashtable', 'Get-NexusDefaultAgentUrl', 'ConvertTo-NexusHostList', 'Get-NexusNodeName', 'Read-NexusSetupField', 'Read-NexusSetupHost') {
        . (Join-Path -Path $PSScriptRoot -ChildPath "../../src/utils/$file.ps1")
    }
    $keyFile = Join-Path -Path $TestDrive -ChildPath 'azure.pem'
    Set-Content -Path $keyFile -Value 'not a real key'

    # One queue of answers per question (the start of the prompt).
    function Initialize-HostAnswer {
        param([hashtable]$Answer)
        $queues.Clear()
        foreach ($key in $Answer.Keys) {
            $queues[$key] = [System.Collections.Generic.Queue[object]]::new()
            foreach ($value in $Answer[$key]) {
                $queues[$key].Enqueue($value)
            }
        }
    }
    $queues = @{}
}

Describe 'Read-NexusSetupHost' {
    BeforeEach {
        $messages = [System.Collections.Generic.List[string]]::new()
        Mock -CommandName Write-NexusSetupMessage -MockWith { $messages.Add($Message) }
        Mock -CommandName Read-NexusAnswer -MockWith {
            foreach ($key in $queues.Keys) {
                if ($Prompt -like "$key*") {
                    return $queues[$key].Dequeue()
                }
            }
            throw "unexpected question: $Prompt"
        }
        Initialize-HostAnswer -Answer @{
            'Address of the machine' = @('20.31.4.5')
            'SSH user'               = @('azureuser')
            'SSH port'               = @('22')
            'SSH private key'        = @('')
            'Node name'              = @('node-20-31-4-5')
            'Location'               = @('azure')
            'How does the panel'     = @('direct')
        }
    }

    It 'returns an inventory entry with every answer, and offers node- plus the address as the name' {
        $entry = Read-NexusSetupHost -AgentPort 9100

        $entry.address | Should -Be '20.31.4.5'
        $entry.user | Should -Be 'azureuser'
        $entry.port | Should -Be 22
        $entry.name | Should -Be 'node-20-31-4-5'
        $entry.location | Should -Be 'azure'
        $entry.reach | Should -Be 'direct'
        $entry.ContainsKey('keyFile') | Should -BeFalse
        Should -Invoke -CommandName Read-NexusAnswer -ParameterFilter { $Prompt -eq 'Node name' -and $Default -eq 'node-20-31-4-5' }
        Should -Invoke -CommandName Read-NexusAnswer -ParameterFilter { $Prompt -like 'How does the panel*' -and $Default -eq 'direct' -and $Choice -contains 'outbound' }
    }

    It 'offers the previous host''s user, port, key file and location as defaults' {
        $previous = @{ user = 'fleet'; port = 2222; keyFile = $keyFile; location = 'home' }

        $null = Read-NexusSetupHost -Previous $previous -AgentPort 9100

        Should -Invoke -CommandName Read-NexusAnswer -ParameterFilter { $Prompt -like 'SSH user*' -and $Default -eq 'fleet' }
        Should -Invoke -CommandName Read-NexusAnswer -ParameterFilter { $Prompt -eq 'SSH port' -and $Default -eq '2222' }
        Should -Invoke -CommandName Read-NexusAnswer -ParameterFilter { $Prompt -like 'SSH private key*' -and $Default -eq $keyFile }
        Should -Invoke -CommandName Read-NexusAnswer -ParameterFilter { $Prompt -like 'Location*' -and $Default -eq 'home' }
    }

    It 'asks the key file again until it exists, and keeps its full path' {
        $queues['SSH private key'] = [System.Collections.Generic.Queue[object]]::new([object[]]@('missing.pem', $keyFile))

        $entry = Read-NexusSetupHost -AgentPort 9100

        $entry.keyFile | Should -Be (Resolve-Path -LiteralPath $keyFile).ProviderPath
        $messages | Should -Contain "  The file 'missing.pem' does not exist. Give the path of the private key (e.g. ~/.ssh/azure.pem)."
    }

    It 'returns nothing, and says why, for a name or a machine that was entered before' {
        $existing = @(@{ name = 'node-20-31-4-5'; address = '20.31.4.5'; user = 'azureuser'; port = 22; location = 'azure'; reach = 'direct' })

        $entry = Read-NexusSetupHost -Existing $existing -AgentPort 9100

        $entry | Should -BeNullOrEmpty
        $messages | Should -Contain "  name 'node-20-31-4-5' is used more than once. Please enter this host again."
        $messages | Should -Contain '  20.31.4.5:22 is listed more than once. Please enter this host again.'
    }
}
