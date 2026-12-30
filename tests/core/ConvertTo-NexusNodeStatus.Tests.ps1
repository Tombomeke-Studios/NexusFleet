[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/core/ConvertTo-NexusNodeStatus.ps1')
    $hostInfo = [pscustomobject]@{ Name = 'node-web01'; Address = '10.0.0.5'; Location = 'home'; AgentUrl = 'http://10.0.0.5:9100' }
    # A node as a connector's GetNodes gives it (NexusFleet.PlatformNode); NexusInfra's own fields are its business.
    $node = [pscustomobject]@{
        PSTypeName = 'NexusFleet.PlatformNode'; Id = 'node-web01'; Name = 'node-web01'; Location = 'home'; Health = 'healthy'
        LastSeen = [datetime]::new(2026, 11, 4, 7, 35, 0, [System.DateTimeKind]::Utc); Maintenance = $false
        Connection = 'direct'; Linked = $null; AgentUrl = 'http://10.0.0.5:9100'; CpuPercent = 12.5; RamUsedMb = 900; RamTotalMb = 4000
        Problem = @(); Raw = $null
    }
    $outboundHost = $hostInfo.PSObject.Copy()
    $outboundHost | Add-Member -NotePropertyName Reach -NotePropertyValue 'outbound'
    $seen = [pscustomobject]@{
        Host = 'node-web01'; Reachable = $true; Error = $null; UptimeSeconds = 3600; DiskFreeMB = 20000
        Docker = 'Docker version 27.3.1'; AgentState = 'running'; AgentRestarts = 0
    }
}

