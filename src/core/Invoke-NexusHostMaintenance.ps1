function Invoke-NexusHostMaintenance {
    <#
    .SYNOPSIS
    Upgrades the agent of one node while the node is in maintenance (or, with -PlanOnly, says what that would do).
    Never throws.

    .DESCRIPTION
    The per-node work of Update-NexusNode. Update-NexusNode calls it for one node after the other, never in
    parallel, so it runs in the caller's runspace and may use the module's own cmdlets.
      1. Node      the connector's GetNodes: the node must exist. A node that is already in maintenance is skipped: someone put
                   it there on purpose, and this run must not take it out again.
      2. Drain     the connector's SetMaintenance true (NexusInfra: PATCH /nodes/<name>/maintenance): no new servers
                   on it. What runs keeps running. A platform without SetMaintenance (Portainer, K39) skips 2 and 5.
      3. Servers   only with -Servers Stop: stop the node's running servers (Invoke-NexusFleetAction) and wait until
                   NexusInfra reports them stopped (Maintenance.StopTimeoutSeconds).
      4. Upgrade   Install-NexusNode -Force for this one host: pulls the agent image of the config, recreates the
                   agent container, and waits until the node is healthy and reachable again.
      5. Undrain   SetMaintenance false.
      6. Servers   start the servers step 3 stopped.
    When a step fails, the node is still taken out of maintenance (it was not in maintenance before), and the servers
    step 3 stopped stay stopped: the result lists them.

    With -PlanOnly only step 1 runs, plus the list of running servers -Servers Stop would stop.

    Returns one NexusFleet.MaintenanceResult: Host, Success, Outcome (Upgraded, Skipped, Planned or Failed), Step
    (where it failed), Detail (what happened, in words), Error, Servers (the ids of the servers it stopped, or would
    stop) and Install (the result of Install-NexusNode).

    .PARAMETER HostInfo
    A NexusFleet.Host from Import-NexusInventory.

    .PARAMETER Config
    The NexusFleet config (Get-NexusConfig).

    .PARAMETER Session
    The connection from Connect-NexusInfra.

    .PARAMETER Servers
    What happens to the servers on the node: Keep (they keep running; recreating the agent does not stop them) or
    Stop (stopped before the upgrade, started again after it).

    .PARAMETER InstallParameter
    Extra parameters for Install-NexusNode, e.g. RabbitMqUrl and InternalApiToken.

    .PARAMETER PlanOnly
    Only check and report what would be done.

    .PARAMETER RunContext
    Optional run context: every stage is then logged in the host's log.

    .EXAMPLE
    Invoke-NexusHostMaintenance -HostInfo $host -Config (Get-NexusConfig) -Session (Get-NexusSession) -Servers Keep
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [PSTypeName('NexusFleet.Host')]
        [pscustomobject]$HostInfo,

        [Parameter(Mandatory)]
        [hashtable]$Config,

        [Parameter(Mandatory)]
        [PSTypeName('NexusFleet.Session')]
        [pscustomobject]$Session,

        [ValidateSet('Keep', 'Stop')]
        [string]$Servers = 'Keep',

        [hashtable]$InstallParameter = @{},

        [switch]$PlanOnly,

        [PSTypeName('NexusFleet.RunContext')]
        [pscustomobject]$RunContext
    )

    $name = $HostInfo.Name
    $result = [pscustomobject]@{
        PSTypeName = 'NexusFleet.MaintenanceResult'
        Host       = $name
        Success    = $false
        Outcome    = 'Failed'
        Step       = $null
        Detail     = $null
        Error      = $null
        Servers    = @()
        Install    = $null
    }
    # Logs one line in the host's log, when there is a run context.
    $logContext = $RunContext
    $log = {
        param($Message, $Level = 'Info')
        if ($logContext) {
            Write-NexusLog -Context $logContext -HostName $name -Step 'Maintenance' -Level $Level -Message $Message
        }
    }
    $drained = $false
    # A platform with a maintenance mode (NexusInfra) is drained first; one without it (Portainer, K39) is upgraded
    # without: its agent only manages the host, and the other containers keep running while it is recreated.
    $canDrain = (Get-NexusConnector -Name $Config.Platform).Operation.ContainsKey('SetMaintenance')
    $image = (Get-NexusAgentConfig -Config $Config).Image
    $setMaintenance = {
        param($Maintenance)
        $null = Invoke-NexusPlatformOperation -Name 'SetMaintenance' -Config $Config -Context @{ Session = $Session; Id = $node.Id; Maintenance = $Maintenance }
    }

    try {
        # 1. Is it a node, and is it free to take into maintenance?
        $result.Step = 'Node'
        $node = @(Invoke-NexusPlatformOperation -Name 'GetNodes' -Config $Config -Context @{ Session = $Session }) | Where-Object Name -EQ $name | Select-Object -First 1
        if (-not $node) {
            throw "$name is not a node in $($Config.Platform), so there is no agent to upgrade. Install it with Install-NexusNode."
        }
        if ($node.Maintenance) {
            $result.Success = $true
            $result.Outcome = 'Skipped'
            $result.Step = $null
            $result.Detail = 'already in maintenance before this run, so left alone. Take it out of maintenance in the panel to include it.'
            & $log "skipped: $($result.Detail)"
            return $result
        }

        # The servers -Servers Stop would stop: those that run, or are about to.
        $running = @()
        if ($Servers -eq 'Stop') {
            $running = @(Get-NexusServer -Node $name | Where-Object Status -In 'running', 'pending')
        }

        if ($PlanOnly) {
            $result.Success = $true
            $result.Outcome = 'Planned'
            $result.Step = $null
            $result.Servers = @($running | ForEach-Object Id)
            $serverPlan = if ($Servers -eq 'Stop') { "stop $($running.Count) server(s), " } else { '' }
            $startAgain = if ($running.Count) { ', start the server(s) again' } else { '' }
            $result.Detail = if ($canDrain) {
                "would drain, ${serverPlan}upgrade the agent to $image, verify, undrain$startAgain"
            }
            else {
                "would ${serverPlan}upgrade the agent to $image, verify$startAgain ($($Config.Platform) has no maintenance mode)"
            }
            return $result
        }

        # 2. Drain: no new servers on this node from now on.
        if ($canDrain) {
            $result.Step = 'Drain'
            & $setMaintenance $true
            $drained = $true
            & $log 'in maintenance'
        }

        # 3. Stop its servers, and wait until NexusInfra reports every one of them stopped.
        if ($running.Count -gt 0) {
            $result.Step = 'StopServers'
            $result.Servers = @($running | ForEach-Object Id)
            $stops = @(Invoke-NexusFleetAction -Action stop -Id $result.Servers -Confirm:$false -WhatIf:$false)
            $notStopped = @($stops | Where-Object { -not $_.Success })
            if ($notStopped.Count -gt 0) {
                throw "could not stop server(s) $(($notStopped | ForEach-Object { "$($_.Id) ($($_.Error))" }) -join ', ')"
            }
            $attempts = [math]::Max(1, [math]::Ceiling($Config.Maintenance.StopTimeoutSeconds / $Config.Health.PollIntervalSeconds))
            for ($attempt = 1; $attempt -le $attempts; $attempt++) {
                $still = @(Get-NexusServer -Node $name | Where-Object { $_.Id -in $result.Servers -and $_.Status -in 'running', 'pending' })
                if ($still.Count -eq 0) {
                    break
                }
                if ($attempt -eq $attempts) {
                    throw "server(s) $(($still | ForEach-Object Id) -join ', ') did not stop within $($Config.Maintenance.StopTimeoutSeconds) s"
                }
                Start-Sleep -Seconds $Config.Health.PollIntervalSeconds
            }
            & $log "stopped $($running.Count) server(s): $($result.Servers -join ', ')"
        }

        # 4. The upgrade is a forced installation: pull the image, recreate the agent, wait until healthy and reachable.
        $result.Step = 'Upgrade'
        $install = Install-NexusNode -InputObject $HostInfo -Force -ThrottleLimit 1 -Confirm:$false -WhatIf:$false @InstallParameter
        $result.Install = $install
        if (-not $install.Success) {
            $result.Step = "Upgrade ($($install.Step))"
            throw "the agent upgrade failed: $($install.Error)"
        }
        & $log "agent upgraded to $image, node healthy"

        # 5. Undrain. 6. Start what step 3 stopped (NexusInfra refuses to start a server on a node in maintenance).
        if ($drained) {
            $result.Step = 'Undrain'
            & $setMaintenance $false
            $drained = $false
        }
        if ($result.Servers.Count -gt 0) {
            $result.Step = 'StartServers'
            $starts = @(Invoke-NexusFleetAction -Action start -Id $result.Servers -Confirm:$false -WhatIf:$false)
            $notStarted = @($starts | Where-Object { -not $_.Success })
            if ($notStarted.Count -gt 0) {
                throw "the agent was upgraded, but server(s) did not start: $(($notStarted | ForEach-Object { "$($_.Id) ($($_.Error))" }) -join ', ')"
            }
        }

        $result.Success = $true
        $result.Outcome = 'Upgraded'
        $result.Step = $null
        $result.Detail = "agent upgraded to $image" +
        $(if ($result.Servers.Count) { "; $($result.Servers.Count) server(s) stopped and started again" } else { '' })
        & $log "done: $($result.Detail)"
    }
    catch {
        $result.Error = $_.Exception.Message
        # The node was not in maintenance before this run, so it goes back out. After a failed upgrade it is offline
        # anyway, and NexusInfra places nothing on a node that is not healthy.
        if ($drained) {
            $drained = $false
            try {
                & $setMaintenance $false
            }
            catch {
                $result.Error += " The node is still in maintenance: take it out in the panel. ($($_.Exception.Message))"
            }
        }
        if ($result.Servers.Count -gt 0 -and $result.Step -ne 'StartServers') {
            $result.Error += " The server(s) stopped for this upgrade are still stopped: $($result.Servers -join ', ')."
        }
        & $log $result.Error 'Error'
    }
    finally {
        # Still drained here means Ctrl+C: PowerShell skips the catch, but always runs this. Without it the next run would
        # skip the node, because it "was already in maintenance" (#328).
        if ($drained) {
            $message = "$name was stopped halfway: it goes out of maintenance again."
            if ($result.Servers.Count -gt 0) {
                $message += " These servers are still stopped: $($result.Servers -join ', ')."
            }
            Write-Warning $message
            & $log $message 'Warning'
            & $setMaintenance $false
        }
    }
    $result
}
