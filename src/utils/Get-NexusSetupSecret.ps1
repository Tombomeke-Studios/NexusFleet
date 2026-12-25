function Get-NexusSetupSecret {
    <#
    .SYNOPSIS
    Finds the node agent's secrets for the guided setup, asking only what it cannot read itself.

    .DESCRIPTION
    Step 3 of Start-NexusFleetSetup. First the .env whose place is remembered (K23). Else it asks where the file is: on
    the panel's server (read over ssh), on this computer, or type the three values. Only the place is remembered, never
    the values; typed values can be stored with Set-NexusAgentSecret. Every value found is hidden from the log.

    Returns a hashtable with RabbitMqUrl and InternalApiToken, both a SecureString: the names of Install-NexusNode's
    parameters. With -WhatIf (inherited from the setup) the place of the file is not remembered (#280).

    .PARAMETER Config
    The configuration, read after the connection was made, so Broker.Host follows the panel's address.

    .PARAMETER RunContext
    The run of the setup, whose log must never show the secrets.

    .PARAMETER CanStore
    This computer can store secrets, so typed values may be offered for storing.

    .EXAMPLE
    $secrets = Get-NexusSetupSecret -Config $config -RunContext $run -CanStore
    Install-NexusNode -InputObject $hosts @secrets
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [hashtable]$Config,

        [Parameter(Mandatory)]
        [PSTypeName('NexusFleet.RunContext')]
        [pscustomobject]$RunContext,

        [switch]$CanStore
    )

    $rabbitMqUrl = $null
    $internalApiToken = $null
    if ($Config.ControlPlane.EnvFile) {
        try {
            $read = Get-NexusControlPlaneSecret -Config $Config
            Assert-NexusBrokerUrl -Url $read.RabbitMqUrl -ExpectedHost $Config.Broker.Host
            $rabbitMqUrl = $read.RabbitMqUrl
            $internalApiToken = $read.InternalApiToken
            Write-NexusSetupMessage -Message "  Read them from the .env you set before ($($Config.ControlPlane.EnvFile))."
        }
        catch {
            Write-NexusSetupMessage -Message "  $($_.Exception.Message)"
        }
    }
    $panelHost = ([uri]$Config.Api.BaseUrl).Host
    while (-not $rabbitMqUrl) {
        $source = Read-NexusAnswer -Prompt "Where is NexusInfra's .env: on the panel's server (server), on this computer (here), or type the three values (type)" `
            -Choice 'server', 'here', 'type' -Default 'server'

        if ($source -eq 'type') {
            $brokerUser = Read-NexusAnswer -Prompt 'Broker user (RABBITMQ_USER in the .env)' -Default 'nexusinfra'
            $brokerPassword = Read-NexusAnswer -Prompt 'Broker password (RABBITMQ_PASS in the .env)' -AsSecureString
            $typedToken = Read-NexusAnswer -Prompt 'INTERNAL_API_TOKEN (in the .env)' -AsSecureString
            foreach ($typed in $brokerPassword, $typedToken) {
                if ($typed) { Add-NexusLogSecret -Context $RunContext -Secret ([System.Net.NetworkCredential]::new('', $typed).Password) }
            }
            if (-not $brokerUser -or $null -eq $brokerPassword -or $brokerPassword.Length -eq 0 -or $null -eq $typedToken -or $typedToken.Length -eq 0) {
                Write-NexusSetupMessage -Message '  All three are needed. Open the .env on the panel''s server and copy them from there.'
                continue
            }
            $url = ConvertTo-NexusBrokerUrl -User $brokerUser -Password $brokerPassword -BrokerHost $Config.Broker.Host -Port $Config.Broker.Port -Tls:($Config.Broker.Tls -eq $true)
            try {
                Assert-NexusBrokerUrl -Url $url -ExpectedHost $Config.Broker.Host
            }
            catch {
                Write-NexusSetupMessage -Message "  $($_.Exception.Message)"
                continue
            }
            $rabbitMqUrl = $url
            $internalApiToken = $typedToken
            # Typed values are a manual override: offered for storing, so the next run does not ask again.
            if ($CanStore) {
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
            $read = Get-NexusControlPlaneSecret -Config $Config -ControlPlane $place
            Assert-NexusBrokerUrl -Url $read.RabbitMqUrl -ExpectedHost $Config.Broker.Host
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
        Add-NexusLogSecret -Context $RunContext -Secret $item
    }

    @{ RabbitMqUrl = $rabbitMqUrl; InternalApiToken = $internalApiToken }
}
