# Update-NexusNode: the rolling part. The work per node (Invoke-NexusHostMaintenance) is mocked and has its own
# tests; here: one node after the other, the stop at the first failure, -WhatIf, -Confirm and the defaults.
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks and mocks; the analyzer does not look across script blocks.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Test data: fake secrets, never real ones.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force -PassThru
    . (Join-Path -Path $PSScriptRoot -ChildPath '../core/FakeFleet.ps1')
    $config = & $module { Get-NexusConfig }
    # The direct route without the proxy; the default (K54) is tested in tests/public/ProtectedByDefault.Tests.ps1.
    $config.Agent.Proxy.Enabled = $false

    $connect = { & $module { param($Session) $script:NexusSession = $Session } (Get-FakeSession) }
    $disconnect = { & $module { $script:NexusSession = $null } }
}

AfterAll {
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'Update-NexusNode' {
    BeforeEach {
        & $connect
        $hosts = foreach ($i in 1..3) { Get-FakeHostInfo -Name "node-web0$i" -Address "10.0.0.$i" }
        # Every node succeeds, unless its name is in $failing. Order lists the nodes in the order they were done.
        $failing = [System.Collections.Generic.List[string]]::new()
        $order = [System.Collections.Generic.List[string]]::new()
        $runContext = & $module { param($Root) Initialize-NexusRunContext -LogRoot $Root } $TestDrive
        Mock -ModuleName NexusFleet -CommandName Initialize-NexusRunContext -MockWith { $runContext }
        Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith { $config }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostMaintenance -MockWith {
            $order.Add($HostInfo.Name)
            $ok = $failing -notcontains $HostInfo.Name
            [pscustomobject]@{
                PSTypeName = 'NexusFleet.MaintenanceResult'; Host = $HostInfo.Name; Success = $ok
                Outcome = $(if ($PlanOnly) { 'Planned' } elseif ($ok) { 'Upgraded' } else { 'Failed' })
                Step = $null; Detail = $null; Error = $(if (-not $ok) { 'the agent upgrade failed' }); Servers = @(); Install = $null
            }
        }
    }

    AfterEach {
        $config.Platform = 'NexusInfra'
    }

    It 'needs Connect-NexusInfra first' {
        & $disconnect

        { $hosts | Update-NexusNode -WhatIf } | Should -Throw -ErrorId 'NexusFleet.NotConnected*'
    }

    It 'hands the given secrets on to the installation, Portainer''s too (#329)' {
        $secret = ConvertTo-SecureString -String 'agent-fake' -AsPlainText -Force
        $null = $hosts[0] | Update-NexusNode -AgentSecret $secret -Confirm:$false

        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostMaintenance -Times 1 -Exactly -ParameterFilter {
            $InstallParameter.AgentSecret -eq $secret -and $InstallParameter.Count -eq 1
        }
    }

    It 'refuses a platform whose connector cannot list its nodes' {
        & $module { if (-not $script:NexusConnectorRegistry.ContainsKey('NoNodes')) { Register-NexusConnector -Name 'NoNodes' } }
        $config.Platform = 'NoNodes'

        { $hosts | Update-NexusNode -Confirm:$false } | Should -Throw -ErrorId 'NexusFleet.MaintenanceUnsupported*' -ExpectedMessage "*GetNodes*'NoNodes'*"
        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostMaintenance -Times 0 -Exactly
    }

    It 'refuses to move servers on a platform that cannot (Portainer, #188)' {
        $config.Platform = 'Portainer'

        { $hosts | Update-NexusNode -Servers Move -Confirm:$false } | Should -Throw -ErrorId 'NexusFleet.MaintenanceUnsupported*' -ExpectedMessage "*'Portainer' cannot move servers*"
        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostMaintenance -Times 0 -Exactly
    }

    It 'upgrades Portainer agents one after the other too (K39)' {
        $config.Platform = 'Portainer'

        $results = @($hosts | Update-NexusNode -WhatIf)

        $results | Should -HaveCount $hosts.Count
        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostMaintenance -Times $hosts.Count -Exactly
    }

    It 'does the nodes one after the other, in the order given' {
        $results = @($hosts | Update-NexusNode -Confirm:$false)

        $results | Should -HaveCount 3
        $results.Host | Should -Be @('node-web01', 'node-web02', 'node-web03')
        $results.Outcome | Should -Be @('Upgraded', 'Upgraded', 'Upgraded')
        $order | Should -Be @('node-web01', 'node-web02', 'node-web03')
    }

    It 'stops at the first failing node and does not touch the nodes after it' {
        $failing.Add('node-web02')

        $results = @($hosts | Update-NexusNode -Confirm:$false)

        $results.Outcome | Should -Be @('Upgraded', 'Failed', 'NotRun')
        $order | Should -Be @('node-web01', 'node-web02')
        $results[2].PSObject.TypeNames | Should -Contain 'NexusFleet.MaintenanceResult'
        $results[2].Success | Should -BeFalse
        $results[2].Error | Should -Match 'node-web02 failed first'
    }

    It 'only plans with -WhatIf, for every node' {
        $results = @($hosts | Update-NexusNode -WhatIf)

        $results.Outcome | Should -Be @('Planned', 'Planned', 'Planned')
        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostMaintenance -Times 3 -Exactly -ParameterFilter { $PlanOnly }
    }

    It 'takes the server mode from the config, and -Servers overrides it' {
        $null = $hosts[0] | Update-NexusNode -Confirm:$false
        $null = $hosts[0] | Update-NexusNode -Servers Stop -Confirm:$false

        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostMaintenance -Times 1 -Exactly -ParameterFilter { $Servers -eq 'Keep' }
        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostMaintenance -Times 1 -Exactly -ParameterFilter { $Servers -eq 'Stop' }
    }

    It 'passes the agent secrets on to the installation, and nothing when none are given' {
        $secrets = Get-FakeSecretSet

        $null = $hosts[0] | Update-NexusNode -RabbitMqUrl $secrets.RabbitMqUrl -InternalApiToken $secrets.InternalApiToken -Confirm:$false
        $null = $hosts[1] | Update-NexusNode -Confirm:$false

        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostMaintenance -Times 1 -Exactly -ParameterFilter {
            $InstallParameter.RabbitMqUrl -and $InstallParameter.InternalApiToken
        }
        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostMaintenance -Times 1 -Exactly -ParameterFilter {
            $InstallParameter.Count -eq 0
        }
    }
}
