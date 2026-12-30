# Invoke-NexusHostMaintenance against a small fake panel: the order of drain, stop, upgrade, undrain and start, and
# what is left behind when one of them fails. Install-NexusNode is mocked: the upgrade itself is the installation,
# which has its own tests.
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks and mocks; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force -PassThru
    . (Join-Path -Path $PSScriptRoot -ChildPath 'FakeFleet.ps1')
    $config = & $module { Get-NexusConfig }
    # The direct route without the proxy; the default (K54) is tested in tests/public/ProtectedByDefault.Tests.ps1.
    $config.Agent.Proxy.Enabled = $false
    $session = Get-FakeSession
    $hostInfo = Get-FakeHostInfo -Name 'node-web01' -Address '10.0.0.5'

    $maintain = {
        param([string]$Servers = 'Keep', [switch]$PlanOnly, [hashtable]$InstallParameter = @{})
        & $module {
            param($HostInfo, $Config, $Session, $Servers, $PlanOnly, $InstallParameter)
            Invoke-NexusHostMaintenance -HostInfo $HostInfo -Config $Config -Session $Session -Servers $Servers `
                -PlanOnly:$PlanOnly -InstallParameter $InstallParameter
        } $hostInfo $config $session $Servers $PlanOnly $InstallParameter
    }
}

AfterAll {
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'Invoke-NexusHostMaintenance' {
    BeforeEach {
        # The panel: one healthy node with two running servers and one stopped one. Calls lists every change, in order.
        $panel = @{
            Nodes       = @{ 'node-web01' = @{ id = 'node-web01'; health = 'healthy'; maintenance = $false } }
            Servers     = @(
                [pscustomobject]@{ PSTypeName = 'NexusFleet.Server'; Id = 'srv-1'; Name = 'survival'; Status = 'running'; Node = 'node-web01' }
                [pscustomobject]@{ PSTypeName = 'NexusFleet.Server'; Id = 'srv-2'; Name = 'creative'; Status = 'running'; Node = 'node-web01' }
                [pscustomobject]@{ PSTypeName = 'NexusFleet.Server'; Id = 'srv-3'; Name = 'old'; Status = 'stopped'; Node = 'node-web01' }
            )
            Calls       = [System.Collections.Generic.List[string]]::new()
            # Set by a test: what fails, and servers that never report stopped.
            InstallFail = $false
            StartFail   = $false
            PatchFail   = $null
            Stuck       = $false
            # What NexusInfra answers to a move, by target node: an error text, or 'timeout'. Nothing = it moves.
            MoveFail    = @{}
        }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith {
            if ($Method -eq 'GET' -and $Path -eq '/nodes') {
                return @($panel.Nodes.Values | ForEach-Object { [pscustomobject]$_ })
            }
            if ($Method -eq 'PATCH' -and $Path -match '^/nodes/([^/]+)/maintenance$') {
                $panel.Calls.Add("maintenance $($Body.maintenance)")
                if ($panel.PatchFail -eq $Body.maintenance) {
                    throw [System.InvalidOperationException]::new('NexusInfra is unreachable')
                }
                $panel.Nodes[$Matches[1]].maintenance = $Body.maintenance
                return
            }
            if ($Method -eq 'POST' -and $Path -match '^/deployments/([^/]+)/migrate$') {
                $panel.Calls.Add("move $($Matches[1]) to $($Body.nodeId)")
                $server = $panel.Servers | Where-Object Id -EQ $Matches[1]
                if ($server.Status -ne 'stopped') { throw 'stop the server first' }
                $panel.Migrating = 1
                if (-not $panel.MoveFail[$Body.nodeId]) { $server.Node = $Body.nodeId }
                $panel.LastTarget = $Body.nodeId
                return
            }
            if ($Method -eq 'GET' -and $Path -match '^/deployments/([^/]+)$') {
                $server = $panel.Servers | Where-Object Id -EQ $Matches[1]
                $failure = $panel.MoveFail[$panel.LastTarget]
                $busy = $failure -eq 'timeout' -or $panel.Migrating-- -gt 0
                $events = @(if ($failure) { [pscustomobject]@{ event = 'migration-failed'; message = $failure } })
                return [pscustomobject]@{ id = $server.Id; nodeId = $server.Node; migrating = $busy; events = $events }
            }
            throw "the fake panel does not know: $Method $Path"
        }
        Mock -ModuleName NexusFleet -CommandName Get-NexusServer -MockWith {
            @($panel.Servers | Where-Object { -not $Node -or $_.Node -eq $Node })
        }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusFleetAction -MockWith {
            $panel.Calls.Add("$Action $($Id -join ',')")
            foreach ($serverId in $Id) {
                $server = $panel.Servers | Where-Object Id -EQ $serverId
                $ok = -not ($Action -eq 'start' -and $panel.StartFail)
                if ($ok -and -not $panel.Stuck) {
                    $server.Status = if ($Action -eq 'stop') { 'stopped' } else { 'running' }
                }
                [pscustomobject]@{ Id = $serverId; Action = $Action; Success = $ok; Error = $(if (-not $ok) { 'node offline' }) }
            }
        }
        Mock -ModuleName NexusFleet -CommandName Install-NexusNode -MockWith {
            $panel.Calls.Add('install')
            [pscustomobject]@{
                PSTypeName = 'NexusFleet.InstallResult'; Host = $InputObject[0].Name; Success = -not $panel.InstallFail
                Step = $(if ($panel.InstallFail) { 'VerifyHealthy' }); Error = $(if ($panel.InstallFail) { 'did not become healthy within 60 s' })
            }
        }
        Mock -ModuleName NexusFleet -CommandName Start-Sleep -MockWith { }
    }

    Context 'servers kept running (Keep)' {
        It 'drains, upgrades with a forced installation, and undrains' {
            $result = & $maintain

            $result.PSObject.TypeNames | Should -Contain 'NexusFleet.MaintenanceResult'
            $result.Success | Should -BeTrue
            $result.Outcome | Should -Be 'Upgraded'
            $result.Step | Should -BeNullOrEmpty
            $result.Install.Success | Should -BeTrue
            $panel.Calls | Should -Be @('maintenance True', 'install', 'maintenance False')
            $panel.Nodes['node-web01'].maintenance | Should -BeFalse
        }

        It 'never stops a server' {
            $null = & $maintain

            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusFleetAction -Times 0 -Exactly
            @($panel.Servers | Where-Object Status -EQ 'running').Count | Should -Be 2
        }

        It 'upgrades one host, forced, and passes the secrets on' {
            $secrets = Get-FakeSecretSet
            $null = & $maintain -InstallParameter $secrets

            Should -Invoke -ModuleName NexusFleet -CommandName Install-NexusNode -Times 1 -Exactly -ParameterFilter {
                $Force -and $ThrottleLimit -eq 1 -and @($InputObject).Count -eq 1 -and
                $InputObject[0].Name -eq 'node-web01' -and $RabbitMqUrl -and $InternalApiToken
            }
        }
    }

    Context 'servers stopped (Stop)' {
        It 'stops only the running servers before the upgrade and starts them after the undrain' {
            $result = & $maintain -Servers Stop

            $result.Success | Should -BeTrue
            $result.Servers | Should -Be @('srv-1', 'srv-2')
            $result.Detail | Should -Match '2 server\(s\) stopped and started again'
            $panel.Calls | Should -Be @('maintenance True', 'stop srv-1,srv-2', 'install', 'maintenance False', 'start srv-1,srv-2')
            ($panel.Servers | Where-Object Id -EQ 'srv-3').Status | Should -Be 'stopped'
        }

        It 'does not upgrade when the servers do not stop in time, and leaves them listed' {
            $panel.Stuck = $true

            $result = & $maintain -Servers Stop

            $result.Success | Should -BeFalse
            $result.Outcome | Should -Be 'Failed'
            $result.Step | Should -Be 'StopServers'
            $result.Error | Should -Match 'did not stop within 120 s'
            $result.Error | Should -Match 'still stopped: srv-1, srv-2'
            $panel.Calls | Should -Not -Contain 'install'
            $panel.Calls[-1] | Should -Be 'maintenance False'
        }

        It 'reports servers that did not start again after a good upgrade' {
            $panel.StartFail = $true

            $result = & $maintain -Servers Stop

            $result.Success | Should -BeFalse
            $result.Step | Should -Be 'StartServers'
            $result.Error | Should -Match 'agent was upgraded, but server\(s\) did not start: srv-1 \(node offline\)'
            $panel.Nodes['node-web01'].maintenance | Should -BeFalse
        }
    }

    Context 'servers moved (Move, #188)' {
        BeforeEach {
            $panel.Nodes['node-web02'] = @{ id = 'node-web02'; health = 'healthy'; maintenance = $false }
            $panel.Nodes['node-web03'] = @{ id = 'node-web03'; health = 'healthy'; maintenance = $false }
            # node-web02 already has a server, so node-web03 is the first choice.
            $panel.Servers += [pscustomobject]@{ PSTypeName = 'NexusFleet.Server'; Id = 'srv-9'; Name = 'busy'; Status = 'running'; Node = 'node-web02' }
        }

        It 'moves the running servers one after the other, each started at once, and only then upgrades' {
            $result = & $maintain -Servers Move

            $result.Success | Should -BeTrue -Because $result.Error
            $result.Servers | Should -Be @('srv-1', 'srv-2')
            $result.Detail | Should -Match '2 server\(s\) moved to another node'
            # srv-2 goes to node-web02: after srv-1 both nodes have one server, and then the name decides.
            $panel.Calls | Should -Be @('maintenance True', 'stop srv-1', 'move srv-1 to node-web03', 'start srv-1',
                'stop srv-2', 'move srv-2 to node-web02', 'start srv-2', 'install', 'maintenance False')
        }

        It 'leaves a stopped server where it is' {
            $null = & $maintain -Servers Move

            ($panel.Servers | Where-Object Id -EQ 'srv-3').Node | Should -Be 'node-web01'
        }

        It 'tries the next node when the first one refuses' {
            $panel.MoveFail['node-web03'] = 'port 25565 is taken'

            $result = & $maintain -Servers Move

            $result.Success | Should -BeTrue -Because $result.Error
            ($panel.Servers | Where-Object Id -EQ 'srv-1').Node | Should -Be 'node-web02'
        }

        It 'starts a server that no node takes again on its own node, and does not upgrade' {
            $panel.MoveFail['node-web02'] = 'it has databases'
            $panel.MoveFail['node-web03'] = 'it has databases'

            $result = & $maintain -Servers Move

            $result.Success | Should -BeFalse
            $result.Step | Should -Be 'MoveServers'
            $result.Error | Should -Match 'survival could not move.*node-web03: the move failed: it has databases.*node-web02'
            $result.Error | Should -Not -Match 'still stopped'
            $panel.Calls | Should -Not -Contain 'install'
            # First out of maintenance: NexusInfra refuses to start a server on a node in maintenance.
            $panel.Calls[-2..-1] | Should -Be @('maintenance False', 'start srv-1')
        }

        It 'does not try another node, and does not start the server, when the copy takes too long' {
            $panel.MoveFail['node-web03'] = 'timeout'
            $slow = $config.Clone()
            $slow.Maintenance = $config.Maintenance.Clone()
            $slow.Maintenance.MoveTimeoutSeconds = 0

            $result = & $module {
                param($HostInfo, $Config, $Session)
                Invoke-NexusHostMaintenance -HostInfo $HostInfo -Config $Config -Session $Session -Servers Move
            } $hostInfo $slow $session

            $result.Success | Should -BeFalse
            $result.Error | Should -Match 'may still be copying.*still stopped: srv-1'
            @($panel.Calls -like 'move *') | Should -HaveCount 1
            $panel.Calls | Should -Not -Contain 'start srv-1'
        }

        It 'says which server did not start on its new node' {
            $panel.StartFail = $true

            $result = & $maintain -Servers Move

            $result.Step | Should -Be 'StartMoved'
            $result.Error | Should -Match 'survival was moved to node-web03, but did not start there: node offline'
            $panel.Calls | Should -Not -Contain 'install'
        }

        It 'changes nothing when there is no other node to move to' {
            $panel.Nodes['node-web02'].maintenance = $true
            $panel.Nodes['node-web03'].health = 'offline'

            $result = & $maintain -Servers Move

            $result.Success | Should -BeFalse
            $result.Error | Should -Match 'no other healthy node'
            $panel.Calls | Should -BeNullOrEmpty
        }

        It 'plans the move without changing anything' {
            $result = & $maintain -Servers Move -PlanOnly

            $result.Outcome | Should -Be 'Planned'
            $result.Servers | Should -Be @('srv-1', 'srv-2')
            $result.Detail | Should -Match 'would drain, move 2 server\(s\) to another node, upgrade'
            $result.Detail | Should -Not -Match 'start the server'
            $panel.Calls | Should -BeNullOrEmpty
        }
    }

    Context 'a failed upgrade' {
        It 'names the installation step, takes the node out of maintenance, and keeps stopped servers stopped' {
            $panel.InstallFail = $true

            $result = & $maintain -Servers Stop

            $result.Success | Should -BeFalse
            $result.Step | Should -Be 'Upgrade (VerifyHealthy)'
            $result.Error | Should -Match 'the agent upgrade failed: did not become healthy'
            $result.Error | Should -Match 'still stopped: srv-1, srv-2'
            $panel.Calls | Should -Be @('maintenance True', 'stop srv-1,srv-2', 'install', 'maintenance False')
        }

        It 'says so when the node cannot be taken out of maintenance again' {
            $panel.InstallFail = $true
            $panel.PatchFail = $false

            $result = & $maintain

            $result.Success | Should -BeFalse
            $result.Error | Should -Match 'still in maintenance: take it out in the panel'
        }

        It 'changes nothing when the node cannot be drained' {
            $panel.PatchFail = $true

            $result = & $maintain -Servers Stop

            $result.Success | Should -BeFalse
            $result.Step | Should -Be 'Drain'
            $panel.Calls | Should -Be @('maintenance True')
        }
    }

    Context 'nodes it leaves alone' {
        It 'skips a node that was already in maintenance' {
            $panel.Nodes['node-web01'].maintenance = $true

            $result = & $maintain -Servers Stop

            $result.Success | Should -BeTrue
            $result.Outcome | Should -Be 'Skipped'
            $result.Detail | Should -Match 'already in maintenance'
            $panel.Calls | Should -BeNullOrEmpty
            $panel.Nodes['node-web01'].maintenance | Should -BeTrue
        }

        It 'fails for a host that is not a node yet' {
            $panel.Nodes.Clear()

            $result = & $maintain

            $result.Success | Should -BeFalse
            $result.Step | Should -Be 'Node'
            $result.Error | Should -Match 'not a node in NexusInfra.*Install-NexusNode'
            $panel.Calls | Should -BeNullOrEmpty
        }
    }

    Context 'a platform without a maintenance mode (Portainer, K39)' {
        BeforeEach {
            $portainer = $config.Clone()
            $portainer.Platform = 'Portainer'
            $environment = [pscustomobject]@{ PSTypeName = 'NexusFleet.PlatformNode'; Id = 7; Name = 'node-web01'; Health = 'healthy'; Maintenance = $null }
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusPlatformOperation -ParameterFilter { $Name -eq 'GetNodes' } -MockWith { $environment }
            $maintainPortainer = {
                param([string]$Servers = 'Keep', [switch]$PlanOnly)
                & $module {
                    param($HostInfo, $Config, $Session, $Servers, $PlanOnly)
                    Invoke-NexusHostMaintenance -HostInfo $HostInfo -Config $Config -Session $Session -Servers $Servers -PlanOnly:$PlanOnly
                } $hostInfo $portainer $session $Servers $PlanOnly
            }
        }

        It 'upgrades the agent without draining, since there is nothing to drain' {
            $result = & $maintainPortainer

            $result.Success | Should -BeTrue
            $result.Outcome | Should -Be 'Upgraded'
            $result.Detail | Should -BeLike '*agent upgraded to portainer/agent:*'
            $panel.Calls | Should -Be @('install')
            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusApi -Times 0 -Exactly
        }

        It 'still stops and starts the node''s servers around the upgrade with -Servers Stop' {
            $result = & $maintainPortainer -Servers Stop

            $result.Success | Should -BeTrue
            $panel.Calls | Should -Be @('stop srv-1,srv-2', 'install', 'start srv-1,srv-2')
        }

        It 'plans the upgrade with the platform''s own agent image, and says there is no maintenance mode' {
            $result = & $maintainPortainer -PlanOnly

            $result.Outcome | Should -Be 'Planned'
            $result.Detail | Should -BeLike "would upgrade the agent to $($portainer.PortainerAgent.Image), verify*Portainer has no maintenance mode*"
            $panel.Calls | Should -BeNullOrEmpty
        }

        It 'fails for a host that is not an environment, naming the platform' {
            $environment.Name = 'someone-else'

            $result = & $maintainPortainer

            $result.Success | Should -BeFalse
            $result.Step | Should -Be 'Node'
            $result.Error | Should -Match 'not a node in Portainer'
        }
    }

    Context 'the plan (-PlanOnly)' {
        It 'says what it would do, with the servers it would stop, and changes nothing' {
            $result = & $maintain -Servers Stop -PlanOnly

            $result.Success | Should -BeTrue
            $result.Outcome | Should -Be 'Planned'
            $result.Servers | Should -Be @('srv-1', 'srv-2')
            $result.Detail | Should -Match 'would drain, stop 2 server\(s\), upgrade the agent to .*node-agent'
            $panel.Calls | Should -BeNullOrEmpty
            Should -Invoke -ModuleName NexusFleet -CommandName Install-NexusNode -Times 0 -Exactly
        }

        It 'lists the servers with -WhatIf too, for <Servers> (#188)' -ForEach @(@{ Servers = 'Stop' }, @{ Servers = 'Move' }) {
            # -WhatIf is inherited by everything Update-NexusNode calls: the plan must not lose anything to it.
            $panel.Nodes['node-web02'] = @{ id = 'node-web02'; health = 'healthy'; maintenance = $false }
            $result = & $module {
                param($HostInfo, $Config, $Session, $Servers)
                $WhatIfPreference = $true
                Invoke-NexusHostMaintenance -HostInfo $HostInfo -Config $Config -Session $Session -Servers $Servers -PlanOnly
            } $hostInfo $config $session $Servers

            $result.Outcome | Should -Be 'Planned' -Because $result.Error
            $result.Servers | Should -Be @('srv-1', 'srv-2')
        }

        It 'plans an empty list for a node without running servers' {
            $panel.Servers = @()

            $result = & $maintain -Servers Stop -PlanOnly

            @($result.Servers).Count | Should -Be 0
        }

        It 'plans no servers when they are kept' {
            $result = & $maintain -PlanOnly

            $result.Servers | Should -BeNullOrEmpty
            $result.Detail | Should -Not -Match 'server'
            Should -Invoke -ModuleName NexusFleet -CommandName Get-NexusServer -Times 0 -Exactly
        }
    }
}

Describe 'Invoke-NexusHostMaintenance stopped with Ctrl+C (#328)' {
    It 'takes the node out of maintenance again, and names the servers that are still stopped' {
        # Stop() on another PowerShell is what Ctrl+C does. Mocks do not reach it, so the calls are replaced in its module.
        $calls = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
        $shell = [powershell]::Create()
        $null = $shell.AddScript({
                param($Manifest, $Calls, $HostInfo, $Session)
                $module = Import-Module -Name $Manifest -PassThru
                & $module {
                    param($Calls, $HostInfo, $Session)
                    $script:calls = $Calls
                    function script:Invoke-NexusPlatformOperation {
                        param($Name, $Config, $Context)
                        $null = $Config
                        if ($Name -eq 'GetNodes') { return [pscustomobject]@{ Id = 'node-web01'; Name = 'node-web01'; Maintenance = $false } }
                        $script:calls.Enqueue("$Name $($Context.Maintenance)")
                    }
                    function script:Get-NexusServer { if (@($script:calls) -notcontains 'stop') { [pscustomobject]@{ Id = 'srv-1'; Status = 'running' } } }
                    function script:Invoke-NexusFleetAction {
                        param($Action)
                        $script:calls.Enqueue($Action)
                        [pscustomobject]@{ Id = 'srv-1'; Success = $true }
                    }
                    function script:Install-NexusNode { $script:calls.Enqueue('install'); Start-Sleep -Seconds 60 }
                    Invoke-NexusHostMaintenance -HostInfo $HostInfo -Config (Get-NexusConfig) -Session $Session -Servers Stop
                } $Calls $HostInfo $Session
            }).AddArgument((Resolve-Path -Path (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1')).ProviderPath).
        AddArgument($calls).AddArgument((Get-FakeHostInfo -Name 'node-web01' -Address '10.0.0.5')).AddArgument((Get-FakeSession))
        try {
            $null = $shell.BeginInvoke()
            for ($i = 0; $i -lt 300 -and @($calls) -notcontains 'install'; $i++) { Start-Sleep -Milliseconds 100 }
            @($calls) -contains 'install' | Should -BeTrue -Because 'the upgrade must have started'
            $shell.Stop()

            @($calls)[-1] | Should -Be 'SetMaintenance False'
            "$($shell.Streams.Warning)" | Should -Match 'node-web01.*srv-1'
        }
        finally {
            $shell.Dispose()
        }
    }
}
