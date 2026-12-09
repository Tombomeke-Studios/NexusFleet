# The checks themselves are tested through Import-NexusInventory (tests/public/Import-NexusInventory.Tests.ps1), which
# uses this function; these tests prove what Add-NexusNode relies on: hashtables in, hosts and problems out.
BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/Get-NexusNodeName.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/ConvertTo-NexusHostList.ps1')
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
}
