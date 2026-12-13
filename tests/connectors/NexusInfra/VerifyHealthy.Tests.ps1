[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks and mocks; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../../NexusFleet.psd1') -Force -PassThru
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../steps/TestStepContext.ps1')
    $step = & $module { Get-NexusStep } | Where-Object Name -EQ 'VerifyHealthy'
    function Get-TestNode { param([string]$Health) [pscustomobject]@{ id = 'node-web01'; name = 'node-web01'; health = $Health } }
}

AfterAll {
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'Step VerifyHealthy' {
    BeforeEach {
        $context = Get-TestStepContext -Module $module
        $context.Config.Health.VerifyTimeoutSeconds = 10
        $context.Config.Health.PollIntervalSeconds = 2
        Mock -ModuleName NexusFleet -CommandName Start-Sleep -MockWith { }
    }

    It 'runs after the agent is started and its proxy is in place (Order 40)' {
        $step.Order | Should -Be 40
        (& $module { Get-NexusStep } | Where-Object Order -LT 40 | Select-Object -Last 1).Name | Should -Be 'AgentProxy'
    }

    Context 'Test' {
        It 'is in order when NexusInfra reports the node healthy' {
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith { Get-TestNode -Health 'healthy' }

            & $step.Test $context | Should -BeTrue
        }

        It 'is not in order when the node is <Health>' -ForEach @(@{ Health = 'degraded' }, @{ Health = 'offline' }) {
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith { Get-TestNode -Health $Health }

            & $step.Test $context | Should -BeFalse
        }

        It 'is not in order right after this run (re)started the agent, even when the node still looks healthy' {
            # The old agent's last heartbeat keeps the node healthy for up to DegradedAfterSeconds.
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith { Get-TestNode -Health 'healthy' }
            $context.State.AgentStarted = $true

            & $step.Test $context | Should -BeFalse
        }

        It 'is not in order when the node is not registered' {
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith { @() }

            & $step.Test $context | Should -BeFalse
        }
    }

    Context 'Apply' {
        It 'polls GET /nodes until the node is healthy, pausing PollIntervalSeconds between checks' {
            $answers = [System.Collections.Generic.Queue[string]]::new([string[]]@('offline', 'degraded', 'healthy'))
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith { Get-TestNode -Health $answers.Dequeue() }

            & $step.Apply $context

            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusApi -Times 3 -Exactly
            Should -Invoke -ModuleName NexusFleet -CommandName Start-Sleep -Times 2 -Exactly -ParameterFilter { $Seconds -eq 2 }
        }

        It 'after a (re)started agent, waits DegradedAfterSeconds before the first check, so an old heartbeat cannot count' {
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith { Get-TestNode -Health 'healthy' }
            $context.State.AgentStarted = $true
            $context.Config.Health.DegradedAfterSeconds = 3

            & $step.Apply $context

            Should -Invoke -ModuleName NexusFleet -CommandName Start-Sleep -Times 1 -Exactly -ParameterFilter { $Seconds -eq 3 }
        }

        It 'gives up after VerifyTimeoutSeconds / PollIntervalSeconds checks, with the last health and a hint' {
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith { Get-TestNode -Health 'offline' }

            { & $step.Apply $context } | Should -Throw '*node-web01 did not become healthy within 10 s (last health: offline)*docker logs nexusinfra-node-agent*'
            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusApi -Times 5 -Exactly
            Should -Invoke -ModuleName NexusFleet -CommandName Start-Sleep -Times 4 -Exactly
        }

        It 'says when the node never showed up' {
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith { @() }

            { & $step.Apply $context } | Should -Throw '*last health: not registered*'
        }
    }
}
