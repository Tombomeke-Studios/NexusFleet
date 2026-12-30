function Sync-NexusFleet {
    <#
    .SYNOPSIS
    Finds nodes that are no longer as the inventory wants them (drift), and repairs them.

    .DESCRIPTION
    The inventory and the config are the desired state: which hosts are nodes, under which name and location, how
    NexusInfra reaches them, and how the agent container must run. Nodes drift away from that over time: someone
    changes a label in the panel, an agent container is recreated by hand without its restart policy, a node is
    removed. Sync-NexusFleet compares the desired state with reality and brings the fleet back.

      1. Compare  every host gets the checks of the installation, without changing anything (the same as
                  Install-NexusNode -WhatIf). Every step that is not in order is one difference, in words.
      2. Report   one result per host, and one per node NexusInfra knows that is not in the inventory (Unmanaged).
      3. Repair   the hosts with differences are given to Install-NexusNode, which applies only the steps that are
                  not in order. You are asked per host, with its differences.

    -WhatIf stops after the report: nothing is changed, and no secrets are needed. -Confirm:$false repairs without
    asking.

    What Sync-NexusFleet never does: it does not remove an unmanaged node (use Remove-NexusNode for that, on purpose),
    and it cannot repair a host whose preflight fails (unreachable, no sudo); those are reported with an Error.

    .PARAMETER InputObject
    The desired hosts: NexusFleet.Host objects from Import-NexusInventory, usually through the pipeline. Without
    input: the hosts recorded in your user folder (Add-NexusNode, the guided setup).

    .PARAMETER RabbitMqUrl
    The broker URL for a repair that recreates an agent, as a SecureString. Default: the stored secret, as in
    Install-NexusNode. Not needed when nothing is repaired.

    .PARAMETER InternalApiToken
    NexusInfra's INTERNAL_API_TOKEN for a repair that recreates an agent, as a SecureString. Default: the stored
    secret, as in Install-NexusNode.

    .PARAMETER AgentSecret
    Portainer's AGENT_SECRET for a repair that recreates the Portainer agent (Platform = 'Portainer', K28), as a
    SecureString. Default: the stored secret, as in Install-NexusNode.

    .PARAMETER ThrottleLimit
    How many hosts are compared, and repaired, at the same time (1-256). Default: Install.ThrottleLimit.

    .EXAMPLE
    Import-NexusInventory ./config/inventory.json | Sync-NexusFleet -WhatIf | Format-Table Host, InSync, Differences

    Reports the drift of every node and changes nothing.

    .EXAMPLE
    Import-NexusInventory ./config/inventory.json | Sync-NexusFleet -Confirm:$false

    Repairs every node that drifted, without asking, and reports per host whether it was repaired.

    .EXAMPLE
    (Import-NexusInventory ./config/inventory.json | Sync-NexusFleet -WhatIf | Where-Object { -not $_.InSync }).Differences

    Shows only the differences, one line each.

    .INPUTS
    NexusFleet.Host
    The hosts from Import-NexusInventory.

    .OUTPUTS
    NexusFleet.SyncResult
    Host, InSync (was it as the inventory wants it), Differences (one line per difference), Repairable, Repaired,
    Success ($false when the comparison or the repair failed) and Error.

    .NOTES
    Needs Connect-NexusInfra first (error NexusFleet.NotConnected otherwise), with a token that has the scopes write
    and admin. A changed agent secret is not drift Sync-NexusFleet can see: the secrets are never read back from a
    host. Use Install-NexusNode -Force after changing one.
    Logs: logs/<RunId>/ in the user folder, one run folder for the comparison and the repair by Install-NexusNode.

    .LINK
    https://github.com/Tombomeke-Studios/NexusFleet/blob/dev/docs/user-guide.md#sync-nexusfleet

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
        [Parameter(ValueFromPipeline)]
        [PSTypeName('NexusFleet.Host')]
        [pscustomobject[]]$InputObject,

        [securestring]$RabbitMqUrl,

        [securestring]$InternalApiToken,

        [securestring]$AgentSecret,

        [ValidateRange(1, 256)]
        [int]$ThrottleLimit
    )

    begin {
        $hosts = [System.Collections.Generic.List[object]]::new()
    }

    process {
        # Only collect here; the parallel work starts in end, when all hosts are known.
        foreach ($item in $InputObject) {
            $hosts.Add($item)
        }
    }

    end {
        # Nothing piped in and no -InputObject: the hosts Add-NexusNode recorded in your user folder (K21, #228). None
        # recorded: Import-NexusInventory's error says how to add one.
        if ($hosts.Count -eq 0 -and -not $MyInvocation.ExpectingInput) {
            try {
                foreach ($item in Import-NexusInventory) {
                    $hosts.Add($item)
                }
            }
            catch {
                $PSCmdlet.ThrowTerminatingError($_)
            }
        }

        $session = Get-NexusSession
        $config = Get-NexusConfig
        if (-not $PSBoundParameters.ContainsKey('ThrottleLimit')) {
            $ThrottleLimit = $config.Install.ThrottleLimit
        }
        if ((Get-NexusConnector -Name $config.Platform).Operation.ResolveHosts -and $hosts.Count -gt 0) {
            $hosts = @(Invoke-NexusPlatformOperation -Name 'ResolveHosts' -Config $config -Context @{ HostInfo = $hosts.ToArray() })
        }
        $run = Initialize-NexusRunContext -LogRoot $config.Log.Directory -KeepRuns $config.Log.KeepRuns -Secret ([System.Net.NetworkCredential]::new('', $session.Token).Password)
        Write-NexusLog -Context $run -Message "Sync: compare $($hosts.Count) host(s) with the inventory, $ThrottleLimit at a time"
        # One run for the whole command (#245): Install-NexusNode, called below, logs into this run too.
        $callerRun = $script:NexusActiveRun
        $script:NexusActiveRun = $run
        try {
            # 1. Compare: the dry run of the installation for every host. Nothing is changed and no secrets are needed.
            $loop = @{
                InputObject     = @($hosts | ForEach-Object { @{ HostInfo = $_; PlanOnly = $true } })
                FunctionName    = 'Invoke-NexusHostInstall'
                Parameter       = @{ Config = $config; Session = $session; RunContext = $run }
                FailureFunction = 'ConvertTo-NexusInstallFailure'
                ThrottleLimit   = $ThrottleLimit
                Activity        = 'NexusFleet sync: compare'
            }
            $steps = @(Get-NexusStep -Connector $config.Platform -Config $config)
            $results = @(Invoke-NexusHostLoop @loop | ForEach-Object { ConvertTo-NexusSyncResult -Plan $_ -Step $steps })

            # 2. Nodes the platform knows that the inventory does not (the connector's GetNodes). A failure here is a
            #    warning: the hosts still count.
            $unmanaged = @()
            try {
                $nodes = @(Invoke-NexusPlatformOperation -Name 'GetNodes' -Config $config -Context @{ Session = $session })
                $unmanaged = @($nodes | Where-Object { $_.Name -notin $hosts.Name } | ForEach-Object { ConvertTo-NexusSyncResult -Unmanaged $_.Name -Platform $config.Platform })
            }
            catch {
                Write-Warning "$($config.Platform) could not be asked for the nodes, so unmanaged nodes are not reported: $($_.Exception.Message)"
            }

            # 3. Repair: asked per host, with its differences. ShouldProcess is $false under -WhatIf.
            $repair = @(
                foreach ($result in $results | Where-Object Repairable) {
                    if ($PSCmdlet.ShouldProcess($result.Host, "Repair: $($result.Differences -join '; ')")) {
                        $hosts | Where-Object Name -EQ $result.Host
                    }
                }
            )
            if ($repair.Count -gt 0) {
                Write-NexusLog -Context $run -Message "Sync: repair $($repair.Count) host(s) with Install-NexusNode"
                # Install-NexusNode applies only the steps that are not in order. Asked already, so it must not ask again.
                $install = @{ ThrottleLimit = $ThrottleLimit; Confirm = $false }
                if ($RabbitMqUrl) { $install.RabbitMqUrl = $RabbitMqUrl }
                if ($InternalApiToken) { $install.InternalApiToken = $InternalApiToken }
                if ($AgentSecret) { $install.AgentSecret = $AgentSecret }
                $installed = @($repair | Install-NexusNode @install)

                foreach ($outcome in $installed) {
                    $result = $results | Where-Object Host -EQ $outcome.Host
                    $result.Repaired = $outcome.Success
                    $result.Success = $outcome.Success
                    $result.Error = $outcome.Error
                }
            }

            $drifted = @($results | Where-Object { -not $_.InSync }).Count
            $repaired = @($results | Where-Object Repaired).Count
            Write-NexusLog -Context $run -Message "Sync done: $drifted of $($hosts.Count) host(s) not in sync, $repaired repaired, $($unmanaged.Count) unmanaged node(s)"
            foreach ($result in $results + $unmanaged) {
                $result
            }
        }
        finally {
            $script:NexusActiveRun = $callerRun
        }
    }
}
