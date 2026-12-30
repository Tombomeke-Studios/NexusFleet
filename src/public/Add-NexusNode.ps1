function Add-NexusNode {
    <#
    .SYNOPSIS
    Turns machines into healthy NexusInfra nodes: one, a few, or a hundred, by address or from an inventory file.

    .DESCRIPTION
    The short way for a few hosts (F3 in docs/verbeterplan.md): give the address, the SSH user and the key, and
    Add-NexusNode does the rest. It is not a second installation: it builds the same NexusFleet.Host objects as
    Import-NexusInventory (with the same checks) and passes them to Install-NexusNode, which runs the same preflight
    and steps as always:

      1. Preflight       the checks of Test-NexusHost; a host that is not ready is not touched
      2. Docker          installed when it is missing
      3. RegisterNode    the node is registered in NexusInfra
      4. AgentContainer  the node agent is started, with every option it needs
      5. VerifyHealthy   NexusInfra must report the node healthy
      6. AgentReachable  NexusInfra must be able to call the agent

    Every host gets its own result; one failing host does not stop the others; a second run changes nothing.

    The name of each node is node-<address> with dots as dashes (node-20-31-4-5), unless -Name is given for a single
    address. A host that was installed successfully is recorded in inventory.json of your NexusFleet user folder
    (K21), so Import-NexusInventory (without -Path) gives it to Get-NexusFleetStatus, Sync-NexusFleet and
    Remove-NexusNode later. Adding the same host again updates its entry.

    A freshly installed machine (K24): Ubuntu with SSH on, a user who logs in with a password and may use sudo only
    with a password. Add-NexusNode sees that first (one quick ssh call per host) and prepares the machine before the
    installation, with the user's password: NexusFleet's key goes into ~/.ssh/authorized_keys (its own key in the
    user folder when -KeyFile is not given) and sudo without a password is set up for that user, after visudo checked
    the rule. In a terminal it asks first, and asks for the password; with -Password it does not ask. The password is
    never stored, logged or put on a command line, and a prepared machine never needs it again.

    Many machines at once (#232, #233): pipe their addresses in (one per line of a text file:
    Get-Content machines.txt | Add-NexusNode -User tom), or give an inventory file with -Path. Fresh machines are
    prepared one after the other with one password, asked once; the installation then runs -ThrottleLimit at a time.

    -WhatIf shows the plan per host and changes nothing (nothing is prepared or recorded either). The agent's secrets
    come from -RabbitMqUrl and -InternalApiToken, Set-NexusAgentSecret, or NexusInfra's own .env (K23).

    .PARAMETER Address
    The IP address or host name of each machine, as this computer reaches it over SSH. Several with commas
    (-Address 20.31.4.5, 20.31.4.6), or through the pipeline, e.g. the lines of a text file. Empty lines and lines
    starting with # are skipped.

    .PARAMETER Path
    An inventory file (docs/inventory.md) instead of -Address: every host in it, with its own user, port, key and name.
    Only the address and the user are needed per host (or as defaults). Its fresh hosts are prepared as well.

    .PARAMETER User
    The SSH user on the machines: the user your cloud gives you (azureuser on Azure, ubuntu on AWS), or the user you
    made when you installed Ubuntu. A user who still needs a password for ssh or sudo is prepared first (see -Password).

    .PARAMETER KeyFile
    The SSH private key for the machines, e.g. ~/.ssh/azure.pem. Default: ssh's own keys and agent.

    .PARAMETER Port
    The SSH port of the machines (1-65535). Default: 22.

    .PARAMETER Name
    The node name in NexusInfra (lowercase letters, digits and dashes, starting with a letter). Only with one address.
    Default: node-<address>, e.g. node-20-31-4-5.

    .PARAMETER Location
    Where the machines are, as NexusInfra shows it (e.g. azure-westeurope). Default: default.

    .PARAMETER Reach
    How the control plane reaches the agent: direct (it calls the agent proxy on port 9101 of the address, the default) or
    outbound (the agent connects to the control plane itself, for a machine behind NAT; see docs/agent-link.md).

    .PARAMETER JumpHost
    A jump host (bastion) for machines that only have a private address, such as Azure VMs without a public IP or
    servers in another datacenter: [user@]host[:port], e.g. azureuser@bastion.example.com. -Address is then the
    private address as the jump host reaches it. Default: no jump host, the machines are reached directly.

    .PARAMETER JumpKeyFile
    The SSH private key for the jump host, when it is not -KeyFile. Default: -KeyFile, and ssh's own keys.

    .PARAMETER RabbitMqUrl
    The broker URL for the agents, as a SecureString. Default: the one stored by Set-NexusAgentSecret.

    .PARAMETER InternalApiToken
    NexusInfra's INTERNAL_API_TOKEN, as a SecureString. Default: the one stored by Set-NexusAgentSecret.

    .PARAMETER AgentSecret
    Portainer's AGENT_SECRET (Platform = 'Portainer', K28), as a SecureString. Default: the one stored by
    Set-NexusAgentSecret -AgentSecret.

    .PARAMETER Password
    The login password of -User on machines that are not prepared yet, as a SecureString. Only used for such a machine;
    without it Add-NexusNode asks in the terminal. Not stored anywhere.

    .PARAMETER SudoPassword
    The sudo password of -User, when it differs from the login password. Default: -Password.

    .PARAMETER ThrottleLimit
    How many machines are installed at the same time (1-256). Default: Install.ThrottleLimit from the config.

    .EXAMPLE
    Add-NexusNode -Address 20.31.4.5 -User azureuser -KeyFile ~/.ssh/azure.pem

    Turns the machine at 20.31.4.5 into the healthy node node-20-31-4-5 and records it in your inventory.

    .EXAMPLE
    Add-NexusNode -Address 20.31.4.5, 20.31.4.6 -User azureuser -KeyFile ~/.ssh/azure.pem -Location azure-westeurope -WhatIf

    Shows per machine what would be done, and changes nothing.

    .EXAMPLE
    Get-Content ./machines.txt | Add-NexusNode -User tom -ThrottleLimit 20

    Every address in machines.txt (one per line) becomes a node, 20 installations at a time. Fresh machines among
    them are prepared first, with tom's password, asked once.

    .EXAMPLE
    Add-NexusNode -Path ./lab.json -Password (Read-Host -AsSecureString 'Password')

    Every host of the inventory lab.json, without a single question during the run.

    .EXAMPLE
    Add-NexusNode -Address 10.1.0.4, 10.1.0.5 -User azureuser -KeyFile ~/.ssh/azure_ed25519 -JumpHost bastion.example.com -Reach outbound

    Two Azure VMs without a public IP, reached through the jump host bastion.example.com. Reach outbound, because the
    control plane cannot call a private address either: their agents connect to it themselves.

    .EXAMPLE
    Add-NexusNode -Address 192.168.0.50 -User tom -Name node-home01 -Location home

    A machine on the home network, just installed with Ubuntu and SSH. Add-NexusNode says it is not prepared yet, asks
    whether to do that now and asks for tom's password; then it installs the node as usual.

    .INPUTS
    System.String. Addresses, one per pipeline object (e.g. the lines of a text file).

    .OUTPUTS
    NexusFleet.InstallResult
    One per machine, as Install-NexusNode returns it: Host, Success, Changed, PlanOnly, Step, Error, Steps, Preflight.

    .NOTES
    Needs Connect-NexusInfra first and the agent's secrets. Preparing a machine needs OpenSSH 8.4 or newer on this
    computer (SSH_ASKPASS_REQUIRE), and a host that allows password logins. Error ids: NexusFleet.HostInvalid
    (an address, user, port or name that is not valid, every problem at once; nothing is touched), and those of
    Install-NexusNode (NexusFleet.NotConnected, NexusFleet.BrokerUrlInvalid, NexusFleet.TokenNotStored).
    Logs: logs/<RunId>/ in your NexusFleet user folder, one run folder for the whole command: readiness and preparing
    per machine, the installation by Install-NexusNode (run.log and one log per machine), and what was recorded.
    Passwords and secrets are redacted.

    .LINK
    https://github.com/Tombomeke-Studios/NexusFleet/blob/dev/docs/user-guide.md#add-nexusnode

    .LINK
    about_NexusFleet

    .LINK
    Install-NexusNode

    .LINK
    Import-NexusInventory
    #>
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Address')]
    [OutputType([pscustomobject])]
    param(
        # Empty strings are allowed so that the empty lines of a text file are skipped, not refused one by one.
        [Parameter(Mandatory, ValueFromPipeline, ParameterSetName = 'Address')]
        [AllowEmptyString()]
        [string[]]$Address,

        [Parameter(Mandatory, ParameterSetName = 'Inventory')]
        [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf }, ErrorMessage = "The inventory file '{0}' does not exist.")]
        [string]$Path,

        [Parameter(Mandatory, ParameterSetName = 'Address')]
        [ValidateNotNullOrEmpty()]
        [string]$User,

        [Parameter(ParameterSetName = 'Address')]
        [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf }, ErrorMessage = "The key file '{0}' does not exist.")]
        [string]$KeyFile,

        [Parameter(ParameterSetName = 'Address')]
        [ValidateRange(1, 65535)]
        [int]$Port = 22,

        [Parameter(ParameterSetName = 'Address')]
        [string]$Name,

        [Parameter(ParameterSetName = 'Address')]
        [ValidateNotNullOrEmpty()]
        [string]$Location = 'default',

        [Parameter(ParameterSetName = 'Address')]
        [ValidateSet('direct', 'outbound')]
        [string]$Reach = 'direct',

        [Parameter(ParameterSetName = 'Address')]
        [ValidateNotNullOrEmpty()]
        [string]$JumpHost,

        [Parameter(ParameterSetName = 'Address')]
        [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf }, ErrorMessage = "The key file '{0}' does not exist.")]
        [string]$JumpKeyFile,

        [securestring]$RabbitMqUrl,

        [securestring]$InternalApiToken,

        [securestring]$AgentSecret,

        [securestring]$Password,

        [securestring]$SudoPassword,

        [ValidateRange(1, 256)]
        [int]$ThrottleLimit
    )

    begin {
        # The addresses, from -Address or the pipeline; the work starts in end, when all of them are known.
        $addresses = [System.Collections.Generic.List[string]]::new()
    }

    process {
        foreach ($item in $Address) {
            # A text file may have empty lines and # comments.
            $text = "$item".Trim()
            if ($text -and -not $text.StartsWith('#')) {
                $addresses.Add($text)
            }
        }
    }

    end {
        $config = Get-NexusConfig

        if ($PSCmdlet.ParameterSetName -eq 'Inventory') {
            # An inventory file: its own checks (Import-NexusInventory), then the same way as addresses (#233).
            try {
                $list = [pscustomobject]@{ Hosts = @(Import-NexusInventory -Path $Path); Problems = @() }
            }
            catch {
                $PSCmdlet.ThrowTerminatingError($_)
            }
        }
        else {
            if ($addresses.Count -eq 0) {
                $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                        [System.ArgumentException]::new('Add-NexusNode got no address (only empty lines or comments).'), 'NexusFleet.HostInvalid', 'InvalidArgument', $null))
            }
            # A full path, so ssh gets no ~ and the recorded inventory works from any folder.
            $keyPath = if ($KeyFile) { (Resolve-Path -LiteralPath $KeyFile).ProviderPath } else { $null }
            $jumpKeyPath = if ($JumpKeyFile) { (Resolve-Path -LiteralPath $JumpKeyFile).ProviderPath } else { $null }

            # The same entries an inventory file has, one per address. Without -Name, ConvertTo-NexusHostList names the
            # node after its address: 20.31.4.5 -> node-20-31-4-5.
            $entries = foreach ($item in $addresses) {
                $entry = @{ address = $item; port = $Port; user = $User; location = $Location; reach = $Reach }
                if ($Name) {
                    $entry.name = $Name
                }
                if ($keyPath) {
                    $entry.keyFile = $keyPath
                }
                if ($JumpHost) {
                    $entry.jumpHost = $JumpHost
                }
                if ($jumpKeyPath) {
                    $entry.jumpKeyFile = $jumpKeyPath
                }
                $entry
            }

            # The checks of Import-NexusInventory, so an address or a name is held to the same rules.
            $list = ConvertTo-NexusHostList -Entry @($entries) -AgentPort (Get-NexusAgentPort -Config $config) -AgentScheme (Get-NexusAgentScheme -Config $config)
        }
        $problems = @($list.Problems)
        if ($Name -and $addresses.Count -gt 1) {
            $problems += '-Name can only be used with one address (every node needs its own name)'
        }
        if ($problems.Count -gt 0) {
            $message = "Add-NexusNode cannot add these hosts; nothing was touched:`n- " + ($problems -join "`n- ")
            $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                    [System.ArgumentException]::new($message), 'NexusFleet.HostInvalid', 'InvalidArgument', $addresses))
        }

        # Stop before any host is asked or prepared when the install could not run anyway (#224): it needs the connection,
        # and (unless this is a dry run) the agent's secrets. Found once here, they are handed to Install-NexusNode.
        $session = Get-NexusSession
        # The platform's agent secrets (K28), with the same names as Install-NexusNode's parameters, so they are handed
        # on as they are: NexusInfra's RabbitMqUrl and InternalApiToken, Portainer's AgentSecret.
        $agentSecrets = @{}
        if (-not $WhatIfPreference) {
            $given = @{}
            if ($RabbitMqUrl) { $given.RabbitMqUrl = $RabbitMqUrl }
            if ($InternalApiToken) { $given.InternalApiToken = $InternalApiToken }
            if ($AgentSecret) { $given.AgentSecret = $AgentSecret }
            # Without warnings here: Install-NexusNode checks the same secrets again and warns there, once.
            $agentSecrets = Invoke-NexusPlatformOperation -Name 'GetSecrets' -Config $config -Context @{ Given = $given } -WarningAction SilentlyContinue
        }

        # One run for the whole command (#245): preparing machines here and the installation by Install-NexusNode write
        # into one log folder. While Install-NexusNode runs, $script:NexusActiveRun is this run, so it logs there too.
        # Every secret this command knows is redacted from it, the passwords included.
        $plain = foreach ($secure in @($session.Token, $Password, $SudoPassword) + @($agentSecrets.Values)) {
            if ($secure) { [System.Net.NetworkCredential]::new('', $secure).Password }
        }
        if ($agentSecrets.RabbitMqUrl) {
            $plain = @($plain) + @(Get-NexusUrlPassword -Url ([System.Net.NetworkCredential]::new('', $agentSecrets.RabbitMqUrl).Password))
        }
        $run = Initialize-NexusRunContext -LogRoot $config.Log.Directory -KeepRuns $config.Log.KeepRuns -Secret $plain
        Write-NexusLog -Context $run -Message "Add-NexusNode: $(@($list.Hosts).Count) host(s): $(@($list.Hosts).Name -join ', ')"
        $callerRun = $script:NexusActiveRun
        $script:NexusActiveRun = $run
        try {
            # Fresh machines first (K24): one at a time, because a password login cannot run in parallel runspaces.
            $loginPassword = $Password
            foreach ($hostInfo in $list.Hosts) {
                $readiness = Get-NexusHostReadiness -HostInfo $hostInfo -Config $config
                if ($readiness.KeyFile) {
                    $hostInfo.KeyFile = $readiness.KeyFile
                }
                Write-NexusLog -Context $run -HostName $hostInfo.Name -Step 'Readiness' -Message "readiness: $($readiness.State)"
                # Unreachable: preparing cannot help; the preflight of Install-NexusNode reports it with a Fix.
                if ($readiness.State -in 'Ready', 'Unreachable') {
                    continue
                }

                $missing = if ($readiness.State -eq 'NeedsKey') { 'it does not know the key yet' } else { "sudo asks $($hostInfo.User) for a password" }
                if ($WhatIfPreference) {
                    Write-Warning "$($hostInfo.Name) is not prepared yet ($missing): Add-NexusNode would first prepare it with the password of $($hostInfo.User)."
                    continue
                }
                if (-not $loginPassword) {
                    # The panel's runner, CI or a script: nobody can answer. The preflight then says what is missing.
                    if (-not (Test-NexusInteractive)) {
                        Write-NexusLog -Context $run -HostName $hostInfo.Name -Step 'Prepare' -Level Warning -Message 'not prepared: no password given, and nobody can be asked'
                        continue
                    }
                    $answer = Read-NexusAnswer -Prompt "$($hostInfo.Name) is not prepared for NexusFleet yet ($missing). Prepare it now with the password of $($hostInfo.User)" -Choice 'yes', 'no' -Default 'yes'
                    if ($answer -ne 'yes') {
                        Write-NexusLog -Context $run -HostName $hostInfo.Name -Step 'Prepare' -Message 'not prepared: the user said no'
                        continue
                    }
                    # Asked once: the same password is used for the other machines of this call. Redacted from now on.
                    $loginPassword = Read-NexusAnswer -Prompt "Password of $($hostInfo.User) on $($hostInfo.Address)" -AsSecureString
                    Add-NexusLogSecret -Context $run -Secret ([System.Net.NetworkCredential]::new('', $loginPassword).Password)
                }
                if (-not $PSCmdlet.ShouldProcess($hostInfo.Name, "Prepare for NexusFleet: add the key, sudo without a password for $($hostInfo.User)")) {
                    continue
                }

                $key = if ($hostInfo.KeyFile) { Get-NexusSshKey -KeyFile $hostInfo.KeyFile } else { Get-NexusSshKey }
                $hostInfo.KeyFile = $key.KeyFile
                $bootstrap = @{ HostInfo = $hostInfo; Config = $config; Password = $loginPassword; PublicKey = $key.PublicKey }
                if ($SudoPassword) {
                    $bootstrap.SudoPassword = $SudoPassword
                }
                $prepared = Invoke-NexusHostBootstrap @bootstrap
                if ($prepared.Success) {
                    Write-NexusLog -Context $run -HostName $hostInfo.Name -Step 'Prepare' -Message "prepared: $($prepared.Detail)"
                    Write-Verbose "Prepared $($hostInfo.Name): $($prepared.Detail)"
                }
                else {
                    Write-NexusLog -Context $run -HostName $hostInfo.Name -Step 'Prepare' -Level Error -Message "could not prepare: $($prepared.Error)"
                    Write-Warning "Could not prepare $($hostInfo.Name): $($prepared.Error)"
                }
            }

            # Exactly Install-NexusNode, with only the parameters that were given. -WhatIf and -Confirm reach it by themselves
            # ($WhatIfPreference and $ConfirmPreference are inherited).
            $install = @{}
            foreach ($key in $agentSecrets.Keys) {
                $install[$key] = $agentSecrets[$key]
            }
            if ($PSBoundParameters.ContainsKey('ThrottleLimit')) {
                $install.ThrottleLimit = $ThrottleLimit
            }
            $results = @($list.Hosts | Install-NexusNode @install)

            # Record the hosts that are now nodes, so status, drift and removal know them later (K21).
            $installed = @($results | Where-Object { $_.Success -and -not $_.PlanOnly } | ForEach-Object { $_.Host })
            if ($installed.Count -gt 0 -and $PSCmdlet.ShouldProcess('your NexusFleet inventory (inventory.json in the user folder)', "Record $($installed -join ', ')")) {
                $inventoryPath = Save-NexusUserInventory -HostInfo @($list.Hosts | Where-Object Name -In $installed)
                Write-NexusLog -Context $run -Message "Recorded $($installed -join ', ') in $inventoryPath"
                Write-Verbose "Recorded $($installed -join ', ') in $inventoryPath"
            }
        }
        finally {
            $script:NexusActiveRun = $callerRun
        }

        # One result per host, each on its own (not the array as one object).
        foreach ($result in $results) {
            $result
        }
    }
}
