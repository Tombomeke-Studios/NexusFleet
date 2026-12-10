# Integration test: preparing a fresh host (K24) with the real ssh client, SSH_ASKPASS and sudo -S, against the E1 lab
# container (./lab/E1-transport/Start-LabTarget.ps1 -PlainOnly). Its user "fresh" logs in with a password and may use
# sudo only with that password, like a freshly installed Ubuntu. Skipped when the lab target is not there.
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll are used in It blocks; the analyzer does not look across script blocks.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Test data: the lab password of the lab container, not a secret.')]
param()

BeforeAll {
    foreach ($file in 'core/ConvertTo-NexusCommandResult', 'transports/New-NexusAskPassFile', 'transports/Invoke-NexusSshClient',
        'transports/Invoke-NexusHostCommand', 'utils/Get-NexusSshParameter', 'utils/ConvertFrom-NexusFactLine', 'utils/Get-NexusUserFolder',
        'utils/Get-NexusSshKey', 'core/Get-NexusHostReadiness', 'core/Invoke-NexusHostBootstrap') {
        . (Join-Path -Path $PSScriptRoot -ChildPath "../../src/$file.ps1")
    }

    $keyFolder = Join-Path -Path $PSScriptRoot -ChildPath '../../lab/E1-transport/.keys'
    $labAvailable = (Test-Path -Path (Join-Path -Path $keyFolder -ChildPath 'id_ed25519')) -and
    (Test-Connection -TargetName '127.0.0.1' -TcpPort 2222 -TimeoutSeconds 2 -Quiet)

    # A key of its own for every run, so the first run of this file always adds one.
    $savedHome = $env:NEXUSFLEET_HOME
    $env:NEXUSFLEET_HOME = Join-Path -Path $TestDrive -ChildPath 'user-folder'
    $config = @{ Ssh = @{ ConnectTimeoutSeconds = 10; KnownHostsFile = (Join-Path -Path $keyFolder -ChildPath 'known_hosts') } }
    $fresh = [pscustomobject]@{
        PSTypeName = 'NexusFleet.Host'; Name = 'e1-fresh'; Address = '127.0.0.1'; Port = 2222; User = 'fresh'
        Location = 'lab'; Role = $null; KeyFile = $null; AgentUrl = 'http://127.0.0.1:9100'
    }
    $password = ConvertTo-SecureString -String 'fresh-lab-password' -AsPlainText -Force
}

AfterAll {
    $env:NEXUSFLEET_HOME = $savedHome
}

Describe 'Invoke-NexusHostBootstrap against the lab container' -Tag 'Integration' {
    BeforeEach {
        if (-not $labAvailable) {
            Set-ItResult -Skipped -Because 'the E1 lab target is not running (./lab/E1-transport/Start-LabTarget.ps1 -PlainOnly)'
        }
    }

    It 'sees that the fresh host does not know NexusFleet''s key' {
        $key = Get-NexusSshKey
        $withKey = $fresh.PSObject.Copy()
        $withKey.KeyFile = $key.KeyFile

        (Get-NexusHostReadiness -HostInfo $withKey -Config $config).State | Should -Be 'NeedsKey'
    }

    It 'refuses a wrong password, and changes nothing' {
        $key = Get-NexusSshKey
        $withKey = $fresh.PSObject.Copy()
        $withKey.KeyFile = $key.KeyFile
        $wrong = ConvertTo-SecureString -String 'not-the-password' -AsPlainText -Force

        $result = Invoke-NexusHostBootstrap -HostInfo $withKey -Config $config -Password $wrong -PublicKey $key.PublicKey

        $result.Success | Should -BeFalse
        $result.Error | Should -Match 'refused the password for fresh'
        (Get-NexusHostReadiness -HostInfo $withKey -Config $config).State | Should -Be 'NeedsKey'
    }

    It 'prepares it with the password: afterwards the key works and sudo needs no password' {
        $key = Get-NexusSshKey
        $withKey = $fresh.PSObject.Copy()
        $withKey.KeyFile = $key.KeyFile

        $result = Invoke-NexusHostBootstrap -HostInfo $withKey -Config $config -Password $password -PublicKey $key.PublicKey

        $result.Success | Should -BeTrue
        $result.Error | Should -BeNullOrEmpty
        $result.Detail | Should -Match '^key added'
        (Get-NexusHostReadiness -HostInfo $withKey -Config $config).State | Should -Be 'Ready'
        $ssh = Get-NexusSshParameter -HostInfo $withKey -Config $config
        (Invoke-NexusHostCommand @ssh -Command 'sudo -n cat /etc/sudoers.d/nexusfleet-fresh').StdOut | Should -Be 'fresh ALL=(ALL) NOPASSWD:ALL'
    }

    It 'changes nothing the second time' {
        $key = Get-NexusSshKey
        $withKey = $fresh.PSObject.Copy()
        $withKey.KeyFile = $key.KeyFile

        $result = Invoke-NexusHostBootstrap -HostInfo $withKey -Config $config -Password $password -PublicKey $key.PublicKey

        $result.Success | Should -BeTrue
        $result.Changed | Should -BeFalse
    }

    It 'finds NexusFleet''s own key for a host without a key file' {
        $result = Get-NexusHostReadiness -HostInfo $fresh -Config $config

        $result.State | Should -Be 'Ready'
        $result.KeyFile | Should -Be (Get-NexusSshKey).KeyFile
    }
}
