# Integration test: the Portainer connector against a real Portainer CE (#270), in the Portainer lab
# (./lab/portainer-lab/Start-PortainerLab.ps1: Portainer CE 2.45.5 and two fresh Ubuntu hosts in Docker).
# With Platform = 'Portainer' it runs what a user runs:
#   Connect-NexusFleet, Install-NexusNode (the three "Klaar als" criteria: healthy, a second run changes nothing, one
#   failing host does not stop the others), Get-NexusFleetStatus, Sync-NexusFleet, Get-NexusServer and
#   Invoke-NexusFleetAction on a container, and Remove-NexusNode.
# Everything is real: ssh, the parallel runspaces, apt, docker, the Portainer agent, Portainer's API.
# It starts by undoing an earlier run (agent, env file, Docker, environments), so it can be run again.
# Tagged Integration and Portainer: the suite Portainer runs it (./tools/Invoke-NexusTests.ps1 -Suite Portainer), the
# suite Integration (the node lab) leaves it out. Skipped when the lab is not running. Takes two to four minutes.
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll are used in It blocks and mocks; the analyzer does not look across script blocks.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Lab-only secrets, created by Start-PortainerLab.ps1 in the git-ignored .keys folder.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../../NexusFleet.psd1') -Force -PassThru
    $keys = Join-Path -Path $PSScriptRoot -ChildPath '../../../lab/portainer-lab/.keys'
    $labAvailable = (Test-Path -Path "$keys/api-key") -and (Test-Path -Path "$keys/inventory.lab.json") -and
    (Test-Connection -TargetName '127.0.0.1' -TcpPort 29000 -TimeoutSeconds 2 -Quiet)
    if (-not $labAvailable) {
        return
    }

    $config = & $module { param($Local) Get-NexusConfig -LocalPath $Local } "$keys/portainer.lab.psd1"
    $settings = @{}
    foreach ($line in Get-Content -Path "$keys/.env") {
        $key, $value = $line -split '=', 2
        $settings[$key] = $value
    }
    $apiKey = ConvertTo-SecureString -String (Get-Content -Path "$keys/api-key" -Raw).Trim() -AsPlainText -Force
    $agentSecret = ConvertTo-SecureString -String $settings.AGENT_SECRET -AsPlainText -Force

    $labHosts = @(Import-NexusInventory -Path "$keys/inventory.lab.json")
    # A third host on a closed port: it must fail on its own.
    $broken = $labHosts[0].PSObject.Copy()
    $broken.Name = 'portainer-lab-broken'
    $broken.Port = 2249
    $allHosts = $labHosts + $broken

    # Portainer's API, straight, to look at what the cmdlets did.
    $api = @{ BaseUrl = $config.Api.BaseUrl; Token = $apiKey }
    $getEnvironments = { @(& $module { param($Api, $Config) Invoke-NexusPortainerApi -Api $Api -Config $Config -Method GET -Path '/endpoints?excludeSnapshots=true' } $api $config) }
    # One command on a lab host over ssh.
    $onHost = {
        param($HostInfo, [string]$Command)
        $ssh = @{ HostName = $HostInfo.Address; Port = $HostInfo.Port; UserName = $HostInfo.User; KeyFile = $HostInfo.KeyFile; KnownHostsFile = $config.Ssh.KnownHostsFile }
        & $module { param($Ssh, $Command) Invoke-NexusHostCommand @Ssh -Command $Command } $ssh $Command
    }
    # A small container for the server cmdlets, pinned by digest like every lab image.
    $appImage = 'busybox:1.37@sha256:a7dbc319b1438115a207e11930dc4bb3e643dcb3ec0bdd694bb36cd8fad289ec'
}

