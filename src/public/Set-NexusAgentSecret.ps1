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

    .PARAMETER BrokerUser
    The broker user (RABBITMQ_USER in the control plane's .env). Asked when not given, with 'nexusinfra' as default.

    .PARAMETER BrokerPassword
    The broker password (RABBITMQ_PASS in the control plane's .env), as a SecureString. Asked (hidden) when not given.

    .PARAMETER InternalApiToken
    NexusInfra's INTERNAL_API_TOKEN (in the control plane's .env), as a SecureString. Asked (hidden) when not given.

    .EXAMPLE
    Set-NexusAgentSecret

    Asks the broker user, the broker password and the INTERNAL_API_TOKEN, builds the broker URL and stores both secrets.

    .EXAMPLE
    Set-NexusAgentSecret -BrokerUser nexusinfra -BrokerPassword $brokerPassword -InternalApiToken $internalToken

    Stores the secrets without asking anything (for a script); both secrets are SecureStrings already.

    .EXAMPLE
    Set-NexusAgentSecret -WhatIf

    Asks the three values and checks the broker URL, but stores nothing.

    .INPUTS
    None. Set-NexusAgentSecret does not take pipeline input.

    .OUTPUTS
    NexusFleet.AgentSecret
    BrokerHost, BrokerPort, BrokerUser, Store (File or SecretManagement), Saved (false with -WhatIf), RunId. Never a
    secret.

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
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([pscustomobject])]
    param(
        [ValidatePattern('^[^\s<>]+$')]
        [string]$BrokerUser,

        [securestring]$BrokerPassword,

        [securestring]$InternalApiToken
    )

    $config = Get-NexusConfig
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
