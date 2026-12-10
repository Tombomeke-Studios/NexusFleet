[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks and mocks; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    foreach ($file in 'core/ConvertTo-NexusCommandResult', 'transports/New-NexusAskPassFile', 'transports/Invoke-NexusSshClient',
        'transports/Invoke-NexusHostCommand', 'utils/Get-NexusSshParameter', 'utils/Get-NexusUserFolder', 'core/Get-NexusHostReadiness') {
        . (Join-Path -Path $PSScriptRoot -ChildPath "../../src/$file.ps1")
    }

    $hostInfo = [pscustomobject]@{
        PSTypeName = 'NexusFleet.Host'; Name = 'node-192-168-0-50'; Address = '192.168.0.50'; Port = 22; User = 'tom'
        Location = 'home'; Role = $null; KeyFile = $null; AgentUrl = 'http://192.168.0.50:9100'
    }
    $config = @{ Ssh = @{ ConnectTimeoutSeconds = 7; KnownHostsFile = '' } }

    function Get-Answer {
        param([int]$ExitCode, [string]$StdErr)
        $stdErrLines = if ($StdErr) { @($StdErr) } else { @() }
        ConvertTo-NexusCommandResult -HostName '192.168.0.50' -ExitCode $ExitCode -StdErr $stdErrLines
    }
}

Describe 'Get-NexusHostReadiness' {
    BeforeEach {
        $savedHome = $env:NEXUSFLEET_HOME
        $env:NEXUSFLEET_HOME = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid())
        $answers = @{ Default = 0; DefaultErr = ''; OwnKey = 0 }
        Mock -CommandName Invoke-NexusHostCommand -MockWith {
            if ($KeyFile -like '*nexusfleet_ed25519') { Get-Answer -ExitCode $answers.OwnKey }
            else { Get-Answer -ExitCode $answers.Default -StdErr $answers.DefaultErr }
        }
    }

    AfterEach {
        $env:NEXUSFLEET_HOME = $savedHome
    }

    It 'asks the host with one quick sudo -n call' {
        $null = Get-NexusHostReadiness -HostInfo $hostInfo -Config $config

        Should -Invoke -CommandName Invoke-NexusHostCommand -Times 1 -Exactly -ParameterFilter { $Command -eq 'sudo -n true' -and $UserName -eq 'tom' }
    }

    It 'is Ready when the key works and sudo needs no password' {
        (Get-NexusHostReadiness -HostInfo $hostInfo -Config $config).State | Should -Be 'Ready'
    }

    It 'is NeedsKey when the host refuses the key' {
        $answers.Default = 255
        $answers.DefaultErr = 'tom@192.168.0.50: Permission denied (publickey,password).'

        (Get-NexusHostReadiness -HostInfo $hostInfo -Config $config).State | Should -Be 'NeedsKey'
    }

    It 'is NeedsSudo when sudo asks for a password' {
        $answers.Default = 1

        (Get-NexusHostReadiness -HostInfo $hostInfo -Config $config).State | Should -Be 'NeedsSudo'
    }

    It 'is Unreachable when the host does not answer' {
        $answers.Default = 255
        $answers.DefaultErr = 'ssh: connect to host 192.168.0.50 port 22: Connection timed out'

        (Get-NexusHostReadiness -HostInfo $hostInfo -Config $config).State | Should -Be 'Unreachable'
    }

    It 'tries NexusFleet''s own key when the host refuses ssh''s own keys, and returns it' {
        $answers.Default = 255
        $answers.DefaultErr = 'Permission denied (publickey,password).'
        $ownKey = Join-Path -Path (Join-Path -Path $env:NEXUSFLEET_HOME -ChildPath 'ssh') -ChildPath 'nexusfleet_ed25519'
        $null = New-Item -ItemType File -Path $ownKey -Force

        $result = Get-NexusHostReadiness -HostInfo $hostInfo -Config $config

        $result.State | Should -Be 'Ready'
        $result.KeyFile | Should -Be $ownKey
    }

    It 'does not try another key when the host has a key file of its own' {
        $withKey = $hostInfo.PSObject.Copy()
        $withKey.KeyFile = '/keys/azure.pem'
        $answers.Default = 255
        $answers.DefaultErr = 'Permission denied (publickey).'
        $null = New-Item -ItemType File -Path (Join-Path -Path (Join-Path -Path $env:NEXUSFLEET_HOME -ChildPath 'ssh') -ChildPath 'nexusfleet_ed25519') -Force

        $result = Get-NexusHostReadiness -HostInfo $withKey -Config $config

        $result.State | Should -Be 'NeedsKey'
        $result.KeyFile | Should -Be '/keys/azure.pem'
        Should -Invoke -CommandName Invoke-NexusHostCommand -Times 1 -Exactly
    }

    It 'never throws' {
        Mock -CommandName Invoke-NexusHostCommand -MockWith { throw 'ssh is gone' }

        (Get-NexusHostReadiness -HostInfo $hostInfo -Config $config).State | Should -Be 'Unreachable'
    }
}
