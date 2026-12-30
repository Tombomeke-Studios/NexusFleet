# Integration test: Update-NexusNode against the node lab (./lab/node-lab/Start-NodeLab.ps1). Everything is real.
# It installs the lab hosts, then:
#   - a rolling run recreates every agent (a new container id), one node after the other, and leaves every node
#     healthy and out of maintenance,
#   - a node someone put in maintenance is skipped and stays in maintenance,
#   - a host that is not a node stops the run: the node after it is not touched,
#   - with -Servers Move a real server (New-NexusLabServer.ps1) goes to another node with its data and runs there (#188).
# Skipped when the lab is not running. Takes about three minutes.
# Run: Invoke-Pester -Path ./tests/public/Update-NexusNode.Integration.Tests.ps1 -TagFilter Integration -Output Detailed
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll are used in It blocks and mocks; the analyzer does not look across script blocks.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Lab-only secrets, created by Start-NodeLab.ps1 in the git-ignored .keys folder.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force -PassThru
    $keys = Join-Path -Path $PSScriptRoot -ChildPath '../../lab/node-lab/.keys'
    $labAvailable = (Test-Path -Path "$keys/api-token") -and (Test-Path -Path "$keys/inventory.lab.json") -and
    (Test-Connection -TargetName '127.0.0.1' -TcpPort 29400 -TimeoutSeconds 2 -Quiet)
    if (-not $labAvailable) {
        return
    }

    $config = & $module { param($Local) Get-NexusConfig -LocalPath $Local } "$keys/nexusinfra.lab.psd1"
    $settings = @{}
    foreach ($line in Get-Content -Path "$keys/.env") {
        $key, $value = $line -split '=', 2
        $settings[$key] = $value
    }
    $token = ConvertTo-SecureString -String (Get-Content -Path "$keys/api-token" -Raw) -AsPlainText -Force
    $rabbitMqUrl = ConvertTo-SecureString -String "amqp://$($settings.RABBITMQ_USER):$($settings.RABBITMQ_PASS)@172.29.50.10:5672" -AsPlainText -Force
    $internalToken = ConvertTo-SecureString -String $settings.INTERNAL_API_TOKEN -AsPlainText -Force
    $secrets = @{ RabbitMqUrl = $rabbitMqUrl; InternalApiToken = $internalToken }

    $labHosts = @(Import-NexusInventory -Path "$keys/inventory.lab.json")
    $api = @{ BaseUrl = $config.Api.BaseUrl; Token = $token }
    $getNodes = { @(& $module { param($Api) Invoke-NexusApi @Api -Method GET -Path '/nodes' } $api) }
    $setMaintenance = {
        param($Name, [bool]$On)
        $null = & $module { param($Api, $Name, $On) Invoke-NexusApi @Api -Method PATCH -Path "/nodes/$Name/maintenance" -Body @{ maintenance = $On } } $api $Name $On
    }
    # The id of the agent container on a host: a new id means the agent was recreated.
    $agentId = {
        param($HostInfo)
        $ssh = @{ HostName = $HostInfo.Address; Port = $HostInfo.Port; UserName = $HostInfo.User; KeyFile = $HostInfo.KeyFile; KnownHostsFile = $config.Ssh.KnownHostsFile }
        (& $module { param($Ssh) Invoke-NexusHostCommand @Ssh -Command "sudo -n docker inspect --format '{{.Id}}' nexusinfra-node-agent" } $ssh).StdOut.Trim()
    }
}

