# The Portainer connector end to end, with the real steps, the real step runner and the real removal, against a fake
# host and a fake Portainer (FakePortainer.ps1): the three "Klaar als" criteria for one host on the second platform.
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks and mocks; the analyzer does not look across script blocks.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Test data: fake secrets, never real ones.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../../NexusFleet.psd1') -Force -PassThru
    . (Join-Path -Path $PSScriptRoot -ChildPath 'FakePortainer.ps1')
    $config = & $module { Get-NexusConfig -LocalPath (Join-Path -Path $TestDrive -ChildPath 'none.psd1') }
    $config.Platform = 'Portainer'
    $config.Portainer.VerifyTimeoutSeconds = 6
    $config.Portainer.PollIntervalSeconds = 2
    $session = Get-FakePortainerSession
    $hostInfo = Get-FakePortainerHostInfo -Name 'node-web01' -Address '10.0.0.5'
    $secrets = @{ AgentSecret = (ConvertTo-SecureString -String 'Agent-S3cret' -AsPlainText -Force) }

    $install = {
        param([switch]$PlanOnly, [switch]$Force)
        & $module {
            param($HostInfo, $Config, $Session, $Secrets, $PlanOnly, $Force)
            Invoke-NexusHostInstall -HostInfo $HostInfo -Config $Config -Session $Session -Secrets $Secrets -PlanOnly:$PlanOnly -Force:$Force
        } $hostInfo $config $session $secrets $PlanOnly $Force
    }
    $remove = {
        & $module {
            param($HostInfo, $Config, $Session)
            Invoke-NexusHostRemoval -HostInfo $HostInfo -Config $Config -Session $Session
        } $hostInfo $config $session
    }
}

