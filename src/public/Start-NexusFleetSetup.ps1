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
        $connection = $null
        $baseUrl = $config.Api.BaseUrl
        while (-not $connection) {
            # The default is the address from the config, or the one typed last (after a failed try).
            $baseUrl = Read-NexusAnswer -Prompt 'Address of the panel (e.g. https://panel.example.com)' -Default $baseUrl
            if ("$baseUrl" -notmatch '^https?://\S+$') {
                Write-NexusSetupMessage -Message '  That is not an address: it starts with https:// (or http:// for a lab), e.g. https://panel.example.com.'
                continue
            }
            $connect = @{ BaseUrl = $baseUrl }

            # A token over plain http:// to another machine can be read on the way; only for a lab on a trusted network.
            $panel = [uri]$baseUrl
            if ($panel.Scheme -eq 'http' -and -not $panel.IsLoopback -and -not $config.Api.AllowUnencryptedHttp) {
                Write-NexusSetupMessage -Message '  With http:// the token travels unencrypted. That is only acceptable for a lab on a network you trust.'
                $lab = Read-NexusAnswer -Prompt 'Is this a lab on a network you trust' -Choice 'yes', 'no' -Default 'no'
                if ($lab -eq 'no') {
                    Write-NexusSetupMessage -Message '  Then use the https:// address of the panel.'
                    continue
                }
                $connect.AllowUnencryptedHttp = $true
            }

            $token = Read-NexusAnswer -Prompt 'API token (made in the panel by a platform administrator, scopes write and admin)' -AsSecureString
            if ($null -eq $token -or $token.Length -eq 0) {
                Write-NexusSetupMessage -Message '  Nothing was typed. Create a token in the panel, copy it, and paste it here.'
                continue
            }
            $connect.Token = $token
            if ($canStore) {
                $store = Read-NexusAnswer -Prompt 'Store the token, so the next session does not ask for it' -Choice 'yes', 'no' -Default 'yes'
                $connect.Save = ($store -eq 'yes')
            }

            try {
                $connection = Connect-NexusInfra @connect
            }
            catch {
                $caught = $_
                Write-NexusSetupMessage -Message "  Could not connect: $($caught.Exception.Message)"
                Write-NexusSetupMessage -Message '  Check the address (open it in a browser) and the token, then try again.'
                $next = Read-NexusAnswer -Prompt 'Try again or stop' -Choice 'retry', 'stop' -Default 'retry'
                if ($next -eq 'stop') {
                    Write-NexusSetupMessage -Message 'Stopped. Nothing was installed.'
                    return
                }
            }
        }
        Write-NexusSetupMessage -Message "  Connected to $($connection.BaseUrl) as $($connection.User)."

        # 3. The agent's secrets: read from NexusInfra's own .env (K23), typed only as a last resort.
        Write-NexusSetupMessage -Message ''
        Write-NexusSetupMessage -Message 'Step 3 of 6: the secrets of the node agent'
        Write-NexusSetupMessage -Message "  Every node's agent needs three values from NexusInfra's .env file. NexusFleet can read them there itself."
        $config = Get-NexusConfig
        $rabbitMqUrl = $null
        $internalApiToken = $null
        if ($config.ControlPlane.EnvFile) {
            try {
                $read = Get-NexusControlPlaneSecret -Config $config
                Assert-NexusBrokerUrl -Url $read.RabbitMqUrl -ExpectedHost $config.Broker.Host
                $rabbitMqUrl = $read.RabbitMqUrl
                $internalApiToken = $read.InternalApiToken
                Write-NexusSetupMessage -Message "  Read them from the .env you set before ($($config.ControlPlane.EnvFile))."
            }
            catch {
                Write-NexusSetupMessage -Message "  $($_.Exception.Message)"
            }
        }
        $panelHost = ([uri]$config.Api.BaseUrl).Host
        while (-not $rabbitMqUrl) {
            $source = Read-NexusAnswer -Prompt "Where is NexusInfra's .env: on the panel's server (server), on this computer (here), or type the three values (type)" `
                -Choice 'server', 'here', 'type' -Default 'server'

            if ($source -eq 'type') {
                $brokerUser = Read-NexusAnswer -Prompt 'Broker user (RABBITMQ_USER in the .env)' -Default 'nexusinfra'
                $brokerPassword = Read-NexusAnswer -Prompt 'Broker password (RABBITMQ_PASS in the .env)' -AsSecureString
                $typedToken = Read-NexusAnswer -Prompt 'INTERNAL_API_TOKEN (in the .env)' -AsSecureString
                foreach ($typed in $brokerPassword, $typedToken) {
                    if ($typed) { Add-NexusLogSecret -Context $run -Secret ([System.Net.NetworkCredential]::new('', $typed).Password) }
                }
                if (-not $brokerUser -or $null -eq $brokerPassword -or $brokerPassword.Length -eq 0 -or $null -eq $typedToken -or $typedToken.Length -eq 0) {
                    Write-NexusSetupMessage -Message '  All three are needed. Open the .env on the panel''s server and copy them from there.'
                    continue
                }
                $url = ConvertTo-NexusBrokerUrl -User $brokerUser -Password $brokerPassword -BrokerHost $config.Broker.Host -Port $config.Broker.Port -Tls:($config.Broker.Tls -eq $true)
                try {
                    Assert-NexusBrokerUrl -Url $url -ExpectedHost $config.Broker.Host
                }
                catch {
                    Write-NexusSetupMessage -Message "  $($_.Exception.Message)"
                    continue
                }
                $rabbitMqUrl = $url
                $internalApiToken = $typedToken
                # Typed values are a manual override: offered for storing, so the next run does not ask again.
                if ($canStore) {
                    $store = Read-NexusAnswer -Prompt 'Store these secrets, so the next run does not ask for them' -Choice 'yes', 'no' -Default 'yes'
                    if ($store -eq 'yes') {
                        $null = Set-NexusAgentSecret -BrokerUser $brokerUser -BrokerPassword $brokerPassword -InternalApiToken $internalApiToken -Confirm:$false
                    }
                }
                continue
            }

            # Where the .env is: on this computer, or on the panel's server (read over ssh, like a node).
            if ($source -eq 'here') {
                $place = @{ Host = ''; User = ''; Port = 22; KeyFile = '' }
                $place.EnvFile = Read-NexusAnswer -Prompt 'Path of the .env on this computer'
            }
            else {
                $place = @{}
                $place.Host = Read-NexusAnswer -Prompt 'Panel server: address' -Default $panelHost
                $place.User = Read-NexusAnswer -Prompt 'Panel server: SSH user'
                $portText = Read-NexusAnswer -Prompt 'Panel server: SSH port' -Default '22'
                $port = 0
                if (-not [int]::TryParse($portText, [ref]$port) -or $port -lt 1 -or $port -gt 65535) {
                    Write-NexusSetupMessage -Message '  The SSH port is a number from 1 to 65535.'
                    continue
                }
                $place.Port = $port
                $place.KeyFile = Read-NexusAnswer -Prompt "Panel server: SSH private key file (empty: ssh's default key)" -Default ''
                $place.EnvFile = Read-NexusAnswer -Prompt "Panel server: path of the .env (in the folder where NexusInfra's installer put the stack)"
            }
            try {
                $read = Get-NexusControlPlaneSecret -Config $config -ControlPlane $place
                Assert-NexusBrokerUrl -Url $read.RabbitMqUrl -ExpectedHost $config.Broker.Host
            }
            catch {
                Write-NexusSetupMessage -Message "  $($_.Exception.Message)"
                Write-NexusSetupMessage -Message '  Try again, or choose type to type the three values.'
                continue
            }
            $rabbitMqUrl = $read.RabbitMqUrl
            $internalApiToken = $read.InternalApiToken
            # Remember where the .env is, never its values: every next run reads them again, so a changed password is
            # picked up and nothing secret is stored on this computer. Not under -WhatIf (#280).
            if (-not $PSCmdlet.ShouldProcess('your NexusFleet settings (config.psd1 in the user folder)', 'Remember where NexusInfra''s .env is')) {
                Write-NexusSetupMessage -Message '  Read. Where the .env is is not remembered (-WhatIf).'
                continue
            }
            $settingsPath = Save-NexusUserConfig -Setting @{
                'ControlPlane.EnvFile' = $place.EnvFile
                'ControlPlane.Host'    = $place.Host
                'ControlPlane.User'    = $place.User
                'ControlPlane.Port'    = $place.Port
                'ControlPlane.KeyFile' = $place.KeyFile
            }
            Write-NexusSetupMessage -Message "  Read. Where the .env is (not its values) is remembered in $settingsPath; next time nothing is asked."
        }

        # The agent's values, however they were found, are redacted from the log from here on.
        $known = @([System.Net.NetworkCredential]::new('', $rabbitMqUrl).Password, [System.Net.NetworkCredential]::new('', $internalApiToken).Password)
        $known += @(Get-NexusUrlPassword -Url $known[0])
        foreach ($item in $known | Where-Object { $_ }) {
            Add-NexusLogSecret -Context $run -Secret $item
        }

        # 4. The machines, one by one, each checked by Test-NexusHost.
        Write-NexusSetupMessage -Message ''
        Write-NexusSetupMessage -Message 'Step 4 of 6: the machines that become nodes'
        $entries = [System.Collections.Generic.List[hashtable]]::new()
        # The login password of fresh machines (K24), asked once and only used in this run.
        $setupPassword = $null
        $hosts = [System.Collections.Generic.List[object]]::new()
        $previous = @{}
        $more = 'yes'
        while ($more -eq 'yes') {
            $entry = Read-NexusSetupHost -Existing $entries.ToArray() -Previous $previous -AgentPort (Get-NexusAgentPort -Config $config)
            if (-not $entry) {
                continue
            }
            $previous = $entry
            $hostInfo = (ConvertTo-NexusHostList -Entry @($entry) -AgentPort (Get-NexusAgentPort -Config $config) -AgentScheme (Get-NexusAgentScheme -Config $config)).Hosts[0]

            # A machine prepared before took NexusFleet's own key: use it when no key file was given.
            if (-not $hostInfo.KeyFile) {
                $readiness = Get-NexusHostReadiness -HostInfo $hostInfo -Config $config
                if ($readiness.KeyFile) {
                    $hostInfo.KeyFile = $readiness.KeyFile
                    $entry.keyFile = $readiness.KeyFile
                }
            }

            $next = 'retry'
            while ($next -in 'retry', 'prepare') {
                if ($next -eq 'prepare') {
                    # Preparing changes the machine (its authorized_keys, a sudoers file): not under -WhatIf (#280).
                    if (-not $PSCmdlet.ShouldProcess($hostInfo.Name, "Prepare for NexusFleet: add the key, sudo without a password for $($hostInfo.User)")) {
                        Write-NexusSetupMessage -Message "  $($hostInfo.Name) is not prepared (-WhatIf), so it cannot pass the checks and is left out."
                        break
                    }
                    if (-not $setupPassword) {
                        $setupPassword = Read-NexusAnswer -Prompt "Password of $($hostInfo.User) on $($hostInfo.Address)" -AsSecureString
                        if ($setupPassword) { Add-NexusLogSecret -Context $run -Secret ([System.Net.NetworkCredential]::new('', $setupPassword).Password) }
                    }
                    $key = if ($hostInfo.KeyFile) { Get-NexusSshKey -KeyFile $hostInfo.KeyFile } else { Get-NexusSshKey }
                    $hostInfo.KeyFile = $key.KeyFile
                    $entry.keyFile = $key.KeyFile
                    Write-NexusSetupMessage -Message "  Preparing $($hostInfo.Name) ..."
                    $prepared = Invoke-NexusHostBootstrap -HostInfo $hostInfo -Config $config -Password $setupPassword -PublicKey $key.PublicKey
                    if ($prepared.Success) {
                        Write-NexusSetupMessage -Message "  Prepared: $($prepared.Detail)."
                    }
                    else {
                        Write-NexusSetupMessage -Message "  Could not prepare it: $($prepared.Error)"
                        # A wrong password is asked again the next time.
                        $setupPassword = $null
                    }
                }
                Write-NexusSetupMessage -Message "  Checking $($hostInfo.Name) ($($hostInfo.Address)) ..."
                $check = Test-NexusHost -InputObject $hostInfo
                if ($check.Success) {
                    Write-NexusSetupMessage -Message '  All checks passed.'
                    $entries.Add($entry)
                    $hosts.Add($hostInfo)
                    break
                }
                $failed = @($check.Checks | Where-Object Status -EQ 'Fail')
                foreach ($item in $failed) {
                    Write-NexusSetupMessage -Message "  FAILED  $($item.Name): $($item.Detail)"
                }
                if ($failed.Count -eq 0) {
                    Write-NexusSetupMessage -Message "  FAILED  $($check.Error)"
                }
                # Only the key or sudo missing: a freshly installed machine, which NexusFleet can prepare itself.
                $fresh = $failed.Count -gt 0 -and -not @($failed | Where-Object Name -NotIn 'SshAuth', 'Sudo')
                if ($fresh) {
                    Write-NexusSetupMessage -Message "  This looks like a freshly installed machine. NexusFleet can prepare it with the password of $($hostInfo.User): it puts its key on it and lets $($hostInfo.User) use sudo without a password. The password is not stored."
                    $next = Read-NexusAnswer -Prompt 'Prepare it now, try again, or skip this machine' -Choice 'prepare', 'retry', 'skip' -Default 'prepare'
                }
                else {
                    $next = Read-NexusAnswer -Prompt 'Fix it and try again, or skip this machine' -Choice 'retry', 'skip' -Default 'retry'
                }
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
        $install = @{ InputObject = $hosts.ToArray(); RabbitMqUrl = $rabbitMqUrl; InternalApiToken = $internalApiToken }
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

        $installed = @($results | Where-Object { $_.Success -and -not $_.PlanOnly } | ForEach-Object Host)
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
