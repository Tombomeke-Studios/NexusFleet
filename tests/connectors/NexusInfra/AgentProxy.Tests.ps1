[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks and mocks; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../../NexusFleet.psd1') -Force -PassThru
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../steps/TestStepContext.ps1')
    $step = & $module { Get-NexusStep -Connector 'NexusInfra' } | Where-Object Name -EQ 'AgentProxy'

    # A context with the proxy on, and what the inspect script prints for a proxy that is exactly right.
    function Get-ProxyContext {
        param([switch]$Outbound)
        $context = Get-TestStepContext -Module $module -Outbound:$Outbound
        $context.Config.Agent.Proxy.Enabled = $true
        $context.Config.Agent.Proxy.AllowFrom = @('10.0.0.2')
        $context
    }
    function Get-ProxyInspect {
        param([hashtable]$Context, [hashtable]$Replace = @{})
        $hash = & $module { param($Config) Get-NexusAgentProxyHash -Config $Config } $Context.Config
        $lines = [ordered]@{
            exists = 'exists=yes'; image = 'image=caddy:2.10.2-alpine'; running = 'running=true'; restart = 'restart=unless-stopped'
            network = 'network=host'; label = "label=$hash"; file = "file=$hash"
        }
        foreach ($key in $Replace.Keys) { $lines[$key] = $Replace[$key] }
        Get-TestCommandResult -StdOut @($lines.Values)
    }
}

AfterAll {
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'Step AgentProxy (K33)' {
    It 'runs after the agent container and before the health check (Order 35)' {
        $step.Order | Should -Be 35
    }

    Context 'Test with the proxy on' {
        BeforeEach {
            $context = Get-ProxyContext
        }

        It 'is in order when the proxy runs with the current Caddyfile on the host network' {
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Get-ProxyInspect -Context $context }

            & $step.Test $context | Should -BeTrue
        }

        It 'is not in order when <Why>' -ForEach @(
            @{ Why = 'there is no proxy'; Replace = @{ exists = 'exists=no' }; Detail = 'there is no agent proxy' }
            @{ Why = 'it is stopped'; Replace = @{ running = 'running=false' }; Detail = 'it is running' }
            @{ Why = 'it runs another image'; Replace = @{ image = 'image=caddy:latest' }; Detail = 'the image is caddy:2.10.2-alpine' }
            @{ Why = 'it is not on the host network'; Replace = @{ network = 'network=bridge' }; Detail = 'host network' }
            @{ Why = 'it was started with another allowlist'; Replace = @{ label = 'label=abc' }; Detail = 'current allowlist' }
            @{ Why = 'the Caddyfile on the host was changed'; Replace = @{ file = 'file=abc' }; Detail = 'Caddyfile on the host' }
        ) {
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Get-ProxyInspect -Context $context -Replace $Replace }

            & $step.Test $context | Should -BeFalse
            $context.State.Detail | Should -Match ([regex]::Escape($Detail))
        }
    }

    Context 'Test with the proxy off (the default)' {
        It 'is in order when no proxy runs' {
            $context = Get-TestStepContext -Module $module
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Get-TestCommandResult -StdOut 'exists=no' }

            & $step.Test $context | Should -BeTrue
        }

        It 'is not in order when a proxy still runs: it is removed' {
            $context = Get-TestStepContext -Module $module
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Get-TestCommandResult -StdOut 'exists=yes', 'running=true' }

            & $step.Test $context | Should -BeFalse
            $context.State.Detail | Should -Match 'does not ask for one'
        }

        It 'wants no proxy on a host with reach outbound, even with the proxy on: it publishes nothing' {
            $context = Get-ProxyContext -Outbound
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Get-TestCommandResult -StdOut 'exists=no' }

            & $step.Test $context | Should -BeTrue
        }
    }

    Context 'Apply with the proxy on' {
        BeforeEach {
            $context = Get-ProxyContext
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Get-TestCommandResult }
            & $step.Apply $context
        }

        It 'writes the Caddyfile with the allowlist, untouched by bash' {
            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -ParameterFilter {
                $Command -match "<<'NEXUSFLEET_CADDYFILE'" -and $Command -match '@denied not remote_ip 10\.0\.0\.2' -and
                $Command -match 'reverse_proxy 127\.0\.0\.1:9100'
            }
        }

        It 'runs the pinned Caddy on the host network with the restart policy, labelled with the hash of its Caddyfile' {
            $hash = & $module { param($Config) Get-NexusAgentProxyHash -Config $Config } $context.Config
            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -ParameterFilter {
                $Command -match "docker run -d --name 'nexusfleet-agent-proxy' --restart 'unless-stopped' --network host" -and
                $Command -match "--label 'nexusfleet\.caddyfile=$hash'" -and
                $Command -match "-v '/etc/nexusinfra/agent-proxy/Caddyfile:/etc/caddy/Caddyfile:ro' 'caddy:2\.10\.2-alpine'"
            }
        }

        It 'keeps a proxy that runs now as -previous, and its Caddyfile as .previous, before it starts the new one' {
            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -ParameterFilter {
                $Command -match "docker rename 'nexusfleet-agent-proxy' 'nexusfleet-agent-proxy-previous'" -and
                $Command -match "mv -f '/etc/nexusinfra/agent-proxy/Caddyfile' '/etc/nexusinfra/agent-proxy/Caddyfile.previous'" -and
                $Command.IndexOf('docker rename') -lt $Command.IndexOf('docker run')
            }
        }
    }

    Context 'Apply with the proxy off' {
        It 'only puts the running proxy aside, and starts none' {
            $context = Get-TestStepContext -Module $module
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Get-TestCommandResult }

            & $step.Apply $context

            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -Times 1 -Exactly -ParameterFilter {
                $Command -match 'docker rename' -and $Command -notmatch 'docker run' -and $Command -notmatch 'NEXUSFLEET_CADDYFILE'
            }
        }
    }

    Context 'Rollback and Complete' {
        BeforeEach {
            $context = Get-ProxyContext
        }

        It 'Rollback removes the new proxy and brings back the Caddyfile and proxy that were there' {
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Get-TestCommandResult -StdOut 'restored=yes' }

            & $step.Rollback $context

            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -Times 1 -Exactly -ParameterFilter {
                $Command -match "docker rm -f 'nexusfleet-agent-proxy'" -and
                $Command -match "mv -f '/etc/nexusinfra/agent-proxy/Caddyfile.previous' '/etc/nexusinfra/agent-proxy/Caddyfile'" -and
                $Command -match "docker rename 'nexusfleet-agent-proxy-previous' 'nexusfleet-agent-proxy'" -and
                $Command -match "docker start 'nexusfleet-agent-proxy'"
            }
        }

        It 'Rollback logs that the proxy from before runs again' {
            $context.RunContext = & $module { param($Root) Initialize-NexusRunContext -LogRoot $Root } $TestDrive
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Get-TestCommandResult -StdOut 'restored=yes' }

            & $step.Rollback $context

            Get-Content -Path (Join-Path -Path $context.RunContext.LogDirectory -ChildPath 'node-web01.log') -Raw |
                Should -Match 'the agent proxy that ran before this installation runs again'
        }

        It 'Complete removes the kept proxy and its Caddyfile' {
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Get-TestCommandResult }

            & $step.Complete $context

            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -Times 1 -Exactly -ParameterFilter {
                $Command -match "docker rm -f 'nexusfleet-agent-proxy-previous'" -and $Command -match "rm -f '/etc/nexusinfra/agent-proxy/Caddyfile.previous'"
            }
        }
    }
}
