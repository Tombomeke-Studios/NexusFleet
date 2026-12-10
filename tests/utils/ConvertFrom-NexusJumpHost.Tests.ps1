BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/ConvertFrom-NexusJumpHost.ps1')
}

Describe 'ConvertFrom-NexusJumpHost' {
    It 'splits <Text>' -ForEach @(
        @{ Text = 'bastion.example.com'; User = 'fleet'; Address = 'bastion.example.com'; Port = 22 }
        @{ Text = 'azureuser@20.31.4.5'; User = 'azureuser'; Address = '20.31.4.5'; Port = 22 }
        @{ Text = 'azureuser@bastion.example.com:2222'; User = 'azureuser'; Address = 'bastion.example.com'; Port = 2222 }
        @{ Text = 'jump:2200'; User = 'fleet'; Address = 'jump'; Port = 2200 }
        @{ Text = 'ops@[2001:db8::1]:22'; User = 'ops'; Address = '2001:db8::1'; Port = 22 }
    ) {
        $jump = ConvertFrom-NexusJumpHost -Text $Text -DefaultUser 'fleet'

        $jump.User | Should -Be $User
        $jump.Address | Should -Be $Address
        $jump.Port | Should -Be $Port
    }

    It 'returns nothing for <Text>, so the caller can report it' -ForEach @(
        @{ Text = '' }
        @{ Text = '-oProxyCommand=x' }
        @{ Text = 'user@host:99999' }
        @{ Text = 'user@host:0' }
        @{ Text = 'host with space' }
        @{ Text = '2001:db8::1' }
    ) {
        ConvertFrom-NexusJumpHost -Text $Text -DefaultUser 'fleet' | Should -BeNullOrEmpty
    }
}
