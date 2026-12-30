# The checks themselves are tested through Import-NexusInventory (tests/public/Import-NexusInventory.Tests.ps1), which
# uses this function; these tests prove what Add-NexusNode relies on: hashtables in, hosts and problems out.
BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/Get-NexusNodeName.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/ConvertTo-NexusHostList.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/ConvertFrom-NexusJumpHost.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/Copy-NexusHashtable.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/Get-NexusDefaultAgentUrl.ps1')
}

Describe 'ConvertTo-NexusHostList' {
    It 'turns valid entries into NexusFleet.Host objects with the defaults applied, and no problems' {
        $list = ConvertTo-NexusHostList -AgentPort 9100 -Defaults @{ user = 'fleet'; location = 'home' } -Entry @(
            @{ name = 'node-a'; address = '10.0.0.5' }
            @{ name = 'node-b'; address = '10.0.0.6'; port = 2222; reach = 'outbound' }
        )

        $list.Problems | Should -BeNullOrEmpty
        $list.Hosts | Should -HaveCount 2
        $list.Hosts[0].PSObject.TypeNames | Should -Contain 'NexusFleet.Host'
        $list.Hosts[0].AgentUrl | Should -Be 'http://10.0.0.5:9100'
        $list.Hosts[0].Port | Should -Be 22
        $list.Hosts[1].Port | Should -Be 2222
        $list.Hosts[1].AgentUrl | Should -BeNullOrEmpty
    }

    It 'gives an https agentUrl with -AgentScheme https (the agent proxy with TLS, K34), and keeps an explicit one' {
        $list = ConvertTo-NexusHostList -AgentPort 9101 -AgentScheme 'https' -Defaults @{ user = 'fleet'; location = 'home' } -Entry @(
            @{ name = 'node-a'; address = '10.0.0.5' }
            @{ name = 'node-b'; address = '10.0.0.6'; agentUrl = 'https://node-b.example.com:9101' }
        )

        $list.Hosts[0].AgentUrl | Should -Be 'https://10.0.0.5:9101'
        $list.Hosts[1].AgentUrl | Should -Be 'https://node-b.example.com:9101'
    }

    It 'reads a field in any case: a JSON file keeps "keyfile" and "keyFile" apart (#321)' {
        $entry = '{ "Name": "node-a", "ADDRESS": "10.0.0.5", "keyfile": "/keys/a", "agenturl": "http://example.com:19100" }' | ConvertFrom-Json -AsHashtable
        $defaults = '{ "User": "fleet" }' | ConvertFrom-Json -AsHashtable
        $list = ConvertTo-NexusHostList -AgentPort 9100 -Entry @($entry) -Defaults $defaults

        $list.Problems | Should -BeNullOrEmpty
        $list.Hosts[0].Name | Should -Be 'node-a'
        $list.Hosts[0].User | Should -Be 'fleet'
        $list.Hosts[0].KeyFile | Should -Be '/keys/a'
        $list.Hosts[0].AgentUrl | Should -Be 'http://example.com:19100'
    }

    It 'puts an IPv6 address in brackets in the default agentUrl (#331)' {
        $list = ConvertTo-NexusHostList -AgentPort 9100 -Entry @(@{ name = 'node-a'; address = '2001:db8::5'; user = 'fleet' })

        $list.Hosts[0].AgentUrl | Should -Be 'http://[2001:db8::5]:9100'
        ([uri]$list.Hosts[0].AgentUrl).Port | Should -Be 9100
    }

    It 'refuses upper case in a name: node ids are case-sensitive (#326)' {
        $list = ConvertTo-NexusHostList -AgentPort 9100 -Entry @(@{ name = 'Web1'; address = '10.0.0.5'; user = 'fleet' })

        $list.Problems | Should -BeLike "*name 'Web1' must be lowercase letters*"
    }

    It 'collects every problem with the host it belongs to, duplicates included' {
        $list = ConvertTo-NexusHostList -AgentPort 9100 -Entry @(
            @{ name = 'Node_A'; address = '10.0.0.5'; user = 'fleet'; location = 'home' }
            @{ name = 'node-b'; address = '10.0.0.5'; user = 'fleet'; location = 'home' }
            @{ name = 'node-b'; address = '-oProxyCommand'; location = 'home' }
        )

        $list.Problems | Should -Contain "host 1 (Node_A): name 'Node_A' must be lowercase letters, digits and dashes, starting with a letter (max 63)"
        $list.Problems | Should -Contain 'host 3 (node-b): user is missing'
        $list.Problems | Should -Contain "host 3 (node-b): address '-oProxyCommand' is not a host name, IPv4 or IPv6 address"
        $list.Problems | Should -Contain "name 'node-b' is used more than once"
        $list.Problems | Should -Contain '10.0.0.5:22 is listed more than once'
    }

    It 'reports a port that is not a whole number (<Port>) as a problem instead of failing' -ForEach @(
        @{ Port = 'ssh' }
        @{ Port = 99999999999 }
    ) {
        $list = ConvertTo-NexusHostList -AgentPort 9100 -Entry @(@{ name = 'node-a'; address = '10.0.0.5'; user = 'fleet'; location = 'home'; port = $Port })

        $list.Problems | Should -Be @("host 1 (node-a): port '$Port' must be a whole number 1-65535")
        $list.Hosts[0].Port | Should -Be 0
    }

    It 'returns no hosts and no problems for no entries' {
        $list = ConvertTo-NexusHostList -AgentPort 9100 -Entry @()

        $list.Hosts | Should -HaveCount 0
        $list.Problems | Should -HaveCount 0
    }

    Context 'a jump host (a private network)' {
        It 'writes the jump host as user@host:port, the user defaulting to the host user' {
            $list = ConvertTo-NexusHostList -AgentPort 9100 -Entry @(
                @{ address = '10.1.0.4'; user = 'azureuser'; jumpHost = 'bastion.example.com' }
                @{ address = '10.1.0.5'; user = 'azureuser'; jumpHost = 'ops@[2001:db8::1]:2200'; jumpKeyFile = '/keys/jump' }
            )

            $list.Problems | Should -BeNullOrEmpty
            $list.Hosts[0].JumpHost | Should -Be 'azureuser@bastion.example.com:22'
            $list.Hosts[0].JumpKeyFile | Should -BeNullOrEmpty
            $list.Hosts[1].JumpHost | Should -Be 'ops@[2001:db8::1]:2200'
            $list.Hosts[1].JumpKeyFile | Should -Be '/keys/jump'
        }

        It 'takes the jump host from the defaults, and an empty jumpHost on a host turns it off for that host' {
            $list = ConvertTo-NexusHostList -AgentPort 9100 -Defaults @{ user = 'azureuser'; jumpHost = 'bastion.example.com'; jumpKeyFile = '/keys/jump' } -Entry @(
                @{ address = '10.1.0.4' }
                @{ address = '20.31.4.5'; jumpHost = '' }
            )

            $list.Problems | Should -BeNullOrEmpty
            $list.Hosts[0].JumpHost | Should -Be 'azureuser@bastion.example.com:22'
            $list.Hosts[0].JumpKeyFile | Should -Be '/keys/jump'
            $list.Hosts[1].JumpHost | Should -BeNullOrEmpty
            $list.Hosts[1].JumpKeyFile | Should -BeNullOrEmpty
        }

        It 'reports a jump host that is not [user@]host[:port], and a jumpKeyFile without a jump host' {
            $list = ConvertTo-NexusHostList -AgentPort 9100 -Entry @(
                @{ name = 'node-a'; address = '10.1.0.4'; user = 'azureuser'; jumpHost = '-oProxyCommand=x' }
                @{ name = 'node-b'; address = '10.1.0.5'; user = 'azureuser'; jumpKeyFile = '/keys/jump' }
            )

            $list.Problems | Should -Contain "host 1 (node-a): jumpHost '-oProxyCommand=x' must be [user@]host[:port], e.g. azureuser@bastion.example.com (an IPv6 address in brackets)"
            $list.Problems | Should -Contain 'host 2 (node-b): jumpKeyFile is only used with a jumpHost; add the jumpHost or remove it'
            $list.Hosts[0].JumpHost | Should -BeNullOrEmpty
        }

        It 'counts the same private address behind two jump hosts as two machines, behind one as a duplicate' {
            $two = ConvertTo-NexusHostList -AgentPort 9100 -Entry @(
                @{ name = 'node-ams'; address = '10.0.0.4'; user = 'ops'; jumpHost = 'jump.ams.example.com' }
                @{ name = 'node-fra'; address = '10.0.0.4'; user = 'ops'; jumpHost = 'jump.fra.example.com' }
            )
            $same = ConvertTo-NexusHostList -AgentPort 9100 -Entry @(
                @{ name = 'node-a'; address = '10.0.0.4'; user = 'ops'; jumpHost = 'jump.ams.example.com' }
                @{ name = 'node-b'; address = '10.0.0.4'; user = 'ops'; jumpHost = 'jump.ams.example.com' }
            )

            $two.Problems | Should -BeNullOrEmpty
            $same.Problems | Should -Contain '10.0.0.4:22 via ops@jump.ams.example.com:22 is listed more than once'
        }
    }
}
