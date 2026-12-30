function Set-NexusSetupProtection {
    <#
    .SYNOPSIS
    Offers, in the guided setup, to close the agent's port and to encrypt the traffic of the nodes.

    .DESCRIPTION
    Part of step 4 of Start-NexusFleetSetup, asked once per way the panel reaches a machine (K52). Two questions, both
    yes by default:
    1. Only for a direct machine: put Caddy in front of the agent (Agent.Proxy, K33), so only the NexusInfra server gets in. It proposes that
       server's address, which the installation then proves: when it is wrong, NexusInfra cannot reach the agent, and
       the machine is put back as it was.
    2. Encrypt the traffic: every agent's connection to the broker (Broker.Tls, K53), and for a direct machine also
       NexusInfra's calls to the agent (Agent.Proxy.Tls, K34; only with Caddy). That takes a few files on the
       NexusInfra server, which only its administrator can put there: this writes them, shows the commands and waits.

    The choices are saved in config.psd1 of the user folder, so they count for every node from then on. With
    -WhatIf (inherited from the setup) nothing is written.

    Returns the config to go on with: read again when something was saved, else the one given.

    .PARAMETER Config
    The configuration (Get-NexusConfig).

    .PARAMETER Direct
    The panel reaches the machine directly, so the agent's own port matters too.

    .EXAMPLE
    $config = Set-NexusSetupProtection -Config $config -Direct
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [hashtable]$Config,

        [switch]$Direct
    )

    $proxy = $Config.Agent.Proxy
    $setting = @{}

    $caddy = [bool]$proxy.Enabled
    if ($Direct -and -not $caddy) {
        Write-NexusSetupMessage -Message "  The agent listens on port $($Config.Agent.Port), for everyone who can reach the machine. NexusFleet can put Caddy in front of it, so only your NexusInfra server gets in."
        $protect = Read-NexusAnswer -Prompt 'Let only the NexusInfra server reach the agent' -Choice 'yes', 'no' -Default 'yes'
        if ($protect -eq 'no') {
            Write-NexusSetupMessage -Message '  The port stays open. You can turn this on later: run this setup again, or see docs/security.md.'
        }
        $caddy = $protect -eq 'yes'
    }
    if ($caddy -and $Direct -and -not $proxy.Enabled) {
        # The control plane's own address when it is known: the panel's name can be a proxy such as Cloudflare.
        $server = @($Config.ControlPlane.Host, $Config.Broker.Host) | Where-Object { $_ -and -not (Test-NexusLoopbackHost -Name $_) } | Select-Object -First 1
        $proposal = Resolve-NexusAddress -Name "$server"
        Write-NexusSetupMessage -Message '  Which IP address does the NexusInfra server have, as this machine sees it? On the same network its local address, over the internet its public address.'
        $address = Read-NexusAnswer -Prompt 'IP address of the NexusInfra server' -Default $proposal
        while (-not (Test-NexusAddressRange -Value $address)) {
            Write-NexusSetupMessage -Message '  That is not an IP address, e.g. 192.168.1.10 (or a range such as 192.168.1.0/24).'
            $address = Read-NexusAnswer -Prompt 'IP address of the NexusInfra server' -Default $proposal
        }
        $setting['Agent.Proxy.Enabled'] = $true
        $setting['Agent.Proxy.AllowFrom'] = @($address)
    }

    # Caddy speaks https only when it is there; the broker is there for every node.
    $agentTls = $Direct -and $caddy -and -not $proxy.Tls.Enabled
    $brokerTls = -not $Config.Broker.Tls
    # Without an address for the broker there is nothing to make a certificate for; the check of the machine says that.
    $hasAddress = -not (Test-NexusLoopbackHost -Name $Config.Broker.Host)
    if ($hasAddress -and ($agentTls -or $brokerTls)) {
        Write-NexusSetupMessage -Message '  The machine and NexusInfra send each other passwords and tokens. Without encryption, someone on the network in between can read them.'
        $encrypt = Read-NexusAnswer -Prompt 'Encrypt that traffic (two commands for the NexusInfra server)' -Choice 'yes', 'no' -Default 'yes'
        if ($encrypt -eq 'yes' -and $PSCmdlet.ShouldProcess('the folder for-nexusinfra in the user folder', 'Write the TLS files for the NexusInfra server')) {
            $folder = Join-Path -Path (Get-NexusUserFolder) -ChildPath 'for-nexusinfra'
            $null = Export-NexusFleetCertificate -ServerFolder $folder -BrokerHost $Config.Broker.Host
            $commands = Get-NexusServerFileCommand -Config $Config -Folder $folder
            Write-NexusSetupMessage -Message "  The files for the NexusInfra server are in $folder. Two commands:"
            Write-NexusSetupMessage -Message '  1. Copy them to that server, next to its docker-compose.yml and .env:'
            Write-NexusSetupMessage -Message "       $($commands.Copy)"
            Write-NexusSetupMessage -Message '     (Is there a docker-compose.override.yml already? Do not replace it: add these lines to it.)'
            Write-NexusSetupMessage -Message '  2. On that server, in that folder (the broker restarts, the game servers keep running):'
            Write-NexusSetupMessage -Message "       $($commands.Apply)"
            Write-NexusSetupMessage -Message '     (A COMPOSE_FILE line in the .env needs one more change: docs/security.md#tls-to-the-agent-proxy.)'
            Write-NexusSetupMessage -Message '  A firewall in front of that server must let the machine in on port 5671.'
            $done = Read-NexusAnswer -Prompt 'Done on the NexusInfra server (later: install without encryption for now)' -Choice 'yes', 'later' -Default 'yes'
            if ($done -eq 'later') {
                Write-NexusSetupMessage -Message '  Not encrypted yet. Run the two commands when you can, then this setup again.'
            }
            elseif ($brokerTls) {
                $setting['Broker.Tls'] = $true
                $setting['Broker.Port'] = 5671
            }
            if ($done -eq 'yes' -and $agentTls) {
                $setting['Agent.Proxy.Tls.Enabled'] = $true
            }
        }
    }

    if ($setting.Count -eq 0) {
        return $Config
    }
    if (-not $PSCmdlet.ShouldProcess('your NexusFleet settings (config.psd1 in the user folder)', 'Protect the nodes')) {
        Write-NexusSetupMessage -Message '  Not turned on (-WhatIf): the plan below is without it.'
        return $Config
    }
    $path = Save-NexusUserConfig -Setting $setting
    Write-NexusSetupMessage -Message "  Turned on for every node, and saved in $path. Nodes you already have follow with Sync-NexusFleet."
    if ($setting['Agent.Proxy.Enabled']) {
        Write-NexusSetupMessage -Message "  Is there a cloud firewall? Let $address in on port $($proxy.Port), and close port $($Config.Agent.Port)."
    }
    Get-NexusConfig
}
