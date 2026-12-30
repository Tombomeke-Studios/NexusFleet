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
    # A context with TLS on (K34): the agentUrl is https on the proxy's port.
    function Get-TlsContext {
        $context = Get-ProxyContext
        $context.Config.Agent.Proxy.Tls.Enabled = $true
        $context.HostInfo.AgentUrl = 'https://10.0.0.5:9101'
        $context
    }
    # What the inspect script prints for a TLS proxy serving -Certificate (New-NexusNodeCertificate's answer).
    function Get-TlsInspect {
        param([hashtable]$Context, [pscustomobject]$Certificate, [hashtable]$Replace = @{})
        $base64 = [System.Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($Certificate.CertificatePem))
        $all = @{ certfile = "certfile=$base64"; keyfile = 'keyfile=yes'; certificate = "certificate=$($Certificate.Thumbprint)" }
        foreach ($key in $Replace.Keys) { $all[$key] = $Replace[$key] }
        $inspect = Get-ProxyInspect -Context $Context -Replace $Replace
        $inspect.StdOut = (@($inspect.StdOut) + $all.certfile + $all.keyfile + $all.certificate) -join "`n"
        $inspect
    }
    $savedUserFolder = $env:NEXUSFLEET_HOME
}

AfterAll {
    $env:NEXUSFLEET_HOME = $savedUserFolder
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

        It 'is not in order when a TLS certificate is left on the host: it is removed' {
            $context = Get-TestStepContext -Module $module
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Get-TestCommandResult -StdOut 'certfile=LS0t', 'keyfile=yes', 'exists=no' }

            & $step.Test $context | Should -BeFalse
            $context.State.Detail | Should -Match 'TLS certificate'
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
                $Command -match "docker run -d --name 'nexusfleet-agent-proxy' --label nexusfleet\.install=abc123 --restart 'unless-stopped' --log-opt max-size=1m --log-opt max-file=1 --network host" -and
                $Command -match "--label 'nexusfleet\.caddyfile=$hash'" -and
                $Command -match "-v '/etc/nexusinfra/agent-proxy/Caddyfile:/etc/caddy/Caddyfile:ro' 'caddy:2\.10\.2-alpine'"
            }
        }

        It 'keeps a proxy that runs now as -previous, and its Caddyfile as .previous, before it starts the new one' {
            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -ParameterFilter {
                $Command -match "docker rename 'nexusfleet-agent-proxy' 'nexusfleet-agent-proxy-previous'" -and
                $Command -match "for f in '/etc/nexusinfra/agent-proxy/Caddyfile' '/etc/nexusinfra/agent-proxy/agent.crt' '/etc/nexusinfra/agent-proxy/agent.key'" -and
                $Command -match 'mv -f "\$f" "\$f.previous"' -and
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
                $Command -match "for f in '/etc/nexusinfra/agent-proxy/Caddyfile' '/etc/nexusinfra/agent-proxy/agent.crt'" -and
                $Command -match 'mv -f "\$f.previous" "\$f"' -and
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
                $Command -match "docker rm -f 'nexusfleet-agent-proxy-previous'" -and
                $Command -match "rm -f '/etc/nexusinfra/agent-proxy/Caddyfile.previous' '/etc/nexusinfra/agent-proxy/agent.crt.previous' '/etc/nexusinfra/agent-proxy/agent.key.previous'"
            }
        }
    }

    Context 'TLS (K34)' {
        BeforeAll {
            $env:NEXUSFLEET_HOME = Join-Path -Path $TestDrive -ChildPath 'tls-home'
            $null = & $module { Get-NexusCertificateAuthority -Create }
            $good = & $module { New-NexusNodeCertificate -Address '10.0.0.5' -ValidDays 365 }
        }

        BeforeEach {
            $context = Get-TlsContext
        }

        It 'is in order when the proxy serves a valid certificate of the CA for the agentUrl''s address' {
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Get-TlsInspect -Context $context -Certificate $good }

            & $step.Test $context | Should -BeTrue
        }

        It 'is not in order when <Why>' -ForEach @(
            @{ Why = 'there is no certificate on the host'; Replace = @{ certfile = 'certfile=' }; Detail = 'no readable certificate' }
            @{ Why = 'the certificate on the host is damaged (#325)'; Replace = @{ certfile = 'certfile=LS0tLS1CRUdJTg==' }; Detail = 'no readable certificate' }
            @{ Why = 'the certificate on the host is not even base64 (#325)'; Replace = @{ certfile = 'certfile=%%%' }; Detail = 'no readable certificate' }
            @{ Why = 'its key is missing'; Replace = @{ keyfile = 'keyfile=no' }; Detail = 'the key of the certificate is on the host' }
            @{ Why = 'the proxy serves another certificate'; Replace = @{ certificate = 'certificate=abc' }; Detail = 'it serves the certificate on the host' }
            @{ Why = 'the proxy was started without TLS'; Replace = @{ label = 'label=abc' }; Detail = 'current allowlist' }
        ) {
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Get-TlsInspect -Context $context -Certificate $good -Replace $Replace }

            & $step.Test $context | Should -BeFalse
            $context.State.Detail | Should -Match ([regex]::Escape($Detail))
        }

        It 'is not in order when the certificate is for another address' {
            $context.HostInfo.AgentUrl = 'https://10.0.0.9:9101'
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Get-TlsInspect -Context $context -Certificate $good }

            & $step.Test $context | Should -BeFalse
            $context.State.Detail | Should -Match 'not for 10\.0\.0\.9'
        }

        It 'renews a certificate that ends within RenewDays' {
            $short = & $module { New-NexusNodeCertificate -Address '10.0.0.5' -ValidDays 10 }
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Get-TlsInspect -Context $context -Certificate $short }

            & $step.Test $context | Should -BeFalse
            $context.State.Detail | Should -Match 'within 30 days'
        }

        It 'is not in order without a CA (a dry run before the first install)' {
            $env:NEXUSFLEET_HOME = Join-Path -Path $TestDrive -ChildPath 'no-ca'
            try {
                Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Get-TlsInspect -Context $context -Certificate $good }
                & $step.Test $context | Should -BeFalse
                $context.State.Detail | Should -Match 'no NexusFleet CA yet'
            }
            finally {
                $env:NEXUSFLEET_HOME = Join-Path -Path $TestDrive -ChildPath 'tls-home'
            }
        }

        Context 'Apply' {
            BeforeEach {
                $sent = @{ Secrets = $null }
                Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { $sent.Secrets = $Secret; Get-TestCommandResult }
                & $step.Apply $context
            }

            It 'sends a new certificate for the agentUrl''s address and its key over stdin, never in the command' {
                $sent.Secrets | Should -HaveCount 2
                $lines = $sent.Secrets | ForEach-Object { [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String([System.Net.NetworkCredential]::new('', $_).Password)) }
                $lines[0] | Should -Match 'BEGIN CERTIFICATE'
                $lines[1] | Should -Match 'BEGIN PRIVATE KEY'
                $certificate = [System.Security.Cryptography.X509Certificates.X509Certificate2]::CreateFromPem($lines[0])
                $certificate.MatchesHostname('10.0.0.5', $false, $false) | Should -BeTrue
                Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -ParameterFilter { $Command -notmatch 'PRIVATE KEY' -and $Command -notmatch 'BEGIN CERTIFICATE' }
            }

            It 'reads stdin first, and writes both files with mode 600 before their content' {
                Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -ParameterFilter {
                    $Command -match "(?s)^set -eu\nIFS= read -r certificate\nIFS= read -r key\n" -and
                    $Command -match "install -m 600 /dev/null '/etc/nexusinfra/agent-proxy/agent.key'\nprintf '%s' `"\`$key`" \| base64 -d \| sudo -n tee '/etc/nexusinfra/agent-proxy/agent.key'" -and
                    $Command -match "install -m 600 /dev/null '/etc/nexusinfra/agent-proxy/agent.crt'"
                }
            }

            It 'mounts both read-only into Caddy, labels the fingerprint, and serves https' {
                Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -ParameterFilter {
                    $Command -match "--label 'nexusfleet\.certificate=[0-9a-f]{64}'" -and
                    $Command -match "-v '/etc/nexusinfra/agent-proxy/agent.crt:/etc/caddy/agent.crt:ro' -v '/etc/nexusinfra/agent-proxy/agent.key:/etc/caddy/agent.key:ro'" -and
                    $Command -match 'https://:9101 \{' -and $Command -match 'tls /etc/caddy/agent.crt /etc/caddy/agent.key'
                }
            }
        }

        It 'Apply adds the key to the secrets of the run, so no log can show it' {
            $context.RunContext = & $module { param($Root) Initialize-NexusRunContext -LogRoot $Root } $TestDrive
            $sent = @{ Secrets = $null }
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { $sent.Secrets = $Secret; Get-TestCommandResult }

            & $step.Apply $context

            $key = [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String([System.Net.NetworkCredential]::new('', $sent.Secrets[1]).Password))
            $context.RunContext.Secrets | Should -Contain $key
        }
    }
}
