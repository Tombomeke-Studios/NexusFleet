BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/Test-NexusAddressRange.ps1')
}

Describe 'Test-NexusAddressRange' {
    It 'accepts <Value>, an address or a range Caddy understands' -ForEach @(
        @{ Value = '10.0.0.2' }, @{ Value = '192.168.1.0/24' }, @{ Value = '0.0.0.0/0' }, @{ Value = '172.29.50.11/32' },
        @{ Value = '2001:db8::1' }, @{ Value = '2001:db8::/32' }, @{ Value = '::1/128' }
    ) {
        Test-NexusAddressRange -Value $Value | Should -BeTrue
    }

    It 'refuses <Value>' -ForEach @(
        @{ Value = '' }, @{ Value = 'orchestrator' }, @{ Value = '5' }, @{ Value = '10.0.0' }, @{ Value = '10.0.0.256' },
        @{ Value = '10.0.0.0/33' }, @{ Value = '10.0.0.0/' }, @{ Value = '2001:db8::/129' }, @{ Value = '10.0.0.2 10.0.0.3' },
        @{ Value = '10.0.0.2;rm' }, @{ Value = '{10.0.0.2}' }
    ) {
        Test-NexusAddressRange -Value $Value | Should -BeFalse
    }
}
