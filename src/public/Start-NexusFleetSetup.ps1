function Start-NexusFleetSetup {
    <#
    .SYNOPSIS
    Walks you through adding your first machines as NexusInfra nodes, step by step, in the normal terminal.

    .DESCRIPTION
    The guided setup for someone who knows little PowerShell or Linux. It asks one question at a time, checks every
    answer at once, explains every problem with what to do about it, and only calls the existing cmdlets: it has no
    install logic of its own. The steps:

      1. Requirements   PowerShell 7.6 or later and an ssh client; for what is missing, how to install it.
      2. The panel      its address and an API token; Connect-NexusInfra checks them at once (and remembers the
                        address). A wrong token or address can be typed again.
      3. The agent      the broker user and password and INTERNAL_API_TOKEN: read from NexusInfra's own .env (on the
                        panel's server over ssh, or on this computer), and where it is remembered; or typed as a last
                        resort. The broker URL is built and checked for you.
      4. The machines   one by one: address, SSH user, port, key file, name, location, direct or outbound; each field
                        checked with the inventory's rules. Test-NexusHost checks the machine; for every failed check
                        you see its Fix: sentence and can try again or skip the machine. A freshly installed machine
                        whose user needs a password for ssh or sudo can be prepared right there (K24): with that
                        user's password, NexusFleet puts its key on it and sets up sudo without a password.
                        It offers, with yes as the default, to encrypt the traffic (TLS), and for a direct machine to
                        let only the NexusInfra server reach the agent (Caddy); it proposes the address and writes the
                        files the NexusInfra server needs (K52, K53).
      5. The plan       Install-NexusNode -WhatIf shows what will happen; nothing changes before you say yes.
      6. Install        Install-NexusNode, then Get-NexusFleetStatus. At the end it offers to save the machines in
                        inventory.json of your NexusFleet user folder, so the next time
                        Import-NexusInventory | Get-NexusFleetStatus works without the wizard.

    Secrets (the API token, the agent's secrets) are typed hidden and never shown or logged. They are only stored
    when this computer can store secrets (on Windows always, in a file only your Windows account can decrypt; on
    Linux and macOS with a SecretManagement vault, see docs/security.md) and you say yes; otherwise they are used for
    this run only. The wizard never installs a module or creates a vault.

    This is the interactive path: every question goes through Read-NexusAnswer and needs a person at the keyboard.
    For scripts, use the other cmdlets with parameters (Connect-NexusInfra -Token, Add-NexusNode or
    Import-NexusInventory | Install-NexusNode); they never ask anything when every parameter is given. Ctrl+C stops the
    wizard at any question. It shows no live dashboard: watching the nodes is NexusInfra's own panel.

    .EXAMPLE
    Start-NexusFleetSetup

    Starts the guided setup and asks every question; at the end the new nodes' status is returned.

    .EXAMPLE
    Start-NexusFleetSetup -WhatIf

    The same questions and checks, but the installation is only planned and nothing is remembered or saved.

    .INPUTS
    None. Start-NexusFleetSetup asks its questions instead of taking pipeline input.

    .OUTPUTS
    NexusFleet.NodeStatus
    The status of the fleet after the installation, as Get-NexusFleetStatus returns it. Nothing when you stop before
    the installation.

    .NOTES
    Error ids: NexusFleet.SetupRequirementMissing (PowerShell or the ssh client is missing; the message says how to
    install it). Every other problem is explained on the screen and the question is asked again.
    Logs: logs/<RunId>/ in your NexusFleet user folder, one run folder for the whole setup: what was shown on the
    screen (never your answers), and the run of every cmdlet the setup calls (run.log and one log per machine).

    .LINK
    https://github.com/Tombomeke-Studios/NexusFleet/blob/dev/docs/user-guide.md#start-nexusfleetsetup

    .LINK
    about_NexusFleet

    .LINK
    Connect-NexusInfra

    .LINK
    Test-NexusHost

    .LINK
    Install-NexusNode
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([pscustomobject])]
    param()

    $config = Get-NexusConfig

    # One run for the whole setup (#245): the questions' explanations (Write-NexusSetupMessage) and every cmdlet the
    # setup calls (Connect-NexusInfra, Test-NexusHost, Install-NexusNode, Get-NexusFleetStatus) log into one folder.
    # The answers themselves are never logged; secrets typed here are redacted from it as soon as they are known.
    $run = Initialize-NexusRunContext -LogRoot $config.Log.Directory -KeepRuns $config.Log.KeepRuns
    $callerRun = $script:NexusActiveRun
    $script:NexusActiveRun = $run
    try {

        Write-NexusSetupMessage -Message 'NexusFleet setup: this adds your machines as NexusInfra nodes, one question at a time.'
        Write-NexusSetupMessage -Message 'Nothing is installed before you have seen the plan and said yes. Ctrl+C stops at any question.'

        # 1. What this computer needs.
        Write-NexusSetupMessage -Message ''
        Write-NexusSetupMessage -Message 'Step 1 of 6: what this computer needs'
        $requirements = @(Test-NexusSetupRequirement)
        foreach ($requirement in $requirements) {
            if ($requirement.Passed) {
                Write-NexusSetupMessage -Message "  OK       $($requirement.Detail)"
            }
            else {
                Write-NexusSetupMessage -Message "  MISSING  $($requirement.Detail)"
                Write-NexusSetupMessage -Message "           $($requirement.Fix)"
            }
        }
        $missing = @($requirements | Where-Object { -not $_.Passed })
        if ($missing.Count -gt 0) {
            $message = "This computer still needs: $($missing.Name -join ', '). Install it as described above, then run Start-NexusFleetSetup again."
            $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                    [System.InvalidOperationException]::new($message), 'NexusFleet.SetupRequirementMissing', 'NotInstalled', $missing.Name))
        }
        $canStore = Test-NexusSecretStorage
        if (-not $canStore) {
            Write-NexusSetupMessage -Message ('  Note: secrets cannot be stored on this computer yet (on Linux and macOS that needs a SecretManagement ' +
                'vault), so they are used for this run only and asked again next time. See docs/security.md to set up a vault.')
        }

        # 2. The panel: address and token, checked at once by Connect-NexusInfra.
        Write-NexusSetupMessage -Message ''
        Write-NexusSetupMessage -Message 'Step 2 of 6: your NexusInfra panel'
        # Already connected (from Show-NexusFleet, or Connect-NexusInfra before): do not ask for the token again.
        $connection = $null
        if ($script:NexusSession) {
            $keep = Read-NexusAnswer -Prompt "Use the connection to $($script:NexusSession.BaseUrl) as $($script:NexusSession.User)" -Choice 'yes', 'no' -Default 'yes'
            if ($keep -eq 'yes') { $connection = $script:NexusSession }
        }
        if (-not $connection) {
            $connection = Connect-NexusSetupPanel -Config $config -CanStore:$canStore
        }
        if (-not $connection) {
            return
        }

        # 3. The agent's secrets: read from NexusInfra's own .env (K23), typed only as a last resort.
        Write-NexusSetupMessage -Message ''
        Write-NexusSetupMessage -Message 'Step 3 of 6: the secrets of the node agent'
        Write-NexusSetupMessage -Message "  Every node's agent needs three values from NexusInfra's .env file. NexusFleet can read them there itself."
        $config = Get-NexusConfig
        $secrets = Get-NexusSetupSecret -Config $config -RunContext $run -CanStore:$canStore
        # Read again: that step may just have saved where the .env is, and step 4 offers the server step with it (#353).
        $config = Get-NexusConfig

        # 4. The machines, one by one, each checked by Test-NexusHost.
        Write-NexusSetupMessage -Message ''
        Write-NexusSetupMessage -Message 'Step 4 of 6: the machines that become nodes'
        $entries = [System.Collections.Generic.List[hashtable]]::new()
        # The login password of fresh machines (K24), asked once and only used in this run.
        $login = @{}
        $hosts = [System.Collections.Generic.List[object]]::new()
        $previous = @{}
        # Outbound opens no port and is encrypted, but only with a panel on https that knows the agent link (K52).
        $reach = 'direct'
        if ('agent-link' -in $script:NexusSession.Features) {
            $linkUrl = Get-NexusAgentLinkUrl -Link $config.Agent.Link -BaseUrl (Get-NexusPublicUrl -Session $script:NexusSession)
            if ($linkUrl -match '^wss://') { $reach = 'outbound' }
        }
        $protectionAsked = @()
        $more = 'yes'
        while ($more -eq 'yes') {
            $entry = Read-NexusSetupHost -Existing $entries.ToArray() -Previous $previous -AgentPort (Get-NexusAgentPort -Config $config) -DefaultReach $reach
            if (-not $entry) {
                continue
            }
            $previous = $entry
            # Once per way, and before the check: the ports and the agent's address follow from it.
            if ($entry.reach -notin $protectionAsked) {
                $config = Set-NexusSetupProtection -Config $config -Direct:($entry.reach -eq 'direct')
                $protectionAsked += $entry.reach
            }
            $hostInfo = Confirm-NexusSetupHost -Entry $entry -Config $config -RunContext $run -Login $login
            if ($hostInfo) {
                $entries.Add($entry)
                $hosts.Add($hostInfo)
            }

            $defaultMore = if ($hosts.Count -eq 0) { 'yes' } else { 'no' }
            $more = Read-NexusAnswer -Prompt 'Add another machine' -Choice 'yes', 'no' -Default $defaultMore
        }
        if ($hosts.Count -eq 0) {
            Write-NexusSetupMessage -Message 'No machine passed the checks, so there is nothing to install. Run Start-NexusFleetSetup again when they are fixed.'
            return
        }

        # 5. The plan: what Install-NexusNode would do, without changing anything.
        Write-NexusSetupMessage -Message ''
        Write-NexusSetupMessage -Message 'Step 5 of 6: the plan'
        $install = @{ InputObject = $hosts.ToArray() } + $secrets
        $plan = @(Install-NexusNode @install -WhatIf)
        foreach ($result in $plan) {
            Write-NexusSetupMessage -Message "  $($result.Host):"
            if (-not $result.Success) {
                Write-NexusSetupMessage -Message "    cannot be planned: $($result.Error)"
            }
            foreach ($step in $result.Steps) {
                $what = if ($step.Outcome -eq 'AlreadyDone') { 'already done' } elseif ($step.Outcome -eq 'WouldApply') { 'will be done' } else { $step.Outcome }
                Write-NexusSetupMessage -Message "    $($step.Step): $what"
            }
        }
        $go = Read-NexusAnswer -Prompt 'Install now' -Choice 'yes', 'no' -Default 'yes'
        if ($go -eq 'no') {
            Write-NexusSetupMessage -Message 'Stopped. Nothing was installed.'
            return
        }

        # 6. Install, show the result and the status, and offer to save the machines.
        Write-NexusSetupMessage -Message ''
        Write-NexusSetupMessage -Message 'Step 6 of 6: installing (a few minutes per machine)'
        $results = @(Install-NexusNode @install -Confirm:$false)
        foreach ($result in $results) {
            if ($result.Success) {
                Write-NexusSetupMessage -Message "  $($result.Host): a healthy node."
            }
            else {
                Write-NexusSetupMessage -Message "  $($result.Host): failed at $($result.Step): $($result.Error)"
            }
        }
        if (@($results | Where-Object { -not $_.Success }).Count -gt 0) {
            Write-NexusSetupMessage -Message '  Do what the error says, then run Start-NexusFleetSetup again (or Add-NexusNode for that machine): a second run only does what is still missing, and a failed step was undone.'
        }

        $installed = @($results | Where-Object { $_.Success -and -not $_.PlanOnly } | ForEach-Object { $_.Host })
        $status = @(Get-NexusFleetStatus -InputObject $hosts.ToArray())
        if ($installed.Count -gt 0) {
            $inventoryPath = Join-Path -Path (Get-NexusUserFolder) -ChildPath 'inventory.json'
            $save = Read-NexusAnswer -Prompt "Save these machines in $inventoryPath for next time" -Choice 'yes', 'no' -Default 'yes'
            if ($save -eq 'yes' -and $PSCmdlet.ShouldProcess($inventoryPath, "Record $($installed -join ', ')")) {
                $null = Save-NexusUserInventory -HostInfo @($hosts | Where-Object Name -In $installed)
                Write-NexusSetupMessage -Message '  Saved. Next time: Connect-NexusInfra, then Get-NexusFleetStatus'
            }
        }

        # The status as objects, so it shows as a table and can be used further.
        foreach ($node in $status) {
            $node
        }
    }
    finally {
        $script:NexusActiveRun = $callerRun
    }
}
