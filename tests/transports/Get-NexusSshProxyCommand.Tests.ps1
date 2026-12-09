[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll are used in It blocks; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/transports/Get-NexusSshProxyCommand.ps1')

    $base = @{ SshPath = '/usr/bin/ssh'; HostName = 'bastion.example.com'; Port = 2222; UserName = 'azureuser'; ConnectTimeoutSeconds = 7 }
}

Describe 'Get-NexusSshProxyCommand' {
    It 'gives the jump the same rules as every NexusFleet call: never asks, a time-out, accept-new' {
        $command = Get-NexusSshProxyCommand @base

        $command | Should -BeLike '/usr/bin/ssh *'
        $command | Should -Match '-o BatchMode=yes'
        $command | Should -Match '-o ConnectTimeout=7'
        $command | Should -Match '-o StrictHostKeyChecking=accept-new'
        $command | Should -Match '-p 2222'
    }

    It 'forwards to the real host and port with -W, and ends with the jump user and host' {
        $command = Get-NexusSshProxyCommand @base

        $command | Should -BeLike '* -W "`[%h`]:%p" azureuser@bastion.example.com'
    }

    It 'quotes paths with spaces, so a Windows profile such as "Tom Dekoning" works' {
        $command = Get-NexusSshProxyCommand @base -SshPath 'C:\Windows\System32\OpenSSH\ssh.exe' -KeyFile 'C:\Users\Tom Dekoning\.ssh\azure.pem' -KnownHostsFile 'C:\Users\Tom Dekoning\.ssh\known_hosts'

        $command | Should -BeLike '"C:\Windows\System32\OpenSSH\ssh.exe" *'
        $command | Should -BeLike '* -i "C:\Users\Tom Dekoning\.ssh\azure.pem" *'
        $command | Should -BeLike '* -o "UserKnownHostsFile=C:\Users\Tom Dekoning\.ssh\known_hosts" *'
    }

    It 'leaves out the key and known_hosts file when they are not given' {
        $command = Get-NexusSshProxyCommand @base

        $command | Should -Not -Match ' -i '
        $command | Should -Not -Match 'UserKnownHostsFile'
    }

    It 'doubles a % in a path, because ssh reads %h and %p in a ProxyCommand' {
        $command = Get-NexusSshProxyCommand @base -KeyFile '/keys/100%/id'

        $command | Should -BeLike '*-i "/keys/100%%/id"*'
    }

    It 'refuses a path with <Why>: the shell on Linux would read it' -ForEach @(
        @{ Why = 'a double quote'; Path = '/keys/a"b' }
        @{ Why = 'a dollar sign'; Path = '/keys/$HOME/id' }
        @{ Why = 'a backtick'; Path = '/keys/a`b' }
    ) {
        { Get-NexusSshProxyCommand @base -KeyFile $Path } | Should -Throw '*cannot be used with a jump host*'
    }

    It 'refuses a jump host that would start with a dash (an ssh option)' {
        { Get-NexusSshProxyCommand @base -HostName '-oProxyCommand=x' } | Should -Throw
    }
}
