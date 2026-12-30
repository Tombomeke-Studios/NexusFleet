# What a user gets without setting anything (K54): the agent behind Caddy, and TLS with a NexusInfra that takes the CA of a
# node through its API. Install-NexusNode with the default config against the fake fleet of tests/core/FakeFleet.ps1.
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks and mocks; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force -PassThru
    . (Join-Path -Path $PSScriptRoot -ChildPath '../core/FakeFleet.ps1')
    $savedUserFolder = $env:NEXUSFLEET_HOME
    $secrets = Get-FakeSecretSet
    $install = {
        param([switch]$WhatIf)
        $nodeHost | Install-NexusNode -ThrottleLimit 1 @secrets -WhatIf:$WhatIf -WarningVariable script:warned -WarningAction SilentlyContinue
    }
}

AfterAll {
    $env:NEXUSFLEET_HOME = $savedUserFolder
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'Every direct node is protected by default (K54)' {
    BeforeEach {
        $env:NEXUSFLEET_HOME = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString('N'))
        $session = Get-FakeSession
        $session | Add-Member -NotePropertyName PublicUrl -NotePropertyValue 'https://192.168.1.10'
        $session.Features = @('agent-link', 'agent-ca')
        & $module { param($Session) $script:NexusSession = $Session } $session

        $fake = Get-FakeFleet
        Add-FakeHost -Fake $fake -Address '10.0.0.5'
        $agentHost = $fake.Hosts['10.0.0.5']
        # As an inventory from before this names it: on the agent's own port, with http.
        $nodeHost = Get-FakeHostInfo -Name 'node-a' -Address '10.0.0.5'
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostPreflight -MockWith { Get-FakePreflight -HostInfo $HostInfo }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith {
            Invoke-FakeHostCommand -Fake $fake -HostName $HostName -Command $Command -Secret $PesterBoundParameters.Secret
        }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith { Invoke-FakeApi -Fake $fake -Method $Method -Path $Path -Body $Body }
        Mock -ModuleName NexusFleet -CommandName Start-Sleep -MockWith { }
    }

    AfterEach {
        & $module { $script:NexusSession = $null }
    }

    It 'closes the agent''s port, lets only the NexusInfra server in, and encrypts, without any setting' {
        $result = & $install

        $result.Success | Should -BeTrue -Because $result.Error
        $agentHost.Publish | Should -Be '127.0.0.1:9100:9100'
        $agentHost.Proxy.Certificate | Should -Not -BeNullOrEmpty
        $fake.Nodes['node-a'].agentUrl | Should -Be 'https://10.0.0.5:9101'
        $fake.Nodes['node-a'].agentCaPem | Should -Match '^-----BEGIN CERTIFICATE-----'
        @($warned -match 'port 9100|token NexusInfra sends') | Should -BeNullOrEmpty
        $expected = & $module { $c = Get-NexusConfig; $c.Agent.Proxy.AllowFrom = @('192.168.1.10'); Get-NexusAgentProxyHash -Config $c }
        $agentHost.Proxy.Hash | Should -Be $expected
    }

    It 'a second run changes nothing' {
        $null = & $install
        $fake.Changes.Clear()

        (& $install).Changed | Should -BeFalse
        $fake.Changes | Should -BeNullOrEmpty
    }

    It 'gives NexusInfra the CA before the agent starts, and never its key' {
        $null = & $install

        $order = @($fake.Changes)
        $order.IndexOf('PUT /nodes/node-a/agent-ca') | Should -BeLessThan $order.IndexOf('10.0.0.5 start agent')
        $fake.Nodes['node-a'].agentCaPem | Should -Not -Match 'PRIVATE KEY'
    }

    It 'moves a node from before: Sync-NexusFleet reports it, and the next installation protects it' {
        $open = & $module { Get-NexusConfig }
        $open.Agent.Proxy.Enabled = $false
        $open.Agent.Proxy.Tls.Enabled = $false
        Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith { $open }
        $null = & $install
        $agentHost.Publish | Should -Be '9100:9100'
        $default = $open.Clone()
        $default.Agent = $open.Agent.Clone()
        $default.Agent.Proxy = $open.Agent.Proxy.Clone()
        $default.Agent.Proxy.Enabled = $true
        Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith { $default }

        $drift = $nodeHost | Sync-NexusFleet -ThrottleLimit 1 -WhatIf -WarningAction SilentlyContinue
        $moved = & $install

        $drift.InSync | Should -BeFalse
        $moved.Success | Should -BeTrue -Because $moved.Error
        $agentHost.Publish | Should -Be '127.0.0.1:9100:9100'
    }

    It 'with NexusInfra 0.4 it closes the port, and says that the traffic is not encrypted yet' {
        $session.Features = @('agent-link')

        $result = & $install

        $result.Success | Should -BeTrue -Because $result.Error
        $fake.Nodes['node-a'].agentUrl | Should -Be 'http://10.0.0.5:9101'
        $fake.Changes | Should -Not -Contain 'PUT /nodes/node-a/agent-ca'
        @($warned -match 'token NexusInfra sends it is not encrypted.*Fix: ') | Should -HaveCount 1
    }

    It 'names the address that was refused when NexusInfra comes from another one, and undoes everything' {
        $fake.Unreachable.Add('node-a')
        $agentHost.Refused = '10.8.0.1'

        $result = & $install

        $result.Success | Should -BeFalse
        $result.Error | Should -Match "refused 10\.8\.0\.1.*AllowFrom = @\('10\.8\.0\.1'\)"
        $agentHost.Agent | Should -BeFalse
        $agentHost.Proxy | Should -BeNullOrEmpty
        $fake.Changes | Should -Contain 'DELETE /nodes/node-a/agent-ca'
    }

    It 'puts back the CA of another computer when the installation fails' {
        $null = & $install
        $fake.Nodes['node-a'].agentCaPem | Should -Not -BeNullOrEmpty
        $env:NEXUSFLEET_HOME = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString('N'))
        $before = $fake.Nodes['node-a'].agentCaPem
        $fake.Unreachable.Add('node-a')

        (& $install).Success | Should -BeFalse

        $fake.Nodes['node-a'].agentCaPem | Should -Be $before
    }

    It 'stops before any host when it cannot work out who may reach the agents' {
        $session.PublicUrl = 'https://does-not-exist.invalid'

        { & $install } | Should -Throw -ErrorId 'NexusFleet.AllowFromUnknown*'
        $fake.Changes | Should -BeNullOrEmpty
    }

    It 'leaves an agentUrl on a port of your own alone (port forwarding)' {
        $nodeHost.AgentUrl = 'https://home.example.com:18443'

        $null = & $install

        $fake.Nodes['node-a'].agentUrl | Should -Be 'https://home.example.com:18443'
    }
}
