# A jump host with the real ssh client on every OS of CI, without any server: the jump host is a free (closed) port on
# this machine, so the second ssh fails at once with "Connection refused". That proves what mocks cannot: that this
# OS's ssh runs the ProxyCommand as NexusFleet writes it (Windows' OpenSSH starts it differently from Linux), with a
# key path that has a space in it, and that the failure is the jump's connection, not a command that could not start.
# The full path through a real jump host is in Invoke-NexusHostCommand.Integration.Tests.ps1.
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll are used in It blocks; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    foreach ($file in 'core/ConvertTo-NexusCommandResult', 'transports/Invoke-NexusSshClient', 'transports/Invoke-NexusHostCommand',
        'transports/Get-NexusSshPath', 'transports/Get-NexusSshProxyCommand') {
        . (Join-Path -Path $PSScriptRoot -ChildPath "../../src/$file.ps1")
    }

    $probe = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
    $probe.Start(); $closedPort = $probe.LocalEndpoint.Port; $probe.Stop()

    # A key file in a folder with a space, as in C:\Users\Tom Dekoning\.ssh. Not a real key: ssh only warns about it.
    $folder = New-Item -Path (Join-Path -Path $TestDrive -ChildPath 'Tom Dekoning') -ItemType Directory
    $keyFile = Join-Path -Path $folder.FullName -ChildPath 'jump key'
    Set-Content -Path $keyFile -Value 'not a real key'
    $knownHosts = Join-Path -Path $folder.FullName -ChildPath 'known_hosts'
}

Describe 'Invoke-NexusHostCommand through a jump host with the real ssh client' -Tag 'LocalSsh' {
    BeforeAll {
        $jump = @{
            HostName              = '10.1.0.4'
            UserName              = 'azureuser'
            Command               = 'true'
            ConnectTimeoutSeconds = 5
            KnownHostsFile        = $knownHosts
            JumpHostName          = '127.0.0.1'
            JumpPort              = $closedPort
            JumpUserName          = 'azureuser'
            JumpKeyFile           = $keyFile
        }
        $result = Invoke-NexusHostCommand @jump
        $reason = $result.StdErr -join ' '
    }

    It 'fails as a transport failure (exit 255), not as a host that answered' {
        $result.ExitCode | Should -Be 255
        $result.TransportFailed | Should -BeTrue
    }

    It 'started the jump''s ssh: the reason is about the connection, not a program that could not start' {
        $reason | Should -Not -Match 'CreateProcess|posix_spawn|No such file|not recognized|cannot find'
        $reason | Should -Match 'refused|closed|reset|kex_exchange_identification|Connection'
    }
}
