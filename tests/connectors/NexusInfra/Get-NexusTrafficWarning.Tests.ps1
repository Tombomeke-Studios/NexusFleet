[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    foreach ($file in 'connectors/NexusInfra/Get-NexusTrafficWarning', 'utils/Get-NexusAgentLinkUrl', 'utils/Get-NexusPublicUrl') {
        . (Join-Path -Path $PSScriptRoot -ChildPath "../../../src/$file.ps1")
    }
    $direct = [pscustomobject]@{ Name = 'node-a'; Reach = 'direct' }
    $outbound = [pscustomobject]@{ Name = 'node-b'; Reach = 'outbound' }
    $https = [pscustomobject]@{ BaseUrl = 'https://panel.test' }
}

Describe 'Get-NexusTrafficWarning' {
    BeforeEach {
        $config = @{ Broker = @{ Tls = $true }; Agent = @{ Port = 9100; Link = @{ Url = ''; Path = '/agent-link' }; Proxy = @{ Enabled = $false; Tls = @{ Enabled = $false } } } }
    }

    It 'says that the port of a direct node is open, names only that node, and says how to fix it' {
        $warnings = @(Get-NexusTrafficWarning -HostInfo $direct, $outbound -Config $config -Session $https)

        $warnings | Should -HaveCount 1
        $warnings[0].Id | Should -Be 'AgentPortOpen'
        $warnings[0].Message | Should -Match 'agent of node-a listens on port 9100.*Fix: '
        $warnings[0].Message | Should -Not -Match 'node-b'
    }

    It 'says that the token is readable when only the proxy is on' {
        $config.Agent.Proxy.Enabled = $true

        (Get-NexusTrafficWarning -HostInfo $direct -Config $config -Session $https).Id | Should -Be 'AgentNotEncrypted'
    }

    It 'says nothing about a direct node with the proxy and TLS' {
        $config.Agent.Proxy.Enabled = $true
        $config.Agent.Proxy.Tls.Enabled = $true

        Get-NexusTrafficWarning -HostInfo $direct -Config $config -Session $https | Should -BeNullOrEmpty
    }

    It 'says for every node that the broker password is readable while Broker.Tls is off' {
        $config.Broker.Tls = $false

        $warning = @(Get-NexusTrafficWarning -HostInfo $direct, $outbound -Config $config -Session $https) | Where-Object Id -EQ 'BrokerNotEncrypted'

        $warning.Message | Should -Match 'node-a, node-b.*Fix: '
    }

    It 'says that an outbound node is not encrypted when the panel is on http' {
        $warning = Get-NexusTrafficWarning -HostInfo $outbound -Config $config -Session ([pscustomobject]@{ BaseUrl = 'http://10.0.0.2:9400' })

        $warning.Id | Should -Be 'AgentLinkNotEncrypted'
        $warning.Message | Should -Match 'ws://10.0.0.2:9400/agent-link'
    }
}
