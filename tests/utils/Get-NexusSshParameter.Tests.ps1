[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks and mocks; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/Get-NexusSshParameter.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/ConvertFrom-NexusJumpHost.ps1')

    $config = @{ Ssh = @{ ConnectTimeoutSeconds = 7; KnownHostsFile = $null } }
    $hostInfo = [pscustomobject]@{ Name = 'node-a'; Address = '10.0.0.5'; Port = 2222; User = 'fleet'; KeyFile = $null }
}

Describe 'Get-NexusSshParameter' {
    It 'takes address, port and user from the host and the time-out from the config' {
        $ssh = Get-NexusSshParameter -HostInfo $hostInfo -Config $config

        $ssh.HostName | Should -Be '10.0.0.5'
        $ssh.Port | Should -Be 2222
        $ssh.UserName | Should -Be 'fleet'
        $ssh.ConnectTimeoutSeconds | Should -Be 7
    }

    It 'leaves out the key and known_hosts file when neither is set, so ssh uses its defaults' {
        $ssh = Get-NexusSshParameter -HostInfo $hostInfo -Config $config

        $ssh.Keys | Should -Not -Contain 'KeyFile'
        $ssh.Keys | Should -Not -Contain 'KnownHostsFile'
    }

    It 'passes the key of the host and the known_hosts file of the config when they are set' {
        $withKey = $hostInfo.PSObject.Copy()
        $withKey.KeyFile = '/keys/node-a'
        $withKnownHosts = @{ Ssh = @{ ConnectTimeoutSeconds = 7; KnownHostsFile = '/keys/known_hosts' } }

        $ssh = Get-NexusSshParameter -HostInfo $withKey -Config $withKnownHosts

        $ssh.KeyFile | Should -Be '/keys/node-a'
        $ssh.KnownHostsFile | Should -Be '/keys/known_hosts'
    }

    It 'passes the keepalive of the config when its interval is set' {
        $withKeepalive = @{ Ssh = @{ ConnectTimeoutSeconds = 7; KnownHostsFile = ''; ServerAliveIntervalSeconds = 15; ServerAliveCountMax = 4 } }

        $ssh = Get-NexusSshParameter -HostInfo $hostInfo -Config $withKeepalive

        $ssh.ServerAliveIntervalSeconds | Should -Be 15
        $ssh.ServerAliveCountMax | Should -Be 4
    }

    It 'leaves the keepalive out when its interval is 0' {
        $keepaliveOff = @{ Ssh = @{ ConnectTimeoutSeconds = 7; KnownHostsFile = ''; ServerAliveIntervalSeconds = 0; ServerAliveCountMax = 4 } }

        $ssh = Get-NexusSshParameter -HostInfo $hostInfo -Config $keepaliveOff

        $ssh.Keys | Should -Not -Contain 'ServerAliveIntervalSeconds'
        $ssh.Keys | Should -Not -Contain 'ServerAliveCountMax'
    }

    It 'adds the jump host of a host on a private network, with the host key when it has no jump key of its own' {
        $behind = [pscustomobject]@{ Name = 'node-a'; Address = '10.1.0.4'; Port = 22; User = 'azureuser'; KeyFile = '/keys/azure'; JumpHost = 'ops@bastion.example.com:2200'; JumpKeyFile = $null }

        $ssh = Get-NexusSshParameter -HostInfo $behind -Config $config

        $ssh.JumpHostName | Should -Be 'bastion.example.com'
        $ssh.JumpPort | Should -Be 2200
        $ssh.JumpUserName | Should -Be 'ops'
        $ssh.JumpKeyFile | Should -Be '/keys/azure'
    }

    It 'uses the jump key of the host when it has one' {
        $behind = [pscustomobject]@{ Name = 'node-a'; Address = '10.1.0.4'; Port = 22; User = 'azureuser'; KeyFile = '/keys/azure'; JumpHost = 'azureuser@[2001:db8::1]:22'; JumpKeyFile = '/keys/jump' }

        $ssh = Get-NexusSshParameter -HostInfo $behind -Config $config

        $ssh.JumpHostName | Should -Be '2001:db8::1'
        $ssh.JumpKeyFile | Should -Be '/keys/jump'
    }

    It 'adds no jump settings for a host without a jump host, or an object that has no such property' {
        $ssh = Get-NexusSshParameter -HostInfo $hostInfo -Config $config

        $ssh.Keys | Where-Object { $_ -like 'Jump*' } | Should -BeNullOrEmpty
    }
}
