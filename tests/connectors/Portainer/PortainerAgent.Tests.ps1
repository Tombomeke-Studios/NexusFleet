[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks and mocks; the analyzer does not look across script blocks.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Test data: fake secrets, never real ones.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../../NexusFleet.psd1') -Force -PassThru
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../steps/TestStepContext.ps1')
    $agentStep = & $module { Get-NexusStep -Connector 'Portainer' } | Where-Object Name -EQ 'PortainerAgent'
    $verifyStep = & $module { Get-NexusStep -Connector 'Portainer' } | Where-Object Name -EQ 'VerifyEnvironmentUp'

    # A step context for Portainer: the shared test context with Portainer's platform and secret.
    function Get-PortainerStepContext {
        param([switch]$WithoutSecrets)
        $context = Get-TestStepContext -Module $module -WithoutSecrets
        $context.Config.Platform = 'Portainer'
        $context.Config.Portainer.VerifyTimeoutSeconds = 6
        $context.Config.Portainer.PollIntervalSeconds = 2
        if (-not $WithoutSecrets) {
            $context.Secrets = @{ AgentSecret = (ConvertTo-SecureString -String 'Agent-S3cret' -AsPlainText -Force) }
        }
        $context
    }

    # What the inspect script prints for an agent that is exactly right; tests change or drop one line.
    function Get-InspectResult {
        param([hashtable]$Replace = @{}, [string[]]$Drop = @())
        $lines = [ordered]@{
            exists  = 'exists=yes'
            image   = 'image=portainer/agent:lts'
            running = 'running=true'
            restart = 'restart=always'
            port    = 'port=9001->9001/tcp'
            socket  = 'mount=/var/run/docker.sock:/var/run/docker.sock'
            volumes = 'mount=/var/lib/docker/volumes:/var/lib/docker/volumes'
            secret  = 'secret=set'
        }
        foreach ($key in $Replace.Keys) { $lines[$key] = $Replace[$key] }
        foreach ($key in $Drop) { $lines.Remove($key) }
        Get-TestCommandResult -StdOut @($lines.Values)
    }
}

AfterAll {
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'Step PortainerAgent' {
    BeforeEach {
        $context = Get-PortainerStepContext
    }

    It 'runs after Docker and before the environment is registered (Order 20)' {
        $agentStep.Order | Should -Be 20
        $agentStep.Connector | Should -Be 'Portainer'
    }

    It 'is in order when the agent runs with every setting' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Get-InspectResult }

        & $agentStep.Test $context | Should -BeTrue
    }

    It 'asks the host only whether AGENT_SECRET is set, never its value' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Get-InspectResult }

        $null = & $agentStep.Test $context

        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -Times 1 -Exactly -ParameterFilter {
            $Command -match "grep -q '\^AGENT_SECRET='" -and $Command -notmatch 'Agent-S3cret'
        }
    }

    It 'is not in order when <Why>' -ForEach @(
        @{ Why = 'there is no container'; Replace = @{ exists = 'exists=no' }; Drop = @('image', 'running', 'restart', 'port', 'socket', 'volumes', 'secret') }
        @{ Why = 'it is stopped'; Replace = @{ running = 'running=false' }; Drop = @() }
        @{ Why = 'it runs another image'; Replace = @{ image = 'image=portainer/agent:2.19.0' }; Drop = @() }
        @{ Why = 'the restart policy is missing'; Replace = @{ restart = 'restart=no' }; Drop = @() }
        @{ Why = 'the port is not published'; Replace = @{}; Drop = @('port') }
        @{ Why = 'the Docker socket is not mounted'; Replace = @{}; Drop = @('socket') }
        @{ Why = 'the Docker volumes are not mounted'; Replace = @{}; Drop = @('volumes') }
        @{ Why = 'AGENT_SECRET is not set'; Replace = @{}; Drop = @('secret') }
    ) {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Get-InspectResult -Replace $Replace -Drop $Drop }

        & $agentStep.Test $context | Should -BeFalse
        $context.State.Detail | Should -Not -BeNullOrEmpty
    }

    It 'is never in order with -Force (the way to apply a changed AGENT_SECRET)' {
        $context.Force = $true
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Get-InspectResult }

        & $agentStep.Test $context | Should -BeFalse
        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -Times 0 -Exactly
    }

    It 'sends the secret over stdin, never on the command line, and starts the agent with every setting' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Get-TestCommandResult }

        & $agentStep.Apply $context

        $context.State.AgentStarted | Should -BeTrue
        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -Times 1 -Exactly -ParameterFilter {
            $Secret.Count -eq 1 -and [System.Net.NetworkCredential]::new('', $Secret[0]).Password -eq 'Agent-S3cret' -and
            $Command -notmatch 'Agent-S3cret' -and $Command -match "--restart 'always'" -and $Command -match '-p 9001:9001' -and
            $Command -match "--env-file '/etc/portainer/agent.env'" -and $Command -match "'/var/lib/docker/volumes:/var/lib/docker/volumes'" -and
            $Command -match "docker rename 'portainer_agent' 'portainer_agent-previous'"
        }
    }

    It 'refuses to start without the AGENT_SECRET' {
        $context = Get-PortainerStepContext -WithoutSecrets

        { & $agentStep.Apply $context } | Should -Throw -ExpectedMessage '*AGENT_SECRET*'
    }

    It 'rolls back nothing when Apply stopped before it touched the agent (the image could not be pulled)' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Get-TestCommandResult }

        & $agentStep.Rollback $context

        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -Times 0 -Exactly
    }

    It 'brings back the agent that ran before on a rollback, and removes it once all went well' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Get-TestCommandResult }
        # Apply got as far as the agent itself.
        $context.State.AgentChanged = $true

        & $agentStep.Rollback $context
        & $agentStep.Complete $context

        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -Times 1 -Exactly -ParameterFilter {
            $Command -match "docker rename 'portainer_agent-previous' 'portainer_agent'" -and $Command -match 'docker start'
        }
        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -Times 1 -Exactly -ParameterFilter {
            $Command -match "^sudo -n docker rm -f 'portainer_agent-previous'"
        }
    }
}