AfterAll {
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'Update-NexusNode against the node lab' -Tag 'Integration' {
    BeforeAll {
        if (-not $labAvailable) {
            return
        }
        Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith { $config }
        $null = Connect-NexusInfra -Token $token

        $installed = @($labHosts | Install-NexusNode -ThrottleLimit 3 @secrets)
        $before = @{}
        foreach ($hostInfo in $labHosts) { $before[$hostInfo.Name] = & $agentId $hostInfo }

        # 1. A rolling run over every lab node.
        $plan = @($labHosts | Update-NexusNode -WhatIf)
        $rolled = @($labHosts | Update-NexusNode -Confirm:$false @secrets)
        $nodesAfterRoll = & $getNodes
        $after = @{}
        foreach ($hostInfo in $labHosts) { $after[$hostInfo.Name] = & $agentId $hostInfo }

        # 2. A node someone drained on purpose.
        & $setMaintenance $labHosts[0].Name $true
        $skipped = @($labHosts[0] | Update-NexusNode -Confirm:$false @secrets)
        $drainedNode = (& $getNodes) | Where-Object id -EQ $labHosts[0].Name
        & $setMaintenance $labHosts[0].Name $false

        # 3. A host that is not a node, between two nodes: the run stops there.
        $broken = $labHosts[0].PSObject.Copy()
        $broken.Name = 'node-not-registered'
        $lastBefore = & $agentId $labHosts[1]
        $stopped = @($labHosts[0], $broken, $labHosts[1] | Update-NexusNode -Confirm:$false @secrets)
        $lastAfter = & $agentId $labHosts[1]

        # 4. A node with a real server on it, emptied before its upgrade. The helper then waits until the same server runs
        #    and its data directory can be read, which is on the new node by now.
        $newServer = Join-Path -Path $PSScriptRoot -ChildPath '../../lab/node-lab/New-NexusLabServer.ps1'
        $server = & $newServer -Node $labHosts[0].Name -Name 'move-it' -Token $token
        $movePlan = $labHosts[0] | Update-NexusNode -Servers Move -WhatIf
        $moved = $labHosts[0] | Update-NexusNode -Servers Move -Confirm:$false @secrets
        $movedServer = & $newServer -Node $labHosts[0].Name -Name 'move-it' -Token $token
    }

    AfterAll {
        if ($labAvailable) {
            & $newServer -Node $labHosts[0].Name -Name 'move-it' -Token $token -Remove
        }
    }

    BeforeEach {
        if (-not $labAvailable) {
            Set-ItResult -Skipped -Because 'the node lab is not running (./lab/node-lab/Start-NodeLab.ps1)'
        }
    }

    It 'starts from installed nodes' {
        $installed.Success | Should -Not -Contain $false -Because ($installed.Error -join '; ')
    }

    It '-WhatIf plans every node and recreates nothing' {
        $plan.Outcome | Should -Not -Contain 'Upgraded'
        @($plan | Where-Object Outcome -EQ 'Planned').Count | Should -Be $labHosts.Count
    }

    It 'recreates every agent, one node after the other' {
        foreach ($name in $labHosts.Name) {
            $result = $rolled | Where-Object Host -EQ $name
            $result.Outcome | Should -Be 'Upgraded' -Because "${name}: $($result.Error)"
            $after[$name] | Should -Not -BeNullOrEmpty
            $after[$name] | Should -Not -Be $before[$name] -Because "the agent of $name must be a new container"
        }
        $rolled.Host | Should -Be $labHosts.Name
    }

    It 'leaves every node healthy and out of maintenance' {
        foreach ($name in $labHosts.Name) {
            $node = $nodesAfterRoll | Where-Object id -EQ $name
            $node.health | Should -Be 'healthy'
            [bool]$node.maintenance | Should -BeFalse
        }
    }

    It 'skips a node that was already in maintenance, and leaves it there' {
        $skipped.Outcome | Should -Be 'Skipped'
        [bool]$drainedNode.maintenance | Should -BeTrue
    }

    It 'stops at a host that is not a node, before the node after it' {
        $stopped.Outcome | Should -Be @('Upgraded', 'Failed', 'NotRun')
        $stopped[1].Error | Should -Match 'not a node in NexusInfra'
        $lastAfter | Should -Be $lastBefore -Because 'the node after the failure must not be touched'
    }

    It '-Servers Move takes a running server to another node, where it runs with its data' {
        $server.Node | Should -Be $labHosts[0].Name
        $movePlan.Outcome | Should -Be 'Planned' -Because $movePlan.Error
        $movePlan.Servers | Should -Be @($server.Id)

        $moved.Outcome | Should -Be 'Upgraded' -Because $moved.Error
        $moved.Servers | Should -Be @($server.Id)
        $movedServer.Id | Should -Be $server.Id
        $movedServer.Status | Should -Be 'running'
        $movedServer.Node | Should -Not -Be $labHosts[0].Name
    }
}
