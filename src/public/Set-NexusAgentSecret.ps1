function Set-NexusAgentSecret {
    <#
    .SYNOPSIS
    Stores the two secrets the node agent needs, asking for each part separately and building the broker URL itself.

    .DESCRIPTION
    Every NexusInfra node agent needs two secrets of the control plane: the broker URL (RABBITMQ_URL, with the broker
    user and password in it) and the INTERNAL_API_TOKEN. Install-NexusNode reads them from where this cmdlet stores
    them, so you only do this once (and again after changing a password on the control plane).

    You never put the URL together yourself (F6 in docs/verbeterplan.md). Set-NexusAgentSecret asks:

      Broker user          RABBITMQ_USER in NexusInfra's .env (the installer makes 'nexusinfra')
      Broker password      RABBITMQ_PASS, typed hidden
      INTERNAL_API_TOKEN   typed hidden

    and builds amqp://<user>:<password>@<Broker.Host>:<Broker.Port> (amqps:// with Broker.Tls) from the config, with the user and password
    URL-encoded (a password with @ or : stays one password). The result is checked like every broker URL (no < or >
    of an example, a user and a password) before anything is stored.

    Only what is not given as a parameter is asked. With all three parameters it never asks anything, so scripts and
    other tools can call it. The secrets are stored where Secrets.Store in the config says (K20): by default ('Auto') on
    Windows in a file in your user folder that only your Windows account can decrypt, on Linux and macOS with
    SecretManagement.
    They never appear in the output or in a log. -WhatIf checks everything and stores nothing.

    For Platform Portainer (docs/connectors.md) the agent has one secret instead: the AGENT_SECRET that the Portainer
    server and every Portainer agent share. Store it with -AgentSecret; it is kept under Portainer.AgentSecretName.

    .PARAMETER BrokerUser
    The broker user (RABBITMQ_USER in the control plane's .env). Asked when not given, with 'nexusinfra' as default.

    .PARAMETER BrokerPassword
    The broker password (RABBITMQ_PASS in the control plane's .env), as a SecureString. Asked (hidden) when not given.

    .PARAMETER InternalApiToken
    NexusInfra's INTERNAL_API_TOKEN (in the control plane's .env), as a SecureString. Asked (hidden) when not given.

    .PARAMETER AgentSecret
    Only for Platform Portainer: the AGENT_SECRET of the Portainer server, as a SecureString. Nothing else is asked or
    stored. Not together with the three NexusInfra parameters.

    .EXAMPLE
    Set-NexusAgentSecret

    Asks the broker user, the broker password and the INTERNAL_API_TOKEN, builds the broker URL and stores both secrets.

    .EXAMPLE
    Set-NexusAgentSecret -BrokerUser nexusinfra -BrokerPassword $brokerPassword -InternalApiToken $internalToken

    Stores the secrets without asking anything (for a script); both secrets are SecureStrings already.

    .EXAMPLE
    Set-NexusAgentSecret -WhatIf

    Asks the three values and checks the broker URL, but stores nothing.

    .EXAMPLE
    Set-NexusAgentSecret -AgentSecret (Read-Host -AsSecureString -Prompt 'AGENT_SECRET of the Portainer server')

    For Platform Portainer: stores the AGENT_SECRET that Install-NexusNode gives every Portainer agent.

    .INPUTS
    None. Set-NexusAgentSecret does not take pipeline input.

    .OUTPUTS
    NexusFleet.AgentSecret
    BrokerHost, BrokerPort, BrokerUser, Store (File or SecretManagement), Saved (false with -WhatIf), RunId. Never a
    secret. With -AgentSecret the three broker properties are empty.

    .NOTES
    Error ids: NexusFleet.AgentSecretEmpty (nothing typed for a secret), NexusFleet.BrokerUrlInvalid,
    NexusFleet.SecretFileUnsupported, NexusFleet.SecretManagementMissing and NexusFleet.TokenNotSaved (storing failed).
    The broker host and port come from Broker.Host and Broker.Port in the config: the address the nodes reach the
    broker on. The names of the stored secrets are Agent.SecretNames.
    Logs: logs/<RunId>/run.log in your NexusFleet user folder, one line with what was stored (never the values).

    .LINK
    https://github.com/Tombomeke-Studios/NexusFleet/blob/dev/docs/user-guide.md#set-nexusagentsecret

    .LINK
    about_NexusFleet

    .LINK
    Install-NexusNode

    .LINK
    Connect-NexusInfra
    #>
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'NexusInfra')]
    [OutputType([pscustomobject])]
    param(
        [Parameter(ParameterSetName = 'NexusInfra')]
        [ValidatePattern('^[^\s<>]+$')]
        [string]$BrokerUser,

        [Parameter(ParameterSetName = 'NexusInfra')]
        [securestring]$BrokerPassword,

        [Parameter(ParameterSetName = 'NexusInfra')]
        [securestring]$InternalApiToken,

        [Parameter(Mandatory, ParameterSetName = 'Portainer')]
        [securestring]$AgentSecret
    )

    $config = Get-NexusConfig

    # Portainer (K28): one secret, given, so nothing is asked.
    if ($PSCmdlet.ParameterSetName -eq 'Portainer') {
        if ($AgentSecret.Length -eq 0) {
            $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                    [System.ArgumentException]::new('The AGENT_SECRET is empty; nothing was stored.'),
                    'NexusFleet.AgentSecretEmpty', 'InvalidArgument', 'AGENT_SECRET'))
        }
        $store = Get-NexusSecretStore -Store $config.Secrets.Store
        $run = Initialize-NexusRunContext -LogRoot $config.Log.Directory -KeepRuns $config.Log.KeepRuns -Secret ([System.Net.NetworkCredential]::new('', $AgentSecret).Password)
        $name = $config.Portainer.AgentSecretName
        $saved = $false
        if ($PSCmdlet.ShouldProcess($name, "Store the Portainer AGENT_SECRET ($store)")) {
            Save-NexusStoredToken -SecretName $name -Token $AgentSecret -Label 'AGENT_SECRET'
            $saved = $true
        }
        Write-NexusLog -Context $run -Message ('Portainer AGENT_SECRET ' + $(if ($saved) { "stored as $name ($store)" } else { 'checked, not stored (-WhatIf)' }))
        return [pscustomobject]@{
            PSTypeName = 'NexusFleet.AgentSecret'
            BrokerHost = $null
            BrokerPort = $null
            BrokerUser = $null
            Store      = $store
            Saved      = $saved
            RunId      = $run.RunId
        }
    }
    $brokerHost = $config.Broker.Host
    $brokerPort = $config.Broker.Port

    # Only what was not passed is asked; with every parameter given, nothing is.
    if (-not $BrokerUser) {
        $BrokerUser = Read-NexusAnswer -Prompt "Broker user (RABBITMQ_USER in NexusInfra's .env)" -Default 'nexusinfra'
    }
    if (-not $BrokerPassword) {
        $BrokerPassword = Read-NexusAnswer -Prompt 'Broker password (RABBITMQ_PASS)' -AsSecureString
    }
    if (-not $InternalApiToken) {
        $InternalApiToken = Read-NexusAnswer -Prompt 'INTERNAL_API_TOKEN' -AsSecureString
    }
    foreach ($entry in @(@{ Name = 'broker password'; Value = $BrokerPassword }, @{ Name = 'INTERNAL_API_TOKEN'; Value = $InternalApiToken })) {
        if ($null -eq $entry.Value -or $entry.Value.Length -eq 0) {
            $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                    [System.ArgumentException]::new("Nothing was entered for the $($entry.Name); nothing was stored."),
                    'NexusFleet.AgentSecretEmpty', 'InvalidArgument', $entry.Name))
        }
    }

    # The URL, with user and password encoded: a password with @, : or / would otherwise break it in two.
    $secureUrl = ConvertTo-NexusBrokerUrl -User $BrokerUser -Password $BrokerPassword -BrokerHost $brokerHost -Port $brokerPort -Tls:($config.Broker.Tls -eq $true)
    Assert-NexusBrokerUrl -Url $secureUrl -ExpectedHost $brokerHost

    # The plain texts are only used so the log can redact them.
    $password = [System.Net.NetworkCredential]::new('', $BrokerPassword).Password
    $url = [System.Net.NetworkCredential]::new('', $secureUrl).Password
    $hostPart = if ($brokerHost -match ':') { "[$brokerHost]" } else { $brokerHost }

    $store = Get-NexusSecretStore -Store $config.Secrets.Store
    $plainToken = [System.Net.NetworkCredential]::new('', $InternalApiToken).Password
    $run = Initialize-NexusRunContext -LogRoot $config.Log.Directory -KeepRuns $config.Log.KeepRuns -Secret $password, $url, $plainToken

    $names = $config.Agent.SecretNames
    $saved = $false
    if ($PSCmdlet.ShouldProcess("$($names.RabbitMqUrl) and $($names.InternalApiToken)", "Store the agent's secrets ($store)")) {
        Save-NexusStoredToken -SecretName $names.RabbitMqUrl -Token $secureUrl -Label 'broker URL (RABBITMQ_URL)'
        Save-NexusStoredToken -SecretName $names.InternalApiToken -Token $InternalApiToken -Label 'INTERNAL_API_TOKEN'
        $saved = $true
    }
    Write-NexusLog -Context $run -Message ("Agent secrets for broker $($hostPart):$brokerPort as user $BrokerUser " +
        $(if ($saved) { "stored ($store)" } else { 'checked, not stored (-WhatIf)' }))

    [pscustomobject]@{
        PSTypeName = 'NexusFleet.AgentSecret'
        BrokerHost = $brokerHost
        BrokerPort = $brokerPort
        BrokerUser = $BrokerUser
        Store      = $store
        Saved      = $saved
        RunId      = $run.RunId
    }
}
