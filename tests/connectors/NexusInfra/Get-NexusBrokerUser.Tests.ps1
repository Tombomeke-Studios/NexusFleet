# Get-NexusBrokerUser, Get-NexusBrokerUserName and Get-NexusBrokerPermission (K45): the broker's own answer about one
# node's user, and the rights its agent needs. The ssh to the control plane is mocked (Invoke-NexusBrokerCommand).
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll are used in It blocks and mocks; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../../NexusFleet.psd1') -Force -PassThru
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../steps/TestStepContext.ps1')
    $config = & $module { Get-NexusConfig }
}

AfterAll {
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'Get-NexusBrokerUserName' {
    It 'is nexusfleet- and the node name' {
        & $module { Get-NexusBrokerUserName -NodeName 'node-web01' } | Should -Be 'nexusfleet-node-web01'
    }
}

Describe 'Get-NexusBrokerPermission' {
    BeforeAll {
        $rights = & $module { Get-NexusBrokerPermission -NodeName 'node1' }
    }

    It 'lets the agent declare and use its own queue and the shared exchanges' {
        foreach ($name in 'nexusinfra.node-agent.node1', 'finvault.events', 'finvault.events.dlx', 'finvault.events.dlq') {
            $name | Should -Match $rights.Configure
            $name | Should -Match $rights.Write
        }
        foreach ($name in 'nexusinfra.node-agent.node1', 'finvault.events', 'finvault.events.dlx') {
            $name | Should -Match $rights.Read
        }
    }

    It 'gives no right on another node''s queue, not even one whose name starts the same' {
        foreach ($name in 'nexusinfra.node-agent.node2', 'nexusinfra.node-agent.node10', 'nexusinfra.orchestrator', 'nexusinfraXnode-agentXnode1') {
            $name | Should -Not -Match $rights.Configure
            $name | Should -Not -Match $rights.Write
            $name | Should -Not -Match $rights.Read
        }
    }

    It 'does not let the agent read the dead-letter queue' {
        'finvault.events.dlq' | Should -Not -Match $rights.Read
    }
}

Describe 'Get-NexusBrokerPermission -NodeRouting (K51)' {
    BeforeAll {
        $narrow = & $module { Get-NexusBrokerPermission -NodeName 'node1' -NodeRouting }
    }

    It 'lets the agent declare only its own queue, so it cannot delete what the fleet shares' {
        'nexusinfra.node-commands.node1' | Should -Match $narrow.Configure
        foreach ($name in 'finvault.events', 'finvault.events.dlx', 'finvault.events.dlq', 'nexusinfra.node-commands.node10', 'nexusinfra.node-agent.node1') {
            $name | Should -Not -Match $narrow.Configure
        }
    }

    It 'lets it publish only in its own name' {
        foreach ($key in 'monitoring.heartbeat.node.node1', 'monitoring.stats.node.node1', 'infra.server.started.node1', 'infra.node.inventory.node1') {
            $key | Should -Match $narrow.TopicWrite
        }
        foreach ($key in 'monitoring.heartbeat.node.node2', 'infra.server.started', 'infra.server.started.node10', 'infra.server.start.node1', 'payment.request') {
            $key | Should -Not -Match $narrow.TopicWrite
        }
    }

    It 'lets it listen only for its own commands' {
        'infra.server.start.node1' | Should -Match $narrow.TopicRead
        foreach ($key in 'infra.server.start', 'infra.server.start.node2', 'infra.server.start.*', 'infra.server.start.#', '#') {
            $key | Should -Not -Match $narrow.TopicRead
        }
    }
}

Describe 'Get-NexusBrokerUser' {
    It 'finds a user and its rights on /' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusBrokerCommand -MockWith {
            Get-TestCommandResult -StdOut '[', '{"user":"fleet","tags":["administrator"]}', ',{"user":"nexusfleet-node1","tags":[]}', ']', '--nexusfleet--',
            '[', '{"vhost":"/","configure":"^(a\\.b)$","write":"w","read":"r"}', ',{"vhost":"other","configure":"","write":"","read":""}', ']', '--nexusfleet--',
            '[', '{"vhost":"/","exchange":"finvault.events","write":"tw","read":"tr"}', ']'
        }

        $user = & $module { param($Config) Get-NexusBrokerUser -Config $Config -Name 'nexusfleet-node1' } $config

        $user.Exists | Should -BeTrue
        $user.Permission.configure | Should -Be '^(a\.b)$'
        $user.Permission.read | Should -Be 'r'
        $user.Permission.TopicWrite | Should -Be 'tw'
        $user.Permission.TopicRead | Should -Be 'tr'
        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusBrokerCommand -ParameterFilter {
            $Script -match "list_user_permissions --formatter json 'nexusfleet-node1'"
        }
    }

    It 'says a user that is not there does not exist, without rights' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusBrokerCommand -MockWith {
            Get-TestCommandResult -StdOut '[{"user":"fleet","tags":["administrator"]}]', '--nexusfleet--', '[]', '--nexusfleet--', '[]'
        }

        $user = & $module { param($Config) Get-NexusBrokerUser -Config $Config -Name 'nexusfleet-node1' } $config

        $user.Exists | Should -BeFalse
        $user.Permission | Should -BeNullOrEmpty
    }
}
