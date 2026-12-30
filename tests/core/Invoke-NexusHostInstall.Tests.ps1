# Invoke-NexusHostInstall with the real steps and the real step runner, against a fake host and a fake panel
# (FakeFleet.ps1). These tests carry the three "Klaar als" criteria for one host: it becomes healthy, a second run
# changes nothing, and a failure is rolled back. The parallel part is tested in tests/public/Install-NexusNode*.
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks and mocks; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force -PassThru
    . (Join-Path -Path $PSScriptRoot -ChildPath 'FakeFleet.ps1')
    $config = & $module { Get-NexusConfig }
    # The direct route without the proxy; the default (K54) is tested in tests/public/ProtectedByDefault.Tests.ps1.
    $config.Agent.Proxy.Enabled = $false
    $config.Health.VerifyTimeoutSeconds = 6
    $config.Health.PollIntervalSeconds = 2
    $session = Get-FakeSession
    $hostInfo = Get-FakeHostInfo -Name 'node-web01' -Address '10.0.0.5'

    $install = {
        param([switch]$PlanOnly, [switch]$NoSecrets, [switch]$Force)
        $secrets = if ($NoSecrets) { $null } else { Get-FakeSecretSet }
        & $module {
            param($HostInfo, $Config, $Session, $Secrets, $PlanOnly, $Force)
            Invoke-NexusHostInstall -HostInfo $HostInfo -Config $Config -Session $Session -Secrets $Secrets -PlanOnly:$PlanOnly -Force:$Force
        } $hostInfo $config $session $secrets $PlanOnly $Force
    }
}