Describe 'ConvertTo-NexusNodeStatus' {
    It 'is Ok when NexusInfra says healthy and the host runs the agent' {
        $status = ConvertTo-NexusNodeStatus -Platform 'NexusInfra' -Name 'node-web01' -Node $node -HostInfo $hostInfo -HostStatus $seen

        $status.PSObject.TypeNames | Should -Contain 'NexusFleet.NodeStatus'
        $status.Ok | Should -BeTrue
        $status.Problem | Should -BeNullOrEmpty
        $status.Health | Should -Be 'healthy'
        $status.Registered | Should -BeTrue
        $status.InInventory | Should -BeTrue
        $status.AgentState | Should -Be 'running'
        $status.CpuPercent | Should -Be 12.5
        $status.LastHeartbeat | Should -Be ([datetime]::new(2026, 11, 4, 7, 35, 0, [System.DateTimeKind]::Utc))
    }

    It 'shows a node that was never seen without a time' {
        $never = $node.PSObject.Copy()
        $never.LastSeen = $null
        $never.Health = 'offline'

        $status = ConvertTo-NexusNodeStatus -Platform 'NexusInfra' -Name 'node-web01' -Node $never

        $status.LastHeartbeat | Should -BeNullOrEmpty
        $status.Problem | Should -Be 'NexusInfra reports it offline'
    }

    It 'names the platform in its problems' {
        $offline = $node.PSObject.Copy()
        $offline.Health = 'offline'

        (ConvertTo-NexusNodeStatus -Platform 'Portainer' -Name 'node-web01' -Node $offline).Problem | Should -Be 'Portainer reports it offline'
        (ConvertTo-NexusNodeStatus -Platform 'Portainer' -Name 'node-web01').Problem | Should -Be 'not registered in Portainer'
    }

    It 'adds the problems the connector found itself' {
        $linkDown = $node.PSObject.Copy()
        $linkDown.Problem = @('its agent link is down', 'something else')

        (ConvertTo-NexusNodeStatus -Platform 'NexusInfra' -Name 'node-web01' -Node $linkDown).Problem | Should -Be 'its agent link is down; something else'
    }

    It 'names every problem: <Why>' -ForEach @(
        @{ Why = 'not registered'; NodeChange = 'none'; SeenChange = @{}; Expected = 'not registered in NexusInfra' }
        @{ Why = 'degraded'; NodeChange = 'degraded'; SeenChange = @{}; Expected = 'NexusInfra reports it degraded' }
        @{ Why = 'host unreachable'; NodeChange = ''; SeenChange = @{ Reachable = $false; Error = 'cannot reach 10.0.0.5:22 over ssh: timed out' }; Expected = 'cannot reach 10.0.0.5:22 over ssh: timed out' }
        @{ Why = 'agent stopped'; NodeChange = ''; SeenChange = @{ AgentState = 'exited' }; Expected = 'the agent container is exited' }
        @{ Why = 'no sudo to look'; NodeChange = ''; SeenChange = @{ AgentState = 'unknown' }; Expected = 'the agent container could not be looked at: the ssh user may not use sudo without a password' }
        @{ Why = 'agent missing'; NodeChange = ''; SeenChange = @{ AgentState = 'missing' }; Expected = 'the agent container is missing' }
    ) {
        $thisNode = $node.PSObject.Copy()
        if ($NodeChange -eq 'none') { $thisNode = $null } elseif ($NodeChange) { $thisNode.Health = $NodeChange }
        $thisSeen = $seen.PSObject.Copy()
        foreach ($key in $SeenChange.Keys) { $thisSeen.$key = $SeenChange[$key] }

        $status = ConvertTo-NexusNodeStatus -Platform 'NexusInfra' -Name 'node-web01' -Node $thisNode -HostInfo $hostInfo -HostStatus $thisSeen

        $status.Ok | Should -BeFalse
        $status.Problem | Should -Be $Expected
    }

    It 'shows how NexusInfra reaches the node: direct by default, and for outbound whether the link is up' {
        $direct = ConvertTo-NexusNodeStatus -Platform 'NexusInfra' -Name 'node-web01' -Node $node -HostInfo $hostInfo -HostStatus $seen
        $direct.Connection | Should -Be 'direct'
        $direct.Linked | Should -BeNullOrEmpty

        $outbound = $node.PSObject.Copy()
        $outbound.Connection = 'outbound'
        $outbound.Linked = $true
        $linked = ConvertTo-NexusNodeStatus -Platform 'NexusInfra' -Name 'node-web01' -Node $outbound -HostInfo $outboundHost -HostStatus $seen
        $linked.Connection | Should -Be 'outbound'
        $linked.Linked | Should -BeTrue
        $linked.Ok | Should -BeTrue
    }

    It 'names a node that NexusInfra reaches another way than the inventory says (<Reach> vs <Connection>) (#117)' -ForEach @(
        @{ Reach = 'outbound'; Connection = 'direct' }
        @{ Reach = 'direct'; Connection = 'outbound' }
    ) {
        $inventoryHost = $hostInfo.PSObject.Copy()
        $inventoryHost | Add-Member -NotePropertyName Reach -NotePropertyValue $Reach
        $registered = $node.PSObject.Copy()
        $registered.Connection = $Connection

        $status = ConvertTo-NexusNodeStatus -Platform 'NexusInfra' -Name 'node-web01' -Node $registered -HostInfo $inventoryHost -HostStatus $seen

        $status.Ok | Should -BeFalse
        $status.Problem | Should -BeLike "*inventory says reach $Reach*NexusInfra has it as $Connection*Install-NexusNode*"
    }

    It 'is Ok when the inventory and NexusInfra agree on outbound' {
        $inventoryHost = $hostInfo.PSObject.Copy()
        $inventoryHost | Add-Member -NotePropertyName Reach -NotePropertyValue 'outbound'
        $registered = $node.PSObject.Copy()
        $registered.Connection = 'outbound'
        $registered.Linked = $true

        (ConvertTo-NexusNodeStatus -Platform 'NexusInfra' -Name 'node-web01' -Node $registered -HostInfo $inventoryHost -HostStatus $seen).Ok | Should -BeTrue
    }

    It 'lists several problems at once' {
        $offline = $node.PSObject.Copy()
        $offline.Health = 'offline'
        $stopped = $seen.PSObject.Copy()
        $stopped.AgentState = 'exited'

        (ConvertTo-NexusNodeStatus -Platform 'NexusInfra' -Name 'node-web01' -Node $offline -HostInfo $hostInfo -HostStatus $stopped).Problem |
            Should -Be 'NexusInfra reports it offline; the agent container is exited'
    }

    It 'does not count maintenance as a problem' {
        $drained = $node.PSObject.Copy()
        $drained.Maintenance = $true

        $status = ConvertTo-NexusNodeStatus -Platform 'NexusInfra' -Name 'node-web01' -Node $drained

        $status.Ok | Should -BeTrue
        $status.Maintenance | Should -BeTrue
    }

    It 'shows a node NexusInfra knows but the inventory does not, without host data' {
        $status = ConvertTo-NexusNodeStatus -Platform 'NexusInfra' -Name 'node-web01' -Node $node

        $status.InInventory | Should -BeFalse
        $status.Reachable | Should -BeNullOrEmpty
        $status.Location | Should -Be 'home'
    }

    It 'does not compare the reach when the platform names no connection' {
        $inventoryHost = $hostInfo.PSObject.Copy()
        $inventoryHost | Add-Member -NotePropertyName Reach -NotePropertyValue 'outbound'
        $silent = $node.PSObject.Copy()
        $silent.Connection = $null

        $status = ConvertTo-NexusNodeStatus -Platform 'Portainer' -Name 'node-web01' -Node $silent -HostInfo $inventoryHost -HostStatus $seen

        $status.Ok | Should -BeTrue
        $status.Connection | Should -Be 'outbound'
    }

    It 'reports health unknown and registration unknown when NexusInfra could not be asked' {
        $status = ConvertTo-NexusNodeStatus -Platform 'NexusInfra' -Name 'node-web01' -HostInfo $hostInfo -HostStatus $seen -PanelError 'NexusInfra is unreachable'

        $status.Health | Should -Be 'unknown'
        $status.Registered | Should -BeNullOrEmpty
        $status.Problem | Should -Be 'NexusInfra could not be asked: NexusInfra is unreachable'
        $status.AgentState | Should -Be 'running'
    }
}
