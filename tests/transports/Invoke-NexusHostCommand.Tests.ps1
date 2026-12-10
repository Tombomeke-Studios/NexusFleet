[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks and mocks; the analyzer does not look across script blocks.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Test data: a fake secret, never a real one.')]
param()

BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/core/ConvertTo-NexusCommandResult.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/transports/Invoke-NexusSshClient.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/transports/Invoke-NexusHostCommand.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/transports/Get-NexusSshPath.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/transports/Get-NexusSshProxyCommand.ps1')

    # A fake stderr line, as ssh's 2>&1 output contains them.
    function Get-StdErrLine { param([string]$Text) [System.Management.Automation.ErrorRecord]::new([System.Exception]::new($Text), 'NativeCommandError', 'NotSpecified', $null) }

    $target = @{ HostName = '10.0.0.5'; Port = 2222; UserName = 'fleet' }
}

Describe 'Invoke-NexusHostCommand' {
    BeforeEach {
        # What the fake ssh client received: its arguments and the stdin bytes.
        # Invoke-NexusSshClient is mocked, not ssh itself: Pester cannot see what is piped into a mocked program.
        $seen = @{ Args = @(); Input = $null }
    }

    Context 'through a jump host' {
        BeforeEach {
            Mock -CommandName Get-NexusSshPath -MockWith { '/usr/bin/ssh' }
            Mock -CommandName Invoke-NexusSshClient -MockWith { $seen.Args = $ArgumentList; [pscustomobject]@{ Output = @(); ExitCode = 0 } }
        }

        It 'reaches the host through the jump host with a ProxyCommand that never asks' {
            $null = Invoke-NexusHostCommand @target -Command 'true' -JumpHostName 'bastion.example.com' -JumpPort 2200 -JumpUserName 'azureuser' -JumpKeyFile '/keys/jump' -KnownHostsFile '/keys/known_hosts'

            $proxy = $seen.Args | Where-Object { $_ -like 'ProxyCommand=*' }
            $proxy | Should -BeLike 'ProxyCommand=/usr/bin/ssh -o BatchMode=yes *'
            $proxy | Should -BeLike '* -p 2200 -i /keys/jump -o UserKnownHostsFile=/keys/known_hosts * azureuser@bastion.example.com'
            $seen.Args[-2] | Should -Be 'fleet@10.0.0.5'
        }

        It 'remembers the host key per jump host, so the same private address in two networks is two entries' {
            $null = Invoke-NexusHostCommand @target -Command 'true' -JumpHostName 'bastion.example.com' -JumpUserName 'azureuser'

            $seen.Args | Should -Contain 'HostKeyAlias=10.0.0.5:2222@bastion.example.com:22'
        }

        It 'logs in on the jump host as the host user when no jump user is given' {
            $null = Invoke-NexusHostCommand @target -Command 'true' -JumpHostName 'bastion.example.com'

            ($seen.Args | Where-Object { $_ -like 'ProxyCommand=*' }) | Should -BeLike '* fleet@bastion.example.com'
        }

        It 'adds no ProxyCommand and no alias without a jump host' {
            $null = Invoke-NexusHostCommand @target -Command 'true'

            $seen.Args | Where-Object { $_ -like 'ProxyCommand=*' -or $_ -like 'HostKeyAlias=*' } | Should -BeNullOrEmpty
        }
    }

    Context 'the ssh call' {
        It 'never waits for input: BatchMode, a connect time-out, accept-new host keys, log level INFO' {
            Mock -CommandName Invoke-NexusSshClient -MockWith { $seen.Args = $ArgumentList; [pscustomobject]@{ Output = @(); ExitCode = 0 } }

            $null = Invoke-NexusHostCommand @target -Command 'uname -a' -ConnectTimeoutSeconds 7

            $joined = $seen.Args -join ' '
            $joined | Should -Match '-o BatchMode=yes'
            $joined | Should -Match '-o ConnectTimeout=7'
            $joined | Should -Match '-o StrictHostKeyChecking=accept-new'
            $joined | Should -Match '-o LogLevel=INFO'
            $joined | Should -Match '-p 2222'
        }

        It 'puts user@host and then the command last' {
            Mock -CommandName Invoke-NexusSshClient -MockWith { $seen.Args = $ArgumentList; [pscustomobject]@{ Output = @(); ExitCode = 0 } }

            $null = Invoke-NexusHostCommand @target -Command 'uname -a'

            $seen.Args[-2] | Should -Be 'fleet@10.0.0.5'
            $seen.Args[-1] | Should -Be 'uname -a'
        }

        It 'closes stdin (-n) when there is nothing to send, so a remote command cannot wait for input' {
            Mock -CommandName Invoke-NexusSshClient -MockWith { $seen.Args = $ArgumentList; [pscustomobject]@{ Output = @(); ExitCode = 0 } }

            $null = Invoke-NexusHostCommand @target -Command 'cat'

            $seen.Args | Should -Contain '-n'
        }

        It 'adds a keepalive when an interval is given, so a host that freezes fails instead of hanging' {
            Mock -CommandName Invoke-NexusSshClient -MockWith { $seen.Args = $ArgumentList; [pscustomobject]@{ Output = @(); ExitCode = 0 } }

            $null = Invoke-NexusHostCommand @target -Command 'true' -ServerAliveIntervalSeconds 15 -ServerAliveCountMax 4

            $joined = $seen.Args -join ' '
            $joined | Should -Match '-o ServerAliveInterval=15'
            $joined | Should -Match '-o ServerAliveCountMax=4'
            $seen.Args[-1] | Should -Be 'true'
        }

        It 'leaves the keepalive to ssh without an interval' {
            Mock -CommandName Invoke-NexusSshClient -MockWith { $seen.Args = $ArgumentList; [pscustomobject]@{ Output = @(); ExitCode = 0 } }

            $null = Invoke-NexusHostCommand @target -Command 'true'

            ($seen.Args -join ' ') | Should -Not -Match 'ServerAlive'
        }

        It 'uses the key file and the known_hosts file when given' {
            Mock -CommandName Invoke-NexusSshClient -MockWith { $seen.Args = $ArgumentList; [pscustomobject]@{ Output = @(); ExitCode = 0 } }

            $null = Invoke-NexusHostCommand @target -Command 'true' -KeyFile 'C:\keys\fleet' -KnownHostsFile 'C:\keys\known_hosts'

            ($seen.Args -join ' ') | Should -Match '-i C:\\keys\\fleet'
            ($seen.Args -join ' ') | Should -Match '-o UserKnownHostsFile=C:\\keys\\known_hosts'
        }
    }

    Context 'the result' {
        It 'drops the known-hosts notice of a new host from stderr (it is not an error)' {
            Mock -CommandName Invoke-NexusSshClient -MockWith {
                [pscustomobject]@{ Output = @('ok', (Get-StdErrLine -Text "Warning: Permanently added '[10.0.0.5]:2222' (ED25519) to the list of known hosts."), (Get-StdErrLine -Text 'real problem')); ExitCode = 1 }
            }

            (Invoke-NexusHostCommand @target -Command 'x').StdErr | Should -Be 'real problem'
        }

        It 'keeps the reason of a refused connection as Windows OpenSSH 9.5 reports it (only at log level INFO)' {
            Mock -CommandName Invoke-NexusSshClient -MockWith {
                [pscustomobject]@{ Output = @((Get-StdErrLine -Text 'banner exchange: Connection to UNKNOWN port -1: Connection refused')); ExitCode = 255 }
            }

            (Invoke-NexusHostCommand @target -Command 'true').StdErr | Should -Be 'banner exchange: Connection to UNKNOWN port -1: Connection refused'
        }

        It 'says so when ssh fails without giving any reason' {
            Mock -CommandName Invoke-NexusSshClient -MockWith { [pscustomobject]@{ Output = @(); ExitCode = 255 } }

            (Invoke-NexusHostCommand @target -Command 'true').StdErr | Should -Be 'ssh exited with 255 without giving a reason'
        }

        It 'separates stdout and stderr and returns the exit code' {
            Mock -CommandName Invoke-NexusSshClient -MockWith {
                [pscustomobject]@{ Output = @('out 1', 'out 2', (Get-StdErrLine -Text 'err 1')); ExitCode = 3 }
            }

            $result = Invoke-NexusHostCommand @target -Command 'something'

            $result.PSObject.TypeNames | Should -Contain 'NexusFleet.CommandResult'
            $result.HostName | Should -Be '10.0.0.5'
            $result.ExitCode | Should -Be 3
            $result.StdOut | Should -Be "out 1`nout 2"
            $result.StdErr | Should -Be 'err 1'
            $result.Succeeded | Should -BeFalse
        }

        It 'reports exit code 255 as a transport failure' {
            Mock -CommandName Invoke-NexusSshClient -MockWith { [pscustomobject]@{ Output = @(Get-StdErrLine -Text 'Permission denied (publickey).'); ExitCode = 255 } }

            $result = Invoke-NexusHostCommand @target -Command 'true'

            $result.TransportFailed | Should -BeTrue
        }
    }

    Context 'secrets' {
        It 'sends a secret on stdin as bytes, as one line ending in LF only, and never as an argument' {
            # Copy the bytes: the function clears its own array after the call.
            Mock -CommandName Invoke-NexusSshClient -MockWith { $seen.Args = $ArgumentList; $seen.Input = [byte[]]$InputBytes.Clone(); [pscustomobject]@{ Output = @(); ExitCode = 0 } }
            $secret = ConvertTo-SecureString -String 'S3cr3t-value' -AsPlainText -Force

            $null = Invoke-NexusHostCommand @target -Command 'IFS= read -r s' -Secret $secret

            [System.Text.Encoding]::UTF8.GetString($seen.Input) | Should -BeExactly "S3cr3t-value`n"
            ($seen.Args -join ' ') | Should -Not -Match 'S3cr3t-value'
            $seen.Args | Should -Not -Contain '-n'
        }

        It 'sends several secrets as one line each, in order' {
            Mock -CommandName Invoke-NexusSshClient -MockWith { $seen.Input = [byte[]]$InputBytes.Clone(); [pscustomobject]@{ Output = @(); ExitCode = 0 } }
            $first = ConvertTo-SecureString -String 'amqp://u:p@broker:5672' -AsPlainText -Force
            $second = ConvertTo-SecureString -String 'token-2' -AsPlainText -Force

            $null = Invoke-NexusHostCommand @target -Command 'IFS= read -r a; IFS= read -r b' -Secret $first, $second

            [System.Text.Encoding]::UTF8.GetString($seen.Input) | Should -BeExactly "amqp://u:p@broker:5672`ntoken-2`n"
        }

        It 'refuses a secret that contains a line break (it would split into two lines)' {
            Mock -CommandName Invoke-NexusSshClient -MockWith { [pscustomobject]@{ Output = @(); ExitCode = 0 } }
            $secret = ConvertTo-SecureString -String "two`nlines" -AsPlainText -Force

            { Invoke-NexusHostCommand @target -Command 'true' -Secret $secret } | Should -Throw '*line break*'
            Should -Invoke -CommandName Invoke-NexusSshClient -Times 0 -Exactly
        }
    }

    Context 'a password login (preparing a host)' {
        It 'lets ssh ask once, and hands the password to the ssh wrapper, never in the arguments' {
            Mock -CommandName Invoke-NexusSshClient -MockWith { $seen.Args = $ArgumentList; $seen.AskPass = $AskPass; [pscustomobject]@{ Output = @(); ExitCode = 0 } }
            $password = ConvertTo-SecureString -String 'hunter2-fake' -AsPlainText -Force

            $null = Invoke-NexusHostCommand @target -Command 'true' -Password $password

            $joined = $seen.Args -join ' '
            $joined | Should -Match '-o BatchMode=no'
            $joined | Should -Match '-o NumberOfPasswordPrompts=1'
            $joined | Should -Not -Match 'BatchMode=yes'
            $joined | Should -Not -Match 'hunter2-fake'
            [System.Net.NetworkCredential]::new('', $seen.AskPass).Password | Should -Be 'hunter2-fake'
        }

        It 'tries only the given key before the password, so keys in an ssh agent cannot use up the attempts' {
            Mock -CommandName Invoke-NexusSshClient -MockWith { $seen.Args = $ArgumentList; [pscustomobject]@{ Output = @(); ExitCode = 0 } }
            $password = ConvertTo-SecureString -String 'hunter2-fake' -AsPlainText -Force

            $null = Invoke-NexusHostCommand @target -Command 'true' -Password $password -KeyFile '/keys/nexusfleet'

            ($seen.Args -join ' ') | Should -Match '-o IdentitiesOnly=yes'
        }

        It 'passes no password to the wrapper without -Password' {
            Mock -CommandName Invoke-NexusSshClient -MockWith { $seen.AskPass = $AskPass; [pscustomobject]@{ Output = @(); ExitCode = 0 } }

            $null = Invoke-NexusHostCommand @target -Command 'true' -KeyFile '/keys/nexusfleet'

            $seen.AskPass | Should -BeNullOrEmpty
        }
    }

    Context 'parameter validation' {
        It 'refuses a host name with characters a host name cannot have: <HostName>' -ForEach @(
            @{ HostName = 'web01; rm -rf /' }
            @{ HostName = '-oProxyCommand=evil' }
            @{ HostName = 'web 01' }
        ) {
            { Invoke-NexusHostCommand -HostName $HostName -UserName 'fleet' -Command 'true' } | Should -Throw
        }

        It 'accepts names, IPv4 and IPv6 addresses: <HostName>' -ForEach @(
            @{ HostName = 'web01.example.com' }
            @{ HostName = '192.168.1.20' }
            @{ HostName = 'fe80::1' }
        ) {
            Mock -CommandName Invoke-NexusSshClient -MockWith { [pscustomobject]@{ Output = @(); ExitCode = 0 } }

            { Invoke-NexusHostCommand -HostName $HostName -UserName 'fleet' -Command 'true' } | Should -Not -Throw
        }

        It 'refuses a port outside 1-65535' {
            { Invoke-NexusHostCommand -HostName 'web01' -Port 70000 -UserName 'fleet' -Command 'true' } | Should -Throw
        }

        It 'refuses a user name that is not a Linux user name' {
            { Invoke-NexusHostCommand -HostName 'web01' -UserName 'fleet;id' -Command 'true' } | Should -Throw
        }
    }
}