AfterAll {
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'Invoke-NexusHostInstall' {
    BeforeEach {
        $fake = Get-FakeFleet
        Add-FakeHost -Fake $fake -Address '10.0.0.5'
        $preflightFails = $null
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostPreflight -MockWith { Get-FakePreflight -HostInfo $HostInfo -FailStep $preflightFails }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Invoke-FakeHostCommand -Fake $fake -HostName $HostName -Command $Command -Secret $PesterBoundParameters.Secret }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith { Invoke-FakeApi -Fake $fake -Method $Method -Path $Path -Body $Body }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusBrokerCommand -MockWith { Invoke-FakeBrokerCommand -Fake $fake -Script $Script }
        Mock -ModuleName NexusFleet -CommandName Start-Sleep -MockWith { }
    }

    Context 'a fresh host' {
        It 'applies every step in order and ends with a healthy node' {
            $result = & $install

            $result.PSObject.TypeNames | Should -Contain 'NexusFleet.InstallResult'
            $result.Success | Should -BeTrue
            $result.Changed | Should -BeTrue
            $result.Steps.Step | Should -Be @('Docker', 'RegisterNode', 'AgentToken', 'AgentAuthority', 'AgentContainer', 'AgentProxy', 'VerifyHealthy', 'AgentReachable')
            $result.Steps.Outcome | Should -Be @('Applied', 'Applied', 'AlreadyDone', 'AlreadyDone', 'Applied', 'AlreadyDone', 'Applied', 'AlreadyDone')
            $fake.Changes | Should -Be @('10.0.0.5 install docker', 'POST /nodes node-web01', '10.0.0.5 start agent')
            $fake.Heartbeating['node-web01'] | Should -BeTrue
            # VerifyHealthy Applied: its Test still saw offline (no heartbeat yet), its Apply polled until healthy.
            # AgentReachable changes nothing: once NexusInfra reaches the agent, its Test is already in order.
        }

        It 'keeps the preflight checks in the result' {
            (& $install).Preflight.Checks.Name | Should -Contain 'Reachable'
        }
    }

    Context 'a host with reach outbound (behind NAT)' {
        BeforeEach {
            $outboundHost = Get-FakeHostInfo -Name 'node-laptop' -Address '10.0.0.7' -Outbound
            Add-FakeHost -Fake $fake -Address '10.0.0.7'
            # Behind TLS, as over the internet: the link is then wss://.
            $tlsSession = Get-FakeSession
            $tlsSession.BaseUrl = 'https://nexus.example.com'
            $installOutbound = {
                param([pscustomobject]$Session = $tlsSession)
                & $module {
                    param($HostInfo, $Config, $Session, $Secrets)
                    Invoke-NexusHostInstall -HostInfo $HostInfo -Config $Config -Session $Session -Secrets $Secrets
                } $outboundHost $config $Session (Get-FakeSecretSet)
            }
        }

        It 'becomes a node NexusInfra can control over the link, with a token minted for it, and a second run changes nothing' {
            $result = & $installOutbound

            $result.Success | Should -BeTrue
            $result.Steps.Outcome | Should -Be @('Applied', 'Applied', 'AlreadyDone', 'AlreadyDone', 'Applied', 'AlreadyDone', 'Applied', 'AlreadyDone')
            $fake.Changes | Should -Be @('10.0.0.7 install docker', 'POST /nodes node-laptop', 'POST /nodes/node-laptop/link-token', '10.0.0.7 start agent')
            $fake.Nodes['node-laptop'].connection | Should -Be 'outbound'
            $fake.Nodes['node-laptop'].linked | Should -BeTrue

            $fake.Changes.Clear()
            $second = & $installOutbound

            $second.Changed | Should -BeFalse
            $fake.Changes | Should -BeNullOrEmpty
        }

        It 'keeps the token of an agent whose link is up, so a rollback could bring that agent back (#243)' {
            $null = & $installOutbound
            $fake.Changes.Clear()

            $forced = & $module {
                param($HostInfo, $Config, $Session, $Secrets)
                Invoke-NexusHostInstall -HostInfo $HostInfo -Config $Config -Session $Session -Secrets $Secrets -Force
            } $outboundHost $config $tlsSession (Get-FakeSecretSet)

            $forced.Success | Should -BeTrue
            $fake.Changes | Should -Not -Contain 'POST /nodes/node-laptop/link-token'
            # The token is read on the host from the running container: an empty third line, never the token itself.
            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -ParameterFilter {
                $Command -like '*docker run*' -and $Secret.Count -eq 3 -and
                [System.Net.NetworkCredential]::new('', $Secret[2]).Password -eq '' -and $Command -like "*sed -n `"s/^AGENT_LINK_TOKEN=//p`"*"
            }
        }

        It 'mints a new token when the link of the agent is down' {
            $null = & $installOutbound
            $fake.Nodes['node-laptop'].linked = $false
            $fake.Changes.Clear()

            $null = & $module {
                param($HostInfo, $Config, $Session, $Secrets)
                Invoke-NexusHostInstall -HostInfo $HostInfo -Config $Config -Session $Session -Secrets $Secrets -Force
            } $outboundHost $config $tlsSession (Get-FakeSecretSet)

            $fake.Changes | Should -Contain 'POST /nodes/node-laptop/link-token'
        }

        It 'gives the preflight and the steps the link URL of the connection' {
            $null = & $installOutbound

            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostPreflight -ParameterFilter {
                $LinkUrl -eq 'wss://nexus.example.com/agent-link' -and -not $LinkUnsupported
            }
        }

        It 'tells the preflight when the control plane does not support the agent link' {
            $old = $tlsSession.PSObject.Copy()
            $old.Features = @()

            $null = & $installOutbound -Session $old

            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostPreflight -ParameterFilter { $LinkUnsupported }
        }
    }

    Context 'a second run (idempotency)' {
        It 'changes nothing on a host that is already a healthy node' {
            $null = & $install
            $fake.Changes.Clear()

            $second = & $install

            $second.Success | Should -BeTrue
            $second.Changed | Should -BeFalse
            $second.Steps.Outcome | Should -Be @('AlreadyDone', 'AlreadyDone', 'AlreadyDone', 'AlreadyDone', 'AlreadyDone', 'AlreadyDone', 'AlreadyDone', 'AlreadyDone')
            $fake.Changes | Should -BeNullOrEmpty
        }

        It 'with -Force recreates only the agent on a finished host (to apply a changed secret)' {
            $null = & $install
            $fake.Changes.Clear()

            $forced = & $install -Force

            $forced.Success | Should -BeTrue
            $forced.Changed | Should -BeTrue
            $forced.Steps.Outcome | Should -Be @('AlreadyDone', 'AlreadyDone', 'AlreadyDone', 'AlreadyDone', 'Applied', 'AlreadyDone', 'Applied', 'AlreadyDone')
            # The running agent is kept until the new one is healthy, then removed (#243).
            $fake.Changes | Should -Be @('10.0.0.5 keep previous agent', '10.0.0.5 start agent', '10.0.0.5 remove previous agent')
        }

        It 'brings the agent that ran before back when a later step fails (#243)' {
            $fake.Hosts['10.0.0.5'].Docker = $true
            $null = & $install
            $fake.Changes.Clear()
            $fake.Unreachable.Add('node-web01')

            $result = & $install -Force

            $result.Success | Should -BeFalse
            $result.Step | Should -Be 'AgentReachable'
            ($result.Steps | Where-Object Step -EQ 'AgentContainer').Rollback | Should -Be 'Done'
            $fake.Changes | Should -Contain '10.0.0.5 restore previous agent'
            $fake.Changes | Should -Not -Contain '10.0.0.5 remove previous agent'
            $fake.Hosts['10.0.0.5'].Agent | Should -BeTrue
            $fake.Hosts['10.0.0.5'].Previous | Should -BeNullOrEmpty
        }

        It 'brings the agent back when the new container does not even start (#243)' {
            $fake.Hosts['10.0.0.5'].Docker = $true
            $null = & $install
            $fake.Changes.Clear()
            $fake.FailAt = 'AgentContainer'

            $result = & $install -Force

            $result.Step | Should -Be 'AgentContainer'
            $fake.Changes | Should -Contain '10.0.0.5 restore previous agent'
            $fake.Hosts['10.0.0.5'].Agent | Should -BeTrue
        }

        It 'keeps the running agent when the new image cannot be pulled (#279)' {
            $fake.Hosts['10.0.0.5'].Docker = $true
            $null = & $install
            $fake.Changes.Clear()
            $fake.FailAt = 'AgentPull'

            $result = & $install -Force

            $result.Success | Should -BeFalse
            $result.Step | Should -Be 'AgentContainer'
            $result.Error | Should -Match 'pull the agent image'
            $fake.Changes | Should -BeNullOrEmpty
            $fake.Hosts['10.0.0.5'].Agent | Should -BeTrue
            $fake.Heartbeating.Keys | Should -Contain 'node-web01'
        }

        It 'removes the agent and its env file on a host that had none before, as before' {
            $fake.Unreachable.Add('node-web01')

            $result = & $install

            $result.Success | Should -BeFalse
            $fake.Hosts['10.0.0.5'].Agent | Should -BeFalse
            $fake.Changes | Should -Not -Contain '10.0.0.5 restore previous agent'
        }

        It 'only does what is missing: Docker present, node and agent not' {
            $fake.Hosts['10.0.0.5'].Docker = $true

            $result = & $install

            $result.Steps.Outcome | Should -Be @('AlreadyDone', 'Applied', 'AlreadyDone', 'AlreadyDone', 'Applied', 'AlreadyDone', 'Applied', 'AlreadyDone')
            $fake.Changes | Should -Not -Contain '10.0.0.5 install docker'
        }
    }

    Context 'plan only (-WhatIf)' {
        It 'makes no changing call and reports what would be applied, without secrets' {
            $result = & $install -PlanOnly -NoSecrets

            $result.Success | Should -BeTrue
            $result.PlanOnly | Should -BeTrue
            $result.Changed | Should -BeFalse
            $result.Steps.Outcome | Should -Be @('WouldApply', 'WouldApply', 'AlreadyDone', 'AlreadyDone', 'WouldApply', 'AlreadyDone', 'WouldApply', 'WouldApply')
            $fake.Changes | Should -BeNullOrEmpty
            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusApi -Times 0 -ParameterFilter { $Method -ne 'GET' }
        }

        It 'reports AlreadyDone for a finished host' {
            $null = & $install
            $fake.Changes.Clear()

            (& $install -PlanOnly -NoSecrets).Steps.Outcome | Should -Be @('AlreadyDone', 'AlreadyDone', 'AlreadyDone', 'AlreadyDone', 'AlreadyDone', 'AlreadyDone', 'AlreadyDone', 'AlreadyDone')
        }
    }

    Context 'rollback, with a failure in each step' {
        It 'Docker fails: nothing else runs, nothing to undo' {
            $fake.FailAt = 'Docker'

            $result = & $install

            $result.Success | Should -BeFalse
            $result.Step | Should -Be 'Docker'
            $result.Error | Should -Match 'Unable to locate package'
            $result.Steps.Outcome | Should -Be @('Failed', 'NotRun', 'NotRun', 'NotRun', 'NotRun', 'NotRun', 'NotRun', 'NotRun')
            # The failed Apply is rolled back too: it may have half installed the package.
            $fake.Changes | Should -Be @('10.0.0.5 install docker', '10.0.0.5 remove docker')
        }

        It 'RegisterNode fails: Docker, installed by this run, is removed again' {
            $fake.FailAt = 'RegisterNode'

            $result = & $install

            $result.Step | Should -Be 'RegisterNode'
            $result.Steps.Rollback | Should -Be @('Done', 'Done', $null, $null, $null, $null, $null, $null)
            $fake.Changes[-1] | Should -Be '10.0.0.5 remove docker'
            $fake.Hosts['10.0.0.5'].Docker | Should -BeFalse
            $fake.Nodes.Count | Should -Be 0
        }

        It 'AgentContainer fails: the new node record is deleted and Docker removed, in reverse order' {
            $fake.FailAt = 'AgentContainer'

            $result = & $install

            $result.Step | Should -Be 'AgentContainer'
            $result.Error | Should -Match 'port is already allocated'
            $fake.Changes | Should -Be @('10.0.0.5 install docker', 'POST /nodes node-web01', '10.0.0.5 start agent',
                '10.0.0.5 remove agent', 'DELETE /nodes/node-web01', '10.0.0.5 remove docker')
        }

        It 'VerifyHealthy times out: everything this run did is undone, and the error says why' {
            $fake.NeverHealthy = $true

            $result = & $install

            $result.Step | Should -Be 'VerifyHealthy'
            $result.Error | Should -Match 'did not become healthy within 6 s \(last health: offline\)'
            $result.Changed | Should -BeTrue
            $fake.Hosts['10.0.0.5'].Agent | Should -BeFalse
            $fake.Nodes.Count | Should -Be 0
            $fake.Hosts['10.0.0.5'].Docker | Should -BeFalse
        }

        It 'AgentReachable fails (healthy, but NexusInfra cannot call the agent): everything this run did is undone' {
            $fake.Unreachable.Add('node-web01')

            $result = & $install

            $result.Success | Should -BeFalse
            $result.Step | Should -Be 'AgentReachable'
            $result.Error | Should -Match 'cannot reach the agent of node-web01 at http://10\.0\.0\.5:9100'
            $fake.Hosts['10.0.0.5'].Agent | Should -BeFalse
            $fake.Nodes.Count | Should -Be 0
            $fake.Hosts['10.0.0.5'].Docker | Should -BeFalse
        }

        It 'leaves alone what was there before the run (Docker and an existing node record)' {
            $fake.Hosts['10.0.0.5'].Docker = $true
            $fake.Nodes['node-web01'] = @{ id = 'node-web01'; name = 'old name'; location = 'home'; agentUrl = 'http://10.0.0.5:9100' }
            $fake.FailAt = 'AgentContainer'

            $null = & $install

            $fake.Changes | Should -Not -Contain '10.0.0.5 remove docker'
            $fake.Changes | Should -Not -Contain 'DELETE /nodes/node-web01'
            $fake.Nodes.ContainsKey('node-web01') | Should -BeTrue
            # RegisterNode changed its name; the rollback gives the old one back (#244).
            $fake.Nodes['node-web01'].name | Should -Be 'old name'
        }
    }

    Context 'the agent proxy (K33)' {
        BeforeAll {
            $proxyConfig = & $module { Get-NexusConfig }
            $proxyConfig.Health.VerifyTimeoutSeconds = 6
            $proxyConfig.Health.PollIntervalSeconds = 2
            $proxyConfig.Agent.Proxy.Enabled = $true
            $proxyConfig.Agent.Proxy.AllowFrom = @('10.0.0.2')
            $proxiedHost = Get-FakeHostInfo -Name 'node-web01' -Address '10.0.0.5'
            $proxiedHost.AgentUrl = 'http://10.0.0.5:9101'
            $installWith = {
                param([hashtable]$Config, [pscustomobject]$HostInfo)
                & $module {
                    param($HostInfo, $Config, $Session, $Secrets)
                    Invoke-NexusHostInstall -HostInfo $HostInfo -Config $Config -Session $Session -Secrets $Secrets
                } $HostInfo $Config $session (Get-FakeSecretSet)
            }
        }

        It 'on: the agent is published on 127.0.0.1 only and the proxy runs in front of it; a second run changes nothing' {
            $first = & $installWith -Config $proxyConfig -HostInfo $proxiedHost
            $second = & $installWith -Config $proxyConfig -HostInfo $proxiedHost

            $first.Success | Should -BeTrue -Because $first.Error
            $first.Steps.Outcome | Should -Be @('Applied', 'Applied', 'AlreadyDone', 'AlreadyDone', 'Applied', 'Applied', 'Applied', 'AlreadyDone')
            $fake.Hosts['10.0.0.5'].Publish | Should -Be '127.0.0.1:9100:9100'
            $fake.Hosts['10.0.0.5'].Proxy.Hash | Should -Be (& $module { param($Config) Get-NexusAgentProxyHash -Config $Config } $proxyConfig)
            $fake.Nodes['node-web01'].agentUrl | Should -Be 'http://10.0.0.5:9101'
            $second.Changed | Should -BeFalse
        }

        It 'a changed allowlist makes only the proxy again' {
            $null = & $installWith -Config $proxyConfig -HostInfo $proxiedHost
            $changed = & $module { Get-NexusConfig }
            $changed.Agent.Proxy.Enabled = $true
            $changed.Agent.Proxy.AllowFrom = @('10.0.0.3')
            $fake.Changes.Clear()

            $result = & $installWith -Config $changed -HostInfo $proxiedHost

            $result.Steps.Outcome | Should -Be @('AlreadyDone', 'AlreadyDone', 'AlreadyDone', 'AlreadyDone', 'AlreadyDone', 'Applied', 'AlreadyDone', 'AlreadyDone')
            $fake.Changes | Should -Be @('10.0.0.5 keep previous proxy', '10.0.0.5 start proxy', '10.0.0.5 remove previous proxy')
        }

        It 'off again: the agent is published as before and the proxy is removed' {
            $null = & $installWith -Config $proxyConfig -HostInfo $proxiedHost

            $result = & $install

            $result.Success | Should -BeTrue -Because $result.Error
            $result.Steps.Outcome | Should -Be @('AlreadyDone', 'Applied', 'AlreadyDone', 'AlreadyDone', 'Applied', 'Applied', 'Applied', 'AlreadyDone')
            $fake.Hosts['10.0.0.5'].Publish | Should -Be '9100:9100'
            $fake.Hosts['10.0.0.5'].Proxy | Should -BeNullOrEmpty
            $fake.Hosts['10.0.0.5'].ProxyPrevious | Should -BeNullOrEmpty
        }

        It 'a failure after the proxy step brings back the proxy that ran before (K26)' {
            $null = & $installWith -Config $proxyConfig -HostInfo $proxiedHost
            $before = $fake.Hosts['10.0.0.5'].Proxy.Hash
            $changed = & $module { Get-NexusConfig }
            $changed.Agent.Proxy.Enabled = $false
            $changed.Health.VerifyTimeoutSeconds = 6
            $changed.Health.PollIntervalSeconds = 2
            $changed.Agent.Proxy.Enabled = $true
            $changed.Agent.Proxy.AllowFrom = @('10.0.0.3')
            $fake.Unreachable.Add('node-web01')

            $result = & $installWith -Config $changed -HostInfo $proxiedHost

            $result.Step | Should -Be 'AgentReachable'
            $fake.Changes | Should -Contain '10.0.0.5 restore previous proxy'
            $fake.Hosts['10.0.0.5'].Proxy.Hash | Should -Be $before
        }

        It 'a failing proxy is rolled back with the rest of a fresh installation' {
            $fake.FailAt = 'AgentProxy'

            $result = & $installWith -Config $proxyConfig -HostInfo $proxiedHost

            $result.Step | Should -Be 'AgentProxy'
            $fake.Hosts['10.0.0.5'].Proxy | Should -BeNullOrEmpty
            $fake.Hosts['10.0.0.5'].Agent | Should -BeFalse
            $fake.Nodes.Count | Should -Be 0
        }
    }

    Context 'a broker user per node (K45)' {
        BeforeAll {
            $userConfig = & $module { Get-NexusConfig }
            $userConfig.Agent.Proxy.Enabled = $false
            $userConfig.Health.VerifyTimeoutSeconds = 6
            $userConfig.Health.PollIntervalSeconds = 2
            $userConfig.Broker.PerNodeUser = $true
            $userConfig.ControlPlane.Host = 'cp.example.com'
            $userConfig.ControlPlane.User = 'admin'
            $installUser = {
                param([switch]$PlanOnly)
                & $module {
                    param($HostInfo, $Config, $Session, $Secrets, $PlanOnly)
                    Invoke-NexusHostInstall -HostInfo $HostInfo -Config $Config -Session $Session -Secrets $Secrets -PlanOnly:$PlanOnly
                } $hostInfo $userConfig $session (Get-FakeSecretSet) $PlanOnly
            }
            $wanted = & $module { Get-NexusBrokerPermission -NodeName 'node-web01' }
        }

        It 'gives a fresh host its own broker user with only the agent''s rights; a second run changes nothing' {
            $first = & $installUser
            $fake.Changes.Clear()
            $second = & $installUser

            $first.Success | Should -BeTrue -Because $first.Error
            $first.Steps.Step | Should -Be @('Docker', 'RegisterNode', 'BrokerUser', 'AgentToken', 'AgentAuthority', 'AgentContainer', 'AgentProxy', 'VerifyHealthy', 'AgentReachable')
            $user = $fake.BrokerUsers['nexusfleet-node-web01']
            $user.Algorithm | Should -Be 'rabbit_password_hashing_sha256'
            $user.Permission.configure | Should -Be $wanted.Configure
            $user.Permission.read | Should -Be $wanted.Read
            # The agent got the URL of its own user, on the broker of the shared URL.
            $fake.Hosts['10.0.0.5'].BrokerUrl | Should -Match '^amqp://nexusfleet-node-web01:[0-9a-f]{48}@broker:5672$'
            # The broker got only the hash of the password the agent has: salt (4 bytes) + SHA-256(salt + password).
            $password = ([uri]$fake.Hosts['10.0.0.5'].BrokerUrl).UserInfo.Split(':')[1]
            $stored = [Convert]::FromBase64String($user.PasswordHash)
            $salt = $stored[0..3]
            $expected = [System.Security.Cryptography.SHA256]::HashData([byte[]]($salt + [System.Text.Encoding]::UTF8.GetBytes($password)))
            [Convert]::ToBase64String($stored[4..35]) | Should -Be ([Convert]::ToBase64String($expected))
            $second.Changed | Should -BeFalse
            $second.Steps.Outcome | Should -Not -Contain 'Applied'
            $fake.Changes | Should -BeNullOrEmpty
        }

        It 'moves an agent that used the shared user to its own user' {
            $null = & $install
            $fake.Hosts['10.0.0.5'].BrokerUrl | Should -BeLike 'amqp://fleet:*'

            $result = & $installUser

            ($result.Steps | Where-Object Step -EQ 'BrokerUser').Outcome | Should -Be 'Applied'
            ($result.Steps | Where-Object Step -EQ 'AgentContainer').Outcome | Should -Be 'Applied'
            ($result.Steps | Where-Object Step -EQ 'AgentContainer').Detail | Should -Be 'the agent gets its own broker user'
            $fake.Hosts['10.0.0.5'].BrokerUrl | Should -BeLike 'amqp://nexusfleet-node-web01:*'
        }

        It 'gives a user with other rights the right ones, and leaves the agent running' {
            $null = & $installUser
            $fake.BrokerUsers['nexusfleet-node-web01'].Permission = [pscustomobject]@{ vhost = '/'; configure = '.*'; write = '.*'; read = '.*' }
            $fake.Changes.Clear()

            $result = & $installUser

            ($result.Steps | Where-Object Step -EQ 'BrokerUser').Outcome | Should -Be 'Applied'
            ($result.Steps | Where-Object Step -EQ 'AgentContainer').Outcome | Should -Be 'AlreadyDone'
            $fake.Changes | Should -Be @('broker set rights nexusfleet-node-web01')
            $fake.BrokerUsers['nexusfleet-node-web01'].Permission.write | Should -Be $wanted.Write
        }

        It 'gives a user the agent has no password for a new one (a host made again)' {
            $fake.BrokerUsers['nexusfleet-node-web01'] = @{ PasswordHash = 'old'; Permission = $null }

            $result = & $installUser

            $result.Success | Should -BeTrue -Because $result.Error
            $fake.Changes | Should -Contain 'broker new password nexusfleet-node-web01'
            $fake.BrokerUsers['nexusfleet-node-web01'].PasswordHash | Should -Not -Be 'old'
        }

        It 'deletes the user it created when a later step fails' {
            $fake.NeverHealthy = $true

            $result = & $installUser

            $result.Step | Should -Be 'VerifyHealthy'
            $fake.Changes | Should -Contain 'broker delete user nexusfleet-node-web01'
            $fake.BrokerUsers.Keys | Should -Not -Contain 'nexusfleet-node-web01'
        }

        It 'plans the user and the new agent without changing the broker (-WhatIf)' {
            $result = & $installUser -PlanOnly

            ($result.Steps | Where-Object Step -EQ 'BrokerUser').Outcome | Should -Be 'WouldApply'
            ($result.Steps | Where-Object Step -EQ 'BrokerUser').Detail | Should -Match 'the broker has no user nexusfleet-node-web01'
            ($result.Steps | Where-Object Step -EQ 'AgentContainer').Outcome | Should -Be 'WouldApply'
            $fake.BrokerUsers.Count | Should -Be 0
        }

        Context 'with a NexusInfra that routes per node (node-routing, K51)' {
            BeforeEach {
                $session.Features = @('agent-link', 'node-routing')
                $narrow = & $module { Get-NexusBrokerPermission -NodeName 'node-web01' -NodeRouting }
                $agentHost = $fake.Hosts['10.0.0.5']
            }

            AfterEach {
                $session.Features = @('agent-link')
            }

            It 'gives the user only its own queue and keys, and lets the agent report under its own name' {
                $first = & $installUser
                $fake.Changes | Should -Contain 'broker delete queue nexusinfra.node-agent.node-web01'
                $fake.Changes.Clear()
                $second = & $installUser

                $first.Success | Should -BeTrue -Because $first.Error
                $rights = $fake.BrokerUsers['nexusfleet-node-web01'].Permission
                $rights.configure | Should -Be $narrow.Configure
                $rights.topicWrite | Should -Be $narrow.TopicWrite
                $rights.topicRead | Should -Be $narrow.TopicRead
                $agentHost.ReportKeys | Should -BeTrue
                $second.Changed | Should -BeFalse -Because (($second.Steps | Where-Object Outcome -NE 'AlreadyDone').Detail -join '; ')
                $fake.Changes | Should -BeNullOrEmpty
            }

            It 'narrows a user from before, and starts its agent again' {
                $session.Features = @('agent-link')
                $null = & $installUser
                $agentHost.ReportKeys | Should -BeFalse
                $session.Features = @('agent-link', 'node-routing')

                $result = & $installUser

                $result.Success | Should -BeTrue -Because $result.Error
                ($result.Steps | Where-Object Step -EQ 'AgentContainer').Outcome | Should -Be 'Applied'
                $fake.BrokerUsers['nexusfleet-node-web01'].Permission.topicRead | Should -Be $narrow.TopicRead
                $agentHost.ReportKeys | Should -BeTrue
            }

            It 'gives the old rights back when the new agent does not start, so the old one can connect' {
                $session.Features = @('agent-link')
                $null = & $installUser
                $session.Features = @('agent-link', 'node-routing')
                $fake.FailAt = 'AgentContainer'

                $result = & $installUser

                $result.Success | Should -BeFalse
                $rights = $fake.BrokerUsers['nexusfleet-node-web01'].Permission
                $rights.configure | Should -Be $wanted.Configure
                $rights.topicWrite | Should -BeNullOrEmpty
                $agentHost.Agent | Should -BeTrue
                $fake.Changes | Should -Not -Contain 'broker delete queue nexusinfra.node-agent.node-web01'
            }

            It 'leaves the agent''s keys alone without a broker user of its own' {
                $null = & $install

                $agentHost.ReportKeys | Should -BeFalse
            }
        }

        It 'fails the step with the Fix when the control plane cannot be reached, and touches nothing after it' {
            $fake.BrokerUnreachable = $true

            $result = & $installUser

            $result.Success | Should -BeFalse
            $result.Step | Should -Be 'BrokerUser'
            $result.Error | Should -Match 'Fix: check that this computer reaches cp.example.com'
            $fake.Hosts['10.0.0.5'].Agent | Should -BeFalse
        }
    }

    Context 'a token of its own for every agent (K50)' {
        BeforeEach {
            $fake.AgentTokens = $true
            $installWith = {
                param([bool]$PerNodeToken = $true, [switch]$Force, [switch]$PlanOnly)
                $tokenConfig = $config.Clone()
                $tokenConfig.Agent = $config.Agent.Clone()
                $tokenConfig.Agent.PerNodeToken = $PerNodeToken
                & $module {
                    param($HostInfo, $Config, $Session, $Secrets, $Force, $PlanOnly)
                    Invoke-NexusHostInstall -HostInfo $HostInfo -Config $Config -Session $Session -Secrets $Secrets -Force:$Force -PlanOnly:$PlanOnly
                } $hostInfo $tokenConfig $session (Get-FakeSecretSet) $Force $PlanOnly
            }
            $agentHost = $fake.Hosts['10.0.0.5']
        }

        It 'gives a fresh host its own token, and never the shared one; a second run changes nothing' {
            $first = & $installWith
            $fake.Changes.Clear()
            $second = & $installWith

            $first.Success | Should -BeTrue -Because $first.Error
            ($first.Steps | Where-Object Step -EQ 'AgentToken').Outcome | Should -Be 'Applied'
            $agentHost.OwnToken | Should -BeLike 'nxa_*'
            $agentHost.OwnToken | Should -Be $fake.Nodes['node-web01'].agentTokenValue
            $agentHost.InternalToken | Should -Be $agentHost.OwnToken -Because 'the shared token must not be on the host'
            $second.Changed | Should -BeFalse
            $fake.Changes | Should -BeNullOrEmpty
        }

        It 'moves an agent with the shared token to its own token' {
            $null = & $installWith -PerNodeToken $false
            $agentHost.InternalToken | Should -Be 'internal-T0ken'

            $result = & $installWith

            $result.Success | Should -BeTrue -Because $result.Error
            ($result.Steps | Where-Object Step -EQ 'AgentContainer').Detail | Should -Be 'the token of the agent changes'
            $agentHost.OwnToken | Should -BeLike 'nxa_*'
        }

        It 'goes back to the shared token when Agent.PerNodeToken is switched off' {
            $null = & $installWith

            $result = & $installWith -PerNodeToken $false

            $result.Success | Should -BeTrue -Because $result.Error
            $fake.Changes | Should -Contain 'DELETE /nodes/node-web01/agent-token'
            $agentHost.InternalToken | Should -Be 'internal-T0ken'
            $agentHost.OwnToken | Should -BeNullOrEmpty
        }

        It 'brings the old agent back under the shared token when a later step fails' {
            $null = & $installWith -PerNodeToken $false
            $fake.FailAt = 'AgentContainer'

            $result = & $installWith

            $result.Success | Should -BeFalse
            $fake.Nodes['node-web01'].agentTokenValue | Should -BeNullOrEmpty
            $agentHost.Agent | Should -BeTrue
            $agentHost.InternalToken | Should -Be 'internal-T0ken'
        }

        It 'keeps a token that works with -Force, and replaces one that does not' {
            $null = & $installWith
            $token = $agentHost.OwnToken

            $null = & $installWith -Force
            $agentHost.OwnToken | Should -Be $token

            # Someone made a new token in NexusInfra: the agent still has the old one.
            $fake.Nodes['node-web01'].agentTokenValue = 'nxa_other'
            $repaired = & $installWith -Force
            $repaired.Success | Should -BeTrue -Because $repaired.Error
            $agentHost.OwnToken | Should -Not -Be $token
            $agentHost.OwnToken | Should -Be $fake.Nodes['node-web01'].agentTokenValue
        }

        It 'gives a machine that was made again a new token' {
            $null = & $installWith
            $agentHost.Agent = $false

            $result = & $installWith

            $result.Success | Should -BeTrue -Because $result.Error
            $agentHost.OwnToken | Should -Be $fake.Nodes['node-web01'].agentTokenValue
        }

        It 'plans the token without making one (-WhatIf)' {
            $null = & $installWith -PerNodeToken $false
            $fake.Changes.Clear()

            $result = & $installWith -PlanOnly

            ($result.Steps | Where-Object Step -EQ 'AgentToken').Outcome | Should -Be 'WouldApply'
            ($result.Steps | Where-Object Step -EQ 'AgentToken').Detail | Should -Be 'the agent has no token of its own'
            $fake.Changes | Should -BeNullOrEmpty
        }

        It 'says what to do when NexusInfra has no SECRETS_KEY to keep the token with' {
            $fake.FailAt = 'AgentToken'

            $result = & $installWith

            $result.Step | Should -Be 'AgentToken'
            $result.Error | Should -Match 'Fix: set SECRETS_KEY.*Agent.PerNodeToken'
        }

        It 'uses the shared token with a NexusInfra that has no token per node (0.4)' {
            $fake.AgentTokens = $false

            $result = & $installWith

            $result.Success | Should -BeTrue -Because $result.Error
            ($result.Steps | Where-Object Step -EQ 'AgentToken').Outcome | Should -Be 'AlreadyDone'
            $agentHost.InternalToken | Should -Be 'internal-T0ken'
            $fake.Changes | Should -Not -Contain 'POST /nodes/node-web01/agent-token'
        }
    }

    Context 'TLS to the agent proxy (K34)' {
        BeforeAll {
            $savedUserFolder = $env:NEXUSFLEET_HOME
            $env:NEXUSFLEET_HOME = Join-Path -Path $TestDrive -ChildPath 'tls-home'
            $null = & $module { Get-NexusCertificateAuthority -Create }
            $tlsConfig = & $module { Get-NexusConfig }
            $tlsConfig.Health.VerifyTimeoutSeconds = 6
            $tlsConfig.Health.PollIntervalSeconds = 2
            $tlsConfig.Agent.Proxy.Enabled = $true
            $tlsConfig.Agent.Proxy.AllowFrom = @('10.0.0.2')
            $tlsConfig.Agent.Proxy.Tls.Enabled = $true
            $tlsHost = Get-FakeHostInfo -Name 'node-web01' -Address '10.0.0.5'
            $tlsHost.AgentUrl = 'https://10.0.0.5:9101'
            $plainConfig = & $module { Get-NexusConfig }
            $plainConfig.Agent.Proxy.Enabled = $false
            $plainConfig.Health.VerifyTimeoutSeconds = 6
            $plainConfig.Health.PollIntervalSeconds = 2
            $plainConfig.Agent.Proxy.Enabled = $true
            $plainConfig.Agent.Proxy.AllowFrom = @('10.0.0.2')
            $plainHost = Get-FakeHostInfo -Name 'node-web01' -Address '10.0.0.5'
            $plainHost.AgentUrl = 'http://10.0.0.5:9101'
            $installWith = {
                param([hashtable]$Config, [pscustomobject]$HostInfo)
                & $module {
                    param($HostInfo, $Config, $Session, $Secrets)
                    Invoke-NexusHostInstall -HostInfo $HostInfo -Config $Config -Session $Session -Secrets $Secrets
                } $HostInfo $Config $session (Get-FakeSecretSet)
            }
            # The certificate the fake host has, as the CA would check it.
            $hostCertificate = {
                $pem = [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($fake.Hosts['10.0.0.5'].Proxy.Certificate))
                [System.Security.Cryptography.X509Certificates.X509Certificate2]::CreateFromPem($pem)
            }
        }

        AfterAll {
            $env:NEXUSFLEET_HOME = $savedUserFolder
        }

        BeforeEach {
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith {
                Invoke-FakeHostCommand -Fake $fake -HostName $HostName -Command $Command -Secret $Secret
            }
        }

        It 'on: the proxy serves a certificate for the agentUrl''s address, NexusInfra gets https; a second run changes nothing' {
            $first = & $installWith -Config $tlsConfig -HostInfo $tlsHost
            $second = & $installWith -Config $tlsConfig -HostInfo $tlsHost

            $first.Success | Should -BeTrue -Because $first.Error
            (& $hostCertificate).MatchesHostname('10.0.0.5', $false, $false) | Should -BeTrue
            $fake.Hosts['10.0.0.5'].Proxy.CertificateLabel | Should -Be (& $hostCertificate).GetCertHashString([System.Security.Cryptography.HashAlgorithmName]::SHA256).ToLowerInvariant()
            $fake.Nodes['node-web01'].agentUrl | Should -Be 'https://10.0.0.5:9101'
            $second.Changed | Should -BeFalse
        }

        It 'turning TLS on for a proxy without it makes the proxy and the agent again' {
            $null = & $installWith -Config $plainConfig -HostInfo $plainHost
            $fake.Changes.Clear()

            $result = & $installWith -Config $tlsConfig -HostInfo $tlsHost

            $result.Success | Should -BeTrue -Because $result.Error
            ($result.Steps | Where-Object Step -EQ 'AgentProxy').Outcome | Should -Be 'Applied'
            $fake.Hosts['10.0.0.5'].Proxy.Certificate | Should -Not -BeNullOrEmpty
        }

        It 'off again: the proxy is made without a certificate and NexusInfra gets http' {
            $null = & $installWith -Config $tlsConfig -HostInfo $tlsHost

            $result = & $installWith -Config $plainConfig -HostInfo $plainHost

            $result.Success | Should -BeTrue -Because $result.Error
            $fake.Hosts['10.0.0.5'].Proxy.Certificate | Should -BeNullOrEmpty
            $fake.Hosts['10.0.0.5'].ProxyPrevious | Should -BeNullOrEmpty
            $fake.Nodes['node-web01'].agentUrl | Should -Be 'http://10.0.0.5:9101'
        }

        It 'a failure after the proxy step brings back the certificate that was served before (K26)' {
            $null = & $installWith -Config $tlsConfig -HostInfo $tlsHost
            $before = $fake.Hosts['10.0.0.5'].Proxy.CertificateLabel
            $changed = & $module { Get-NexusConfig }
            $changed.Agent.Proxy.Enabled = $false
            $changed.Health.VerifyTimeoutSeconds = 6
            $changed.Health.PollIntervalSeconds = 2
            $changed.Agent.Proxy.Enabled = $true
            $changed.Agent.Proxy.AllowFrom = @('10.0.0.3')
            $changed.Agent.Proxy.Tls.Enabled = $true
            $fake.Unreachable.Add('node-web01')

            $result = & $installWith -Config $changed -HostInfo $tlsHost

            $result.Step | Should -Be 'AgentReachable'
            $fake.Hosts['10.0.0.5'].Proxy.CertificateLabel | Should -Be $before
        }
    }

    Context 'ssh settings' {
        It 'uses the host''s key file and the configured known_hosts file for every step' {
            $withKey = $hostInfo.PSObject.Copy()
            $withKey.KeyFile = 'C:/keys/fleet'
            $sshConfig = & $module { Get-NexusConfig }
            $sshConfig.Agent.Proxy.Enabled = $false
            $sshConfig.Ssh.KnownHostsFile = 'C:/keys/known_hosts'

            $null = & $module { param($HostInfo, $Config, $Session, $Secrets) Invoke-NexusHostInstall -HostInfo $HostInfo -Config $Config -Session $Session -Secrets $Secrets } $withKey $sshConfig $session (Get-FakeSecretSet)

            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -ParameterFilter { $KeyFile -ne 'C:/keys/fleet' -or $KnownHostsFile -ne 'C:/keys/known_hosts' } -Times 0 -Exactly
            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -ParameterFilter { $KeyFile -eq 'C:/keys/fleet' }
        }
    }

    Context 'a host that is not ready' {
        It 'touches nothing when the preflight fails, and names the check' {
            $preflightFails = 'Sudo'

            $result = & $install

            $result.Success | Should -BeFalse
            $result.Step | Should -Be 'Sudo'
            $result.Error | Should -Match '^preflight failed, nothing was changed'
            $result.Steps | Should -BeNullOrEmpty
            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -Times 0
            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusApi -Times 0
        }

        It 'turns an unreachable host during the steps into a failed result, never an exception' {
            $fake.Hosts.Remove('10.0.0.5')

            $result = & $install

            $result.Success | Should -BeFalse
            $result.Step | Should -Be 'Docker'
            $result.Error | Should -Match 'ssh to node-web01 \(10\.0\.0\.5\) failed'
        }

        It 'logs an unexpected error in the host''s log' {
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostPreflight -MockWith { throw 'boom' }
            $run = & $module { param($Root) Initialize-NexusRunContext -LogRoot $Root } $TestDrive

            $null = & $module { param($HostInfo, $Config, $Session, $Run) Invoke-NexusHostInstall -HostInfo $HostInfo -Config $Config -Session $Session -RunContext $Run } $hostInfo $config $session $run

            Get-Content -Path (Join-Path -Path $run.LogDirectory -ChildPath 'node-web01.log') -Raw | Should -Match 'ERROR.*step=Install.*failed unexpectedly: boom'
        }
        It 'turns an unexpected error into a failed result' {
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostPreflight -MockWith { throw 'boom' }

            $result = & $install

            $result.Success | Should -BeFalse
            $result.Step | Should -Be 'Install'
            $result.Error | Should -Match 'failed unexpectedly: boom'
        }
    }
}
