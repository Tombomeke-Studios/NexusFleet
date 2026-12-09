BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/Test-NexusLoopbackHost.ps1')
}

Describe 'Test-NexusLoopbackHost' {
    It 'is true for <Name>, an address every computer has for itself' -ForEach @(
        @{ Name = 'localhost' }, @{ Name = 'LOCALHOST' }, @{ Name = 'panel.localhost' }, @{ Name = '127.0.0.1' },
        @{ Name = '127.1.2.3' }, @{ Name = '::1' }, @{ Name = '[::1]' }
    ) {
        Test-NexusLoopbackHost -Name $Name | Should -BeTrue
    }

    It 'is false for <Name>' -ForEach @(
        @{ Name = 'nexus.example.com' }, @{ Name = '10.0.0.2' }, @{ Name = '172.29.50.10' }, @{ Name = '2001:db8::1' },
        @{ Name = 'orchestrator' }, @{ Name = '' }
    ) {
        Test-NexusLoopbackHost -Name $Name | Should -BeFalse
    }
}