Describe 'Step VerifyEnvironmentUp' {
    BeforeEach {
        $context = Get-PortainerStepContext
        Mock -ModuleName NexusFleet -CommandName Start-Sleep -MockWith { }
    }

    It 'runs last (Order 45)' {
        $verifyStep.Order | Should -Be 45
    }

    It 'is never in order right after a new agent started (the status may be the old agent''s)' {
        $context.State.AgentStarted = $true
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith { throw 'not asked' }

        & $verifyStep.Test $context | Should -BeFalse
    }

    It 'is in order when Portainer reports the environment up' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith { [pscustomobject]@{ Id = 3; Name = 'node-web01'; Status = 1 } }

        & $verifyStep.Test $context | Should -BeTrue
    }

    It 'says what is wrong when the environment is <Why>' -ForEach @(
        @{ Why = 'down'; Answer = @{ Id = 3; Name = 'node-web01'; Status = 2 }; Detail = 'Portainer reports the environment down' }
        @{ Why = 'missing'; Answer = @{ Id = 3; Name = 'node-other'; Status = 1 }; Detail = 'the environment is not registered' }
    ) {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith { [pscustomobject]$Answer }

        & $verifyStep.Test $context | Should -BeFalse
        $context.State.Detail | Should -Be $Detail
    }

    It 'asks Portainer to look again until the environment is up' {
        $state = @{ Snapshots = 0 }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $Path -like '/endpoints?*' } -MockWith { [pscustomobject]@{ Id = 3; Name = 'node-web01'; URL = 'tcp://10.0.0.5:9001'; Status = 2 } }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $Path -eq '/endpoints/3/snapshot' } -MockWith { $state.Snapshots++ }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $Path -eq '/endpoints/3' } -MockWith {
            [pscustomobject]@{ Id = 3; Status = $(if ($state.Snapshots -ge 2) { 1 } else { 2 }) }
        }

        & $verifyStep.Apply $context

        $state.Snapshots | Should -Be 2
    }

    It 'gives up after Portainer.VerifyTimeoutSeconds with the likely causes' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $Path -like '/endpoints?*' } -MockWith { [pscustomobject]@{ Id = 3; Name = 'node-web01'; URL = 'tcp://10.0.0.5:9001'; Status = 2 } }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $Path -like '/endpoints/3*' } -MockWith { [pscustomobject]@{ Id = 3; Status = 2 } }

        { & $verifyStep.Apply $context } | Should -Throw -ExpectedMessage '*not up in Portainer within 6 s*tcp://10.0.0.5:9001*AGENT_SECRET*docker logs portainer_agent*'
        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $Path -eq '/endpoints/3/snapshot' } -Times 3 -Exactly
    }

    It 'stops at once when the environment is not registered' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith { @() }

        { & $verifyStep.Apply $context } | Should -Throw -ExpectedMessage '*no environment named node-web01*'
    }
}
