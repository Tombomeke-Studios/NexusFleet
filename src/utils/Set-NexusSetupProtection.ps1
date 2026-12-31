function Set-NexusSetupProtection {
    <#
    .SYNOPSIS
    Offers, in the guided setup, to encrypt the traffic of the nodes where that does not happen by itself.

    .DESCRIPTION
    Part of step 4 of Start-NexusFleetSetup, asked once per way the panel reaches a machine (K52). One question, yes by
    default: encrypt every agent's connection to the broker (Broker.Tls, K53) and, for a direct machine, NexusInfra's
    calls to the agent (Agent.Proxy.Tls, K34). The second one happens by itself with a NexusInfra that takes the CA
    through its API (K54). The rest takes a few files on the NexusInfra server, which only its administrator can put
    there: this writes them, and offers to put them there over ssh (Install-NexusSetupServerFile, K55). When that is not
    possible or not wanted, it shows the commands and waits.

    The choice is saved in config.psd1 of the user folder, so it counts for every node from then on. With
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

    # Caddy speaks https only when it is there; the broker is there for every node.
    $agentTls = $Direct -and $proxy.Enabled -and -not $proxy.Tls.Enabled
    $brokerTls = -not $Config.Broker.Tls
    # Without an address for the broker there is nothing to make a certificate for; the check of the machine says that.
    $hasAddress = -not (Test-NexusLoopbackHost -Name $Config.Broker.Host)
    if ($hasAddress -and ($agentTls -or $brokerTls)) {
        Write-NexusSetupMessage -Message '  The machine and NexusInfra send each other passwords and tokens. Without encryption, someone on the network in between can read them.'
        $encrypt = Read-NexusAnswer -Prompt 'Encrypt that traffic' -Choice 'yes', 'no' -Default 'yes'
        if ($encrypt -eq 'yes' -and $PSCmdlet.ShouldProcess('the folder for-nexusinfra in the user folder', 'Write the TLS files for the NexusInfra server')) {
            $folder = Join-Path -Path (Get-NexusUserFolder) -ChildPath 'for-nexusinfra'
            $null = Export-NexusFleetCertificate -ServerFolder $folder -BrokerHost $Config.Broker.Host
            $done = 'no'
            if ($Config.ControlPlane.Host -and $Config.ControlPlane.EnvFile) {
                $done = Install-NexusSetupServerFile -Config $Config -Folder $folder
            }
            if ($done -eq 'no') {
                $commands = Get-NexusServerFileCommand -Config $Config -Folder $folder
                Write-NexusSetupMessage -Message "  The files for the NexusInfra server are in $folder. Two commands:"
                Write-NexusSetupMessage -Message '  1. Copy them to that server, next to its docker-compose.yml and .env:'
                Write-NexusSetupMessage -Message "       $($commands.Copy)"
                Write-NexusSetupMessage -Message '     (Is there a docker-compose.override.yml already? Do not replace it: add these lines to it.)'
                Write-NexusSetupMessage -Message '  2. On that server, in that folder (the broker restarts, the game servers keep running):'
                Write-NexusSetupMessage -Message "       $($commands.Apply)"
                Write-NexusSetupMessage -Message '     (A COMPOSE_FILE line in the .env needs one more change: docs/security.md#tls-to-the-agent-proxy.)'
                $done = Read-NexusAnswer -Prompt 'Done on the NexusInfra server (later: install without encryption for now)' -Choice 'yes', 'later' -Default 'yes'
            }
            Write-NexusSetupMessage -Message '  A firewall in front of that server must let the machine in on port 5671.'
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
    Get-NexusConfig
}
