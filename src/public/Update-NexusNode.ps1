function Update-NexusNode {
    <#
    .SYNOPSIS
    Upgrades the agent on nodes one at a time, each in maintenance, and stops at the first node that fails.

    .DESCRIPTION
    Rolling maintenance: the nodes are done one after the other, in the order of the inventory, never at the same
    time. So at most one node is out of the pool at any moment, and a broken new agent version stops the run on the
    first node instead of breaking the whole fleet. Per node:

      1. Drain      the node goes into maintenance (PATCH /nodes/<name>/maintenance): NexusInfra places no new
                    servers on it. The servers it already runs keep running.
      2. Servers    with -Servers Stop: its running servers are stopped, and Update-NexusNode waits until they are.
      3. Upgrade    Install-NexusNode -Force for this host: the agent image of the config (Agent.Image) is pulled and
                    the agent container recreated, then the node must be healthy and reachable again.
      4. Undrain    the node comes out of maintenance, and the servers step 2 stopped are started again.

    The first node that fails stops the run: the nodes after it are not touched and get Outcome NotRun. The failed
    node is taken out of maintenance again (after a failed upgrade it is offline, and NexusInfra places nothing on a
    node that is not healthy); servers stopped for it stay stopped and are listed in its result.

    A node that is already in maintenance when the run starts is skipped (Outcome Skipped): someone drained it on
    purpose, and this run must not undo that.

    Recreating the agent does not stop the servers on the node: they are separate containers, and the new agent
    reports what runs when it starts. So the default (-Servers Keep) upgrades a fleet without stopping any server.

    -WhatIf is the dry run: per node the plan, with the servers -Servers Stop would stop; nothing changes and no
    secrets are needed. You are asked once per node (ConfirmImpact High); -Confirm:$false does not ask.

    .PARAMETER InputObject
    The nodes to upgrade: NexusFleet.Host objects from Import-NexusInventory, usually through the pipeline. They are
    done in this order.

    .PARAMETER Servers
    What happens to the servers on a node during its upgrade: Keep (they keep running) or Stop (stopped before the
    upgrade, started again after it). Default: Maintenance.Servers from the config (Keep).

    .PARAMETER RabbitMqUrl
    The broker URL for the new agent containers, as a SecureString. Default: the stored secret, as in
    Install-NexusNode.

    .PARAMETER InternalApiToken
    NexusInfra's INTERNAL_API_TOKEN for the new agent containers, as a SecureString. Default: the stored secret, as
    in Install-NexusNode.

    .PARAMETER AgentSecret
    Portainer's AGENT_SECRET for the new agent containers (Platform = 'Portainer', K28), as a SecureString. Default: the
    stored secret, as in Install-NexusNode.

    .EXAMPLE
    Import-NexusInventory ./config/inventory.json | Update-NexusNode -WhatIf

    Shows per node what would be done, and changes nothing.

    .EXAMPLE
    Import-NexusInventory ./config/inventory.json | Update-NexusNode -Confirm:$false

    Upgrades every node's agent to the image in the config, one node after the other, without asking. The servers
    keep running.

    .EXAMPLE
    Import-NexusInventory ./config/inventory.json | Where-Object Location -EQ 'home' | Update-NexusNode -Servers Stop

    Upgrades only the nodes at location home, stopping their servers during the upgrade, and asks per node.

    .INPUTS
    NexusFleet.Host
    The hosts from Import-NexusInventory.

    .OUTPUTS
    NexusFleet.MaintenanceResult
    Host, Success, Outcome (Upgraded, Skipped, Planned, Failed or NotRun), Step (where it failed), Detail (what
    happened, in words), Error, Servers (the ids of the servers it stopped, or would stop) and Install (the result of
    Install-NexusNode for that node).

    .NOTES
    Needs Connect-NexusInfra first (error NexusFleet.NotConnected otherwise), with a token that has the scopes write
    and admin. To upgrade to a new agent version, set Agent.Image in your config first; with the same image name
    (e.g. :community) the newest image under that name is pulled. With Platform = 'Portainer' (K39) the same rolling
    upgrade runs with PortainerAgent.Image, without steps 1 and 4: Portainer has no maintenance mode, and its other
    containers keep running while the agent is recreated. A platform whose connector cannot list its nodes gives
    NexusFleet.MaintenanceUnsupported.
    Logs: logs/<RunId>/ in the user folder, one run folder for every node, its Install-NexusNode included.

    .LINK
    https://github.com/Tombomeke-Studios/NexusFleet/blob/dev/docs/user-guide.md#update-nexusnode

    .LINK
    about_NexusFleet

    .LINK
    Install-NexusNode

    .LINK
    Get-NexusFleetStatus
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory, ValueFromPipeline)]
        [PSTypeName('NexusFleet.Host')]
        [pscustomobject[]]$InputObject,

        [ValidateSet('Keep', 'Stop')]
        [string]$Servers,

        [securestring]$RabbitMqUrl,

        [securestring]$InternalApiToken,

        [securestring]$AgentSecret
    )

    begin {
        $hosts = [System.Collections.Generic.List[object]]::new()
    }

    process {
        # Only collect here; the nodes are done in end, one after the other.
        foreach ($item in $InputObject) {
            $hosts.Add($item)
        }
    }

    end {
        $session = Get-NexusSession
        $config = Get-NexusConfig
        # Every node is looked up on the platform first (GetNodes). Draining needs SetMaintenance, but a platform
        # without it (Portainer, K39) is upgraded without draining.
        $connector = Get-NexusConnector -Name $config.Platform
        if (-not $connector.Operation.ContainsKey('GetNodes')) {
            $unsupported = [System.NotSupportedException]::new("Update-NexusNode needs the platform operation GetNodes, which the platform '$($config.Platform)' does not have.")
            $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new($unsupported, 'NexusFleet.MaintenanceUnsupported', 'NotImplemented', $config.Platform))
        }
        if (-not $Servers) {
            $Servers = $config.Maintenance.Servers
        }

        $run = Initialize-NexusRunContext -LogRoot $config.Log.Directory -KeepRuns $config.Log.KeepRuns -Secret ([System.Net.NetworkCredential]::new('', $session.Token).Password)
        Write-NexusLog -Context $run -Message "Rolling maintenance of $($hosts.Count) node(s), one at a time, servers: $Servers"
        # One run for the whole command (#245): Install-NexusNode, called below, logs into this run too.
        $callerRun = $script:NexusActiveRun
        $script:NexusActiveRun = $run
        try {
            # Asked here, per node: every node is done in this runspace, one after the other.
            $install = @{}
            if ($RabbitMqUrl) { $install.RabbitMqUrl = $RabbitMqUrl }
            if ($InternalApiToken) { $install.InternalApiToken = $InternalApiToken }
            if ($AgentSecret) { $install.AgentSecret = $AgentSecret }
            $failedNode = $null
            $image = (Get-NexusAgentConfig -Config $config).Image
            $question = if ($connector.Operation.ContainsKey('SetMaintenance')) {
                "Rolling maintenance: drain, upgrade the agent to $image, verify, undrain (servers: $Servers)"
            }
            else {
                "Rolling maintenance: upgrade the agent to $image, verify (servers: $Servers; $($config.Platform) has no maintenance mode)"
            }
            foreach ($hostInfo in $hosts) {
                if ($failedNode) {
                    [pscustomobject]@{
                        PSTypeName = 'NexusFleet.MaintenanceResult'
                        Host       = $hostInfo.Name
                        Success    = $false
                        Outcome    = 'NotRun'
                        Step       = $null
                        Detail     = $null
                        Error      = "not run: $failedNode failed first, and rolling maintenance stops at the first failure"
                        Servers    = @()
                        Install    = $null
                    }
                    continue
                }

                $planOnly = -not $PSCmdlet.ShouldProcess($hostInfo.Name, $question)
                $maintenance = @{
                    HostInfo         = $hostInfo
                    Config           = $config
                    Session          = $session
                    Servers          = $Servers
                    InstallParameter = $install
                    PlanOnly         = $planOnly
                    RunContext       = $run
                }
                $result = Invoke-NexusHostMaintenance @maintenance
                if (-not $result.Success) {
                    $failedNode = $hostInfo.Name
                }
                $result
            }

            $summary = if ($failedNode) { "stopped at $failedNode" } else { 'done' }
            Write-NexusLog -Context $run -Message "Rolling maintenance $summary"
        }
        finally {
            $script:NexusActiveRun = $callerRun
        }
    }
}