AfterAll {
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'The Portainer connector against the Portainer lab' -Tag 'Integration', 'Portainer' {
    BeforeAll {
        if (-not $labAvailable) {
            return
        }
        Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith { $config }

        # Undo an earlier run: no environments, and the hosts fresh again (the Docker image cache stays).
        foreach ($hostInfo in $labHosts) {
            $null = & $onHost $hostInfo ('sudo -n docker rm -f portainer_agent portainer_agent-previous nexusfleet-lab-app >/dev/null 2>&1; ' +
                'sudo -n rm -f /etc/portainer/agent.env /etc/portainer/agent.env.previous; ' +
                'sudo -n env DEBIAN_FRONTEND=noninteractive apt-get remove -y -q docker.io >/dev/null 2>&1; true')
        }
        foreach ($environment in & $getEnvironments | Where-Object Name -In $allHosts.Name) {
            $null = & $module { param($Api, $Config, $Id) Invoke-NexusPortainerApi -Api $Api -Config $Config -Method DELETE -Path "/endpoints/$Id" } $api $config $environment.Id
        }

        $connection = Connect-NexusFleet -Platform Portainer -Token $apiKey
        $plan = @($allHosts | Install-NexusNode -WhatIf -ThrottleLimit 3)
        $environmentsAfterPlan = & $getEnvironments
        $first = @($allHosts | Install-NexusNode -ThrottleLimit 3 -AgentSecret $agentSecret)
        $environmentsAfterFirst = & $getEnvironments
        $second = @($labHosts | Install-NexusNode -ThrottleLimit 3 -AgentSecret $agentSecret)
        $status = @($labHosts | Get-NexusFleetStatus -ThrottleLimit 3)
        $sync = @($labHosts | Sync-NexusFleet -WhatIf -ThrottleLimit 3)

        # The server cmdlets, on a container that runs on the first host.
        $null = & $onHost $labHosts[0] "sudo -n docker run -d --name nexusfleet-lab-app $appImage sleep 86400 >/dev/null"
        $servers = @(Get-NexusServer -Node $labHosts[0].Name)
        $app = $servers | Where-Object Name -EQ 'nexusfleet-lab-app'
        $stopped = @($app | Invoke-NexusFleetAction -Action stop -Confirm:$false)
        $afterStop = Get-NexusServer -Name 'nexusfleet-lab-app'
        $stoppedAgain = @($app | Invoke-NexusFleetAction -Action stop -Confirm:$false)
        $started = @($app | Invoke-NexusFleetAction -Action start -Confirm:$false)
        $afterStart = Get-NexusServer -Name 'nexusfleet-lab-app'

        # Removal of the second host: the environment goes, then the agent.
        $removed = @($labHosts[1] | Remove-NexusNode -Confirm:$false)
        $environmentsAtEnd = & $getEnvironments
        $agentAfterRemoval = (& $onHost $labHosts[1] 'sudo -n docker inspect portainer_agent >/dev/null 2>&1 && echo agent=yes || echo agent=no; sudo -n test -f /etc/portainer/agent.env && echo env=yes || echo env=no').StdOut
    }

    BeforeEach {
        if (-not $labAvailable) {
            Set-ItResult -Skipped -Because 'the Portainer lab is not running (./lab/portainer-lab/Start-PortainerLab.ps1)'
        }
    }

    It 'Connect-NexusFleet accepts the API key of Portainer''s administrator' {
        $connection.Platform | Should -Be 'Portainer'
        $connection.User | Should -Be 'admin'
    }

    It '-WhatIf plans every step on the fresh hosts and changes nothing' {
        foreach ($name in $labHosts.Name) {
            $result = $plan | Where-Object Host -EQ $name
            $result.Success | Should -BeTrue -Because "$name should be planned: $($result.Error)"
            $result.Steps.Step | Should -Be @('Docker', 'PortainerAgent', 'RegisterEnvironment', 'VerifyEnvironmentUp')
            $result.Steps.Outcome | Should -Be @('WouldApply', 'WouldApply', 'WouldApply', 'WouldApply')
        }
        $environmentsAfterPlan.Name | Should -Not -Contain $labHosts[0].Name
    }

    It '1. one command turns the lab hosts into environments that Portainer reports up' {
        foreach ($hostInfo in $labHosts) {
            $result = $first | Where-Object Host -EQ $hostInfo.Name
            $result.Success | Should -BeTrue -Because "$($hostInfo.Name) should succeed: $($result.Error)"
            $result.Steps.Outcome | Should -Be @('Applied', 'Applied', 'Applied', 'Applied')
            $environment = $environmentsAfterFirst | Where-Object Name -EQ $hostInfo.Name
            $environment.Type | Should -Be 2
            $environment.Status | Should -Be 1
            # The address of the inventory's agentUrl (K38), not the ssh address 127.0.0.1.
            $environment.URL | Should -Be "tcp://$(([uri]$hostInfo.AgentUrl).Host):9001"
        }
    }

    It '2. a second run changes nothing' {
        $second.Changed | Should -Not -Contain $true
        $second.Success | Should -Not -Contain $false
        foreach ($result in $second) {
            $result.Steps.Outcome | Should -Be @('AlreadyDone', 'AlreadyDone', 'AlreadyDone', 'AlreadyDone')
        }
    }

    It '3. one failing host does not stop the others, and gets its own error' {
        $first | Should -HaveCount 3
        $failed = $first | Where-Object Host -EQ 'portainer-lab-broken'
        $failed.Success | Should -BeFalse
        $failed.Step | Should -Be 'Reachable'
        $failed.Changed | Should -BeFalse
        (& $getEnvironments).Name | Should -Not -Contain 'portainer-lab-broken'
    }

    It 'Get-NexusFleetStatus reports every host healthy, its agent running, without problems' {
        foreach ($name in $labHosts.Name) {
            $node = $status | Where-Object Name -EQ $name
            $node.Ok | Should -BeTrue -Because "$name should have no problem: $($node.Problem)"
            $node.Health | Should -Be 'healthy'
            $node.AgentState | Should -Be 'running'
        }
    }

    It 'Sync-NexusFleet finds no drift after the installation' {
        $sync | Should -HaveCount 2
        foreach ($result in $sync) {
            $result.InSync | Should -BeTrue -Because "$($result.Host): $($result.Differences -join '; ') $($result.Error)"
        }
    }

    It 'Get-NexusServer lists the containers of an environment, without the Portainer agent' {
        $app | Should -Not -BeNullOrEmpty
        $app.Status | Should -Be 'running'
        $app.Node | Should -Be $labHosts[0].Name
        $app.Id | Should -Match '^\d+:[0-9a-f]{12}$'
        $servers.Name | Should -Not -Contain 'portainer_agent'
    }

    It 'Invoke-NexusFleetAction stops and starts a container through Portainer; stopping a stopped one is a success' {
        $stopped.Success | Should -BeTrue -Because $stopped.Error
        $afterStop.Status | Should -Be 'exited'
        $stoppedAgain.Success | Should -BeTrue -Because $stoppedAgain.Error
        $started.Success | Should -BeTrue -Because $started.Error
        $afterStart.Status | Should -Be 'running'
    }

    It 'Remove-NexusNode removes the environment, then the agent and its env file' {
        $removed.Success | Should -BeTrue -Because $removed.Error
        $removed.Node | Should -Be 'Removed'
        $environmentsAtEnd.Name | Should -Not -Contain $labHosts[1].Name
        $environmentsAtEnd.Name | Should -Contain $labHosts[0].Name
        $agentAfterRemoval | Should -Match 'agent=no'
        $agentAfterRemoval | Should -Match 'env=no'
    }
}

# K40: Portainer's own HTTPS port, with the self-signed certificate Portainer made at its first start. Refused with a
# clear reason by default; accepted only with Api.SkipCertificateCheck, and then the cmdlets work over it.
Describe 'Connecting to Portainer''s self-signed HTTPS port, in the Portainer lab' -Tag 'Integration', 'Portainer' {
    BeforeAll {
        if (-not $labAvailable) {
            return
        }
        $https = $config.Clone()
        $https.Api = $config.Api.Clone()
        $https.Api.BaseUrl = 'https://127.0.0.1:29443/api'
        Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith { $https }

        $refused = $null
        try {
            $null = Connect-NexusFleet -Platform Portainer -Token $apiKey
        }
        catch {
            $refused = $_
        }

        $https.Api.SkipCertificateCheck = $true
        $connection = Connect-NexusFleet -Platform Portainer -Token $apiKey -WarningVariable warnings -WarningAction SilentlyContinue
        $nodes = @(Get-NexusFleetStatus -WarningAction SilentlyContinue)
    }

    BeforeEach {
        if (-not $labAvailable) {
            Set-ItResult -Skipped -Because 'the Portainer lab is not running (./lab/portainer-lab/Start-PortainerLab.ps1)'
        }
    }

    It 'refuses the self-signed certificate by default, and names the switch' {
        $refused | Should -Not -BeNullOrEmpty
        $refused.FullyQualifiedErrorId | Should -BeLike 'NexusApi.CertificateNotTrusted*'
        $refused.Exception.Message | Should -BeLike '*Api.SkipCertificateCheck*'
    }

    It 'connects with Api.SkipCertificateCheck, warns once, and the cmdlets after it work over HTTPS' {
        $connection.Platform | Should -Be 'Portainer'
        @($warnings | Where-Object { "$_" -like '*does not check the certificate*' }) | Should -HaveCount 1
        $nodes.Name | Should -Contain 'portainer-lab1'
    }
}
