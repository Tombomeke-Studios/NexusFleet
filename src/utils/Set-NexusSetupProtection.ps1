function Set-NexusSetupProtection {
    <#
    .SYNOPSIS
    Offers, in the guided setup, to close the agent's port and to encrypt its traffic.

    .DESCRIPTION
    Part of step 4 of Start-NexusFleetSetup, asked once, for the first machine the panel reaches directly (K52). Two
    questions, both yes by default:
    1. Put Caddy in front of the agent (Agent.Proxy, K33), so only the NexusInfra server gets in. It proposes that
       server's address, which the installation then proves: when it is wrong, NexusInfra cannot reach the agent, and
       the machine is put back as it was.
    2. Encrypt the traffic (Agent.Proxy.Tls, K34). NexusInfra must trust NexusFleet's certificates first, and only its
       administrator can arrange that: this writes the two files and shows the commands, and waits for the answer.

    The choices are saved in config.psd1 of the user folder, so they count for every direct node from then on. With
    -WhatIf (inherited from the setup) nothing is written.

    Returns the config to go on with: read again when something was saved, else the one given.

    .PARAMETER Config
    The configuration (Get-NexusConfig).

    .EXAMPLE
    $config = Set-NexusSetupProtection -Config $config
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [hashtable]$Config
    )

    $proxy = $Config.Agent.Proxy
    $setting = @{}

    if (-not $proxy.Enabled) {
        Write-NexusSetupMessage -Message "  The agent listens on port $($Config.Agent.Port), for everyone who can reach the machine. NexusFleet can put Caddy in front of it, so only your NexusInfra server gets in."
        $protect = Read-NexusAnswer -Prompt 'Let only the NexusInfra server reach the agent' -Choice 'yes', 'no' -Default 'yes'
        if ($protect -eq 'no') {
            Write-NexusSetupMessage -Message '  The port stays open. You can turn this on later: run this setup again, or see docs/security.md.'
            return $Config
        }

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

    if (-not $proxy.Tls.Enabled) {
        Write-NexusSetupMessage -Message '  NexusInfra sends the agent a token with every request. Without encryption, someone on the network in between can read it.'
        $encrypt = Read-NexusAnswer -Prompt 'Encrypt that traffic (one step on the NexusInfra server)' -Choice 'yes', 'no' -Default 'yes'
        if ($encrypt -eq 'yes' -and $PSCmdlet.ShouldProcess('the folder for-nexusinfra in the user folder', 'Write the certificate and compose file for the NexusInfra server')) {
            $folder = Export-NexusOrchestratorTrust
            Write-NexusSetupMessage -Message "  NexusInfra must trust NexusFleet's certificates first. The two files for that are in $folder."
            Write-NexusSetupMessage -Message '  1. Copy both to the NexusInfra server, next to its docker-compose.yml and .env:'
            Write-NexusSetupMessage -Message "       $(Get-NexusTrustCopyCommand -Config $Config -Folder $folder)"
            Write-NexusSetupMessage -Message '     (Is there a docker-compose.override.yml already? Do not replace it: add these lines to it.)'
            Write-NexusSetupMessage -Message '  2. On that server, in that folder: docker compose up -d orchestrator'
            Write-NexusSetupMessage -Message '     (A COMPOSE_FILE line in the .env needs one more change: docs/security.md#tls-to-the-agent-proxy.)'
            $done = Read-NexusAnswer -Prompt 'Done on the NexusInfra server (later: install without encryption for now)' -Choice 'yes', 'later' -Default 'yes'
            if ($done -eq 'yes') {
                $setting['Agent.Proxy.Tls.Enabled'] = $true
            }
            else {
                Write-NexusSetupMessage -Message '  Not encrypted yet. Do the two steps when you can, then run this setup again.'
            }
        }
    }

    if ($setting.Count -eq 0) {
        return $Config
    }
    if (-not $PSCmdlet.ShouldProcess('your NexusFleet settings (config.psd1 in the user folder)', 'Protect the agent of every direct node')) {
        Write-NexusSetupMessage -Message '  Not turned on (-WhatIf): the plan below is without it.'
        return $Config
    }
    $path = Save-NexusUserConfig -Setting $setting
    Write-NexusSetupMessage -Message "  Turned on for every direct node, and saved in $path. Direct nodes you already have follow with Sync-NexusFleet."
    if ($setting['Agent.Proxy.Enabled']) {
        Write-NexusSetupMessage -Message "  Is there a cloud firewall? Let $address in on port $($proxy.Port), and close port $($Config.Agent.Port)."
    }
    Get-NexusConfig
}