AfterAll {
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'Installing a Portainer environment' {
    BeforeEach {
        $fake = Get-FakePortainer
        Add-FakePortainerHost -Fake $fake -Address '10.0.0.5'
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostPreflight -MockWith {
            [pscustomobject]@{ PSTypeName = 'NexusFleet.PreflightResult'; Host = $HostInfo.Name; Success = $true; Step = $null; Error = $null; Checks = @() }
        }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Invoke-FakePortainerHostCommand -Fake $fake -HostName $HostName -Command $Command }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith {
            Invoke-FakePortainerApi -Fake $fake -Method $Method -Path $Path -Body $PesterBoundParameters['Body'] -Form $PesterBoundParameters['Form']
        }
        Mock -ModuleName NexusFleet -CommandName Start-Sleep -MockWith { }
    }

    It 'runs Docker, the agent, the environment and the check, in that order, and ends with an environment that is up' {
        $result = & $install

        $result.Success | Should -BeTrue
        $result.Steps.Step | Should -Be @('Docker', 'PortainerAgent', 'RegisterEnvironment', 'VerifyEnvironmentUp')
        $result.Steps.Outcome | Should -Be @('Applied', 'Applied', 'Applied', 'Applied')
        $fake.Changes | Should -Be @('10.0.0.5 install docker', '10.0.0.5 start agent', 'POST /endpoints node-web01')
        $environment = $fake.Environments.Values | Select-Object -First 1
        $environment.URL | Should -Be 'tcp://10.0.0.5:9001'
        $environment.Status | Should -Be 1
    }

    It 'registers the address and port of the inventory''s agentUrl (K38): a host behind a port forward' {
        # The ssh address is not where Portainer reaches the agent: a forward on 203.0.113.7:19001 leads to it.
        $forwarded = Get-FakePortainerHostInfo -Name 'node-web01' -Address '10.0.0.5'
        $forwarded.AgentUrl = 'https://203.0.113.7:19001'
        $fake.Hosts['203.0.113.7'] = $fake.Hosts['10.0.0.5']

        $result = & $module {
            param($HostInfo, $Config, $Session, $Secrets)
            Invoke-NexusHostInstall -HostInfo $HostInfo -Config $Config -Session $Session -Secrets $Secrets
        } $forwarded $config $session $secrets

        $result.Success | Should -BeTrue -Because $result.Error
        ($fake.Environments.Values | Select-Object -First 1).URL | Should -Be 'tcp://203.0.113.7:19001'
    }

    It 'uses PortainerAgent.Port when the agentUrl names no port (K38): its scheme says nothing about the agent' {
        # https://203.0.113.7 would be port 443 by its scheme, but Portainer always calls the agent over TLS on the
        # agent's own port, so a URL without a port means the configured agent port, not 443 or 80.
        $forwarded = Get-FakePortainerHostInfo -Name 'node-web01' -Address '10.0.0.5'
        $forwarded.AgentUrl = 'https://203.0.113.7'
        $fake.Hosts['203.0.113.7'] = $fake.Hosts['10.0.0.5']

        $result = & $module {
            param($HostInfo, $Config, $Session, $Secrets)
            Invoke-NexusHostInstall -HostInfo $HostInfo -Config $Config -Session $Session -Secrets $Secrets
        } $forwarded $config $session $secrets

        $result.Success | Should -BeTrue -Because $result.Error
        ($fake.Environments.Values | Select-Object -First 1).URL | Should -Be 'tcp://203.0.113.7:9001'
    }

    It 'keeps a port the agentUrl names, also the scheme''s own (K38): https://<host>:443 is port 443' {
        $forwarded = Get-FakePortainerHostInfo -Name 'node-web01' -Address '10.0.0.5'
        $forwarded.AgentUrl = 'https://[2001:db8::7]:443'
        $fake.Hosts['[2001:db8::7]'] = $fake.Hosts['10.0.0.5']

        $result = & $module {
            param($HostInfo, $Config, $Session, $Secrets)
            Invoke-NexusHostInstall -HostInfo $HostInfo -Config $Config -Session $Session -Secrets $Secrets
        } $forwarded $config $session $secrets

        $result.Success | Should -BeTrue -Because $result.Error
        ($fake.Environments.Values | Select-Object -First 1).URL | Should -Be 'tcp://[2001:db8::7]:443'
    }

    It 'sends the API key in X-API-Key, never as a bearer token' {
        $null = & $install

        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $TokenHeader -ne 'X-API-Key' -or $Platform -ne 'Portainer' } -Times 0 -Exactly
    }

    It 'changes nothing on a second run' {
        $null = & $install
        $fake.Changes.Clear()

        $second = & $install

        $second.Success | Should -BeTrue
        $second.Changed | Should -BeFalse
        $second.Steps.Outcome | Should -Be @('AlreadyDone', 'AlreadyDone', 'AlreadyDone', 'AlreadyDone')
        $fake.Changes | Should -BeNullOrEmpty
    }

    It 'only plans with -WhatIf (PlanOnly) and changes nothing' {
        $plan = & $install -PlanOnly

        $plan.Steps.Outcome | Should -Be @('WouldApply', 'WouldApply', 'WouldApply', 'WouldApply')
        $fake.Changes | Should -BeNullOrEmpty
    }

    It 'waits for an agent that is still starting: Portainer answers 500 until it answers (found in the Portainer lab)' {
        $fake.Starting = 2

        $result = & $install

        $result.Success | Should -BeTrue -Because $result.Error
        $fake.Changes | Should -Be @('10.0.0.5 install docker', '10.0.0.5 start agent', 'POST /endpoints node-web01', 'POST /endpoints node-web01', 'POST /endpoints node-web01')
        Should -Invoke -ModuleName NexusFleet -CommandName Start-Sleep -Times 2 -Exactly -ParameterFilter { $Seconds -eq 2 }
    }

    It 'rolls back the agent when Portainer cannot reach it, and keeps no environment' {
        $fake.Unreachable.Add('10.0.0.5')

        $result = & $install

        $result.Success | Should -BeFalse
        $result.Step | Should -Be 'RegisterEnvironment'
        $result.Error | Should -Match 'Unable to get environment type'
        $fake.Hosts['10.0.0.5'].Agent | Should -BeFalse
        $fake.Environments.Count | Should -Be 0
    }

    It 'keeps the running agent when the new agent image cannot be pulled (as #279 for NexusInfra)' {
        $null = & $install
        $fake.Changes.Clear()
        $fake.FailAt = 'Pull'

        $result = & $install -Force

        $result.Success | Should -BeFalse
        $result.Step | Should -Be 'PortainerAgent'
        $result.Error | Should -Match 'pull the Portainer agent image'
        $fake.Hosts['10.0.0.5'].Agent | Should -BeTrue
        $fake.Hosts['10.0.0.5'].Previous | Should -BeFalse
        $fake.Changes | Should -BeNullOrEmpty
    }

    It 'deletes the environment it created when the check fails afterwards, and brings the old agent back' {
        $null = & $install
        $created = ($fake.Environments.Values | Select-Object -First 1).Id
        $fake.Environments.Remove($created)
        # The second run recreates the agent (-Force), registers again, and then Portainer cannot reach it.
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $Path -like '*/snapshot' } -MockWith {
            $fake.Environments.Values | ForEach-Object { $_.Status = 2 }
        }

        $result = & $install -Force

        $result.Success | Should -BeFalse
        $result.Step | Should -Be 'VerifyEnvironmentUp'
        $fake.Environments.Count | Should -Be 0
        $fake.Changes | Should -Contain '10.0.0.5 restore previous agent'
        $fake.Hosts['10.0.0.5'].Agent | Should -BeTrue
    }

    It 'gives an environment with another address the new one (PUT)' {
        $fake.Hosts['10.0.0.5'].Docker = $true
        $fake.Hosts['10.0.0.5'].Agent = $true
        $fake.Environments[7] = @{ Id = 7; Name = 'node-web01'; Type = 2; URL = 'tcp://10.0.0.99:9001'; GroupId = 1; Status = 1 }

        $result = & $install

        $result.Success | Should -BeTrue
        ($result.Steps | Where-Object Step -EQ 'RegisterEnvironment').Detail | Should -Match "URL is 'tcp://10.0.0.99:9001'"
        $fake.Changes | Should -Contain 'PUT /endpoints/7'
        $fake.Environments[7].URL | Should -Be 'tcp://10.0.0.5:9001'
    }

    It 'gives the environment its old address back when a later step fails' {
        $fake.Hosts['10.0.0.5'].Docker = $true
        $fake.Hosts['10.0.0.5'].Agent = $true
        $fake.Environments[7] = @{ Id = 7; Name = 'node-web01'; Type = 2; URL = 'tcp://10.0.0.99:9001'; GroupId = 1; Status = 2 }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $Path -like '*/snapshot' } -MockWith { $fake.Environments[7].Status = 2 }

        $result = & $install

        $result.Success | Should -BeFalse
        ($result.Steps | Where-Object Step -EQ 'RegisterEnvironment').Rollback | Should -Be 'Done'
        $fake.Environments[7].URL | Should -Be 'tcp://10.0.0.99:9001'
    }

    It 'refuses to take over an environment of another kind under the same name' {
        $fake.Hosts['10.0.0.5'].Docker = $true
        $fake.Hosts['10.0.0.5'].Agent = $true
        $fake.Environments[1] = @{ Id = 1; Name = 'node-web01'; Type = 1; URL = 'unix:///var/run/docker.sock'; GroupId = 1; Status = 1 }

        $result = & $install

        $result.Success | Should -BeFalse
        $result.Error | Should -Match 'not an agent environment'
        $fake.Environments[1].URL | Should -Be 'unix:///var/run/docker.sock'
    }

    It 'is removed again by Remove-NexusNode: the environment first, then the agent' {
        $null = & $install
        $fake.Changes.Clear()

        $removed = & $remove

        $removed.Success | Should -BeTrue
        $removed.Node | Should -Be 'Removed'
        $removed.Agent | Should -Be 'Removed'
        $fake.Changes[0] | Should -Match '^DELETE /endpoints/\d+$'
        $fake.Changes[1] | Should -Be '10.0.0.5 remove agent'
        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -ParameterFilter { $Command -match "'portainer_agent'" -and $Command -match '/etc/portainer/agent.env' }
    }

    It 'is what Install-NexusNode -AgentSecret does with Platform Portainer, the secret redacted from the logs' {
        $userHome = $env:NEXUSFLEET_HOME
        $env:NEXUSFLEET_HOME = Join-Path -Path $TestDrive -ChildPath 'home'
        try {
            Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith { $config }
            & $module { param($Session) $script:NexusSession = $Session } $session

            $result = $hostInfo | Install-NexusNode -ThrottleLimit 1 -AgentSecret $secrets.AgentSecret -Confirm:$false

            $result.Success | Should -BeTrue
            $result.Steps.Step | Should -Contain 'RegisterEnvironment'
            $logs = Get-ChildItem -Path $env:NEXUSFLEET_HOME -Recurse -Filter '*.log' | Get-Content -Raw
            "$logs" | Should -Not -Match 'Agent-S3cret'
        }
        finally {
            $env:NEXUSFLEET_HOME = $userHome
            & $module { $script:NexusSession = $null }
        }
    }
}
