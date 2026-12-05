function Connect-NexusFleet {
    <#
    .SYNOPSIS
    Connects NexusFleet to the API of a platform (NexusInfra, ...) with an API token and checks that the token may
    manage nodes.

    .DESCRIPTION
    Every other NexusFleet cmdlet that talks to the platform (Install-NexusNode, Get-NexusFleetStatus, ...) needs
    this connection first. Connect-NexusFleet checks the token before anything else happens, so a missing right
    shows up now and not halfway through an installation. How it checks is the platform's own business: the
    connector's Connect operation (docs/connectors.md). For NexusInfra:

      GET /me     the account behind the token must be a platform administrator (role admin or owner)
      GET /users  the token must have the admin scope
      GET /config the features of this control plane, e.g. agent-link; an older NexusInfra lists none

    -Platform must be the platform of the config (the key Platform), because every cmdlet after this one uses the
    config's connector. A different one stops with NexusFleet.PlatformMismatch: set Platform in
    config/nexusinfra.local.psd1 first.

    Without -Token, the token is read from SecretManagement (stored earlier with -Save). The connection (platform,
    address, token as a SecureString, account and API settings) is kept for the rest of this PowerShell session. The
    output shows the connection, never the token, and the run's log (logs/<RunId>/run.log) never contains the token.

    The token is only sent over plain http:// to this machine (localhost); for another http:// address set
    Api.AllowUnencryptedHttp = $true in config/nexusinfra.local.psd1, which is meant for a trusted lab network only.
    Connect-NexusFleet then warns once for the whole session; the cmdlets after it do not warn again.

    .PARAMETER Platform
    The platform to connect to, e.g. NexusInfra. Default: the config key Platform. A platform no connector has stops
    with NexusFleet.UnknownPlatform.

    .PARAMETER BaseUrl
    The address of the platform's API, e.g. https://panel.example.com or http://localhost:9400. Default:
    Api.BaseUrl from the config.

    .PARAMETER Token
    The API token as a SecureString, e.g. from Read-Host -AsSecureString. For NexusInfra: created in the panel by a
    platform administrator, with the scopes write and admin. Default: the token stored earlier with -Save.

    .PARAMETER Save
    Also store the token with SecretManagement (in the default vault, under Api.SecretName), so a later session
    connects without -Token. Supports -WhatIf.

    .EXAMPLE
    Connect-NexusFleet -Platform NexusInfra -Token (Read-Host -AsSecureString 'API token') -Save

    Asks for the token, checks it against the NexusInfra panel from the config, and stores it for next time.

    .EXAMPLE
    Connect-NexusFleet

    Connects to the platform of the config with the token stored earlier with -Save.

    .EXAMPLE
    Connect-NexusFleet -BaseUrl 'https://panel.example.com' -Token $token

    Connects to another address than the one in the config, with a token already in $token.

    .INPUTS
    None. Connect-NexusFleet does not take pipeline input.

    .OUTPUTS
    NexusFleet.Connection
    Platform, BaseUrl, User (the account), PlatformRole, TokenSaved (did -Save store it), RunId (of the log).

    .NOTES
    Error ids: NexusFleet.PlatformMismatch (-Platform is not the config's platform), NexusFleet.UnknownPlatform,
    NexusFleet.TokenNotStored (no -Token and nothing stored), NexusFleet.SecretManagementMissing, the errors of the
    platform's check (NexusInfra: NexusFleet.NotPlatformAdmin, NexusFleet.TokenMissingAdminScope), and the NexusApi.*
    errors of the API client (Unauthorized for a wrong or expired token, Unreachable when the API does not answer).
    Connect-NexusInfra is the short form for NexusInfra.

    .LINK
    https://github.com/Tombomeke-Studios/NexusFleet/blob/dev/docs/user-guide.md#connect-nexusfleet

    .LINK
    about_NexusFleet

    .LINK
    Connect-NexusInfra

    .LINK
    Get-NexusFleetStatus
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([pscustomobject])]
    param(
        [ValidatePattern('^[A-Za-z][A-Za-z0-9]*$')]
        [string]$Platform,

        [ValidatePattern('^https?://\S+$')]
        [string]$BaseUrl,

        [securestring]$Token,

        [switch]$Save
    )

    $config = Get-NexusConfig
    if (-not $Platform) {
        $Platform = $config.Platform
    }
    # Every cmdlet after this one uses the connector of the config, so the connection must be to that platform.
    if ($config.Platform -and $config.Platform -ne $Platform) {
        $message = "Connect-NexusFleet -Platform $Platform, but the config says Platform = '$($config.Platform)'. " +
        "Set Platform = '$Platform' in config/nexusinfra.local.psd1 first, so every cmdlet uses the same platform."
        $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                [System.InvalidOperationException]::new($message), 'NexusFleet.PlatformMismatch', 'InvalidArgument', $Platform))
    }
    if (-not $BaseUrl) {
        $BaseUrl = $config.Api.BaseUrl
    }
    if (-not $Token) {
        $Token = Get-NexusStoredToken -SecretName $config.Api.SecretName
    }

    # The plain text is only used so the log can redact it.
    $run = Initialize-NexusRunContext -LogRoot $config.Log.Directory -KeepRuns $config.Log.KeepRuns -Secret ([System.Net.NetworkCredential]::new('', $Token).Password)
    Write-NexusLog -Context $run -Message "Connecting to $Platform at $BaseUrl"

    $api = @{
        BaseUrl              = $BaseUrl
        Token                = $Token
        TimeoutSeconds       = $config.Api.TimeoutSeconds
        RetryCount           = $config.Api.RetryCount
        AllowUnencryptedHttp = [bool]$config.Api.AllowUnencryptedHttp
    }

    # The one warning of the session about a token over plain http:// to another machine (K5). Invoke-NexusApi
    # sends it without warning again, so the warning is not repeated for every call of every cmdlet.
    $panel = [uri]$BaseUrl
    if ($api.AllowUnencryptedHttp -and $panel.Scheme -eq 'http' -and -not $panel.IsLoopback) {
        $message = "The API token goes unencrypted (http://) to $($panel.Host) for this whole session. " +
        'Only use this on a trusted network; use https:// for anything else.'
        Write-Warning $message
        Write-NexusLog -Context $run -Level Warning -Message $message
    }

    # The platform's own check of the token: the connector's Connect operation (User, Role, Features).
    try {
        $account = Invoke-NexusPlatformOperation -Name 'Connect' -Config $config -Platform $Platform -Context @{ Api = $api }
    }
    catch {
        Write-NexusLog -Context $run -Level Error -Message $_.Exception.Message
        $PSCmdlet.ThrowTerminatingError($_)
    }

    $script:NexusSession = [pscustomobject]@{
        PSTypeName           = 'NexusFleet.Session'
        Platform             = $Platform
        BaseUrl              = $BaseUrl
        Token                = $Token
        User                 = $account.User
        PlatformRole         = $account.Role
        TimeoutSeconds       = $api.TimeoutSeconds
        RetryCount           = $api.RetryCount
        AllowUnencryptedHttp = $api.AllowUnencryptedHttp
        Features             = @($account.Features)
        ConnectedAt          = [datetime]::UtcNow
    }
    Write-NexusLog -Context $run -Message "Connected to $BaseUrl as $($account.User) ($($account.Role))"

    $saved = $false
    if ($Save -and $PSCmdlet.ShouldProcess($config.Api.SecretName, 'Store the API token with SecretManagement')) {
        Save-NexusStoredToken -SecretName $config.Api.SecretName -Token $Token
        $saved = $true
        Write-NexusLog -Context $run -Message "API token stored with SecretManagement as '$($config.Api.SecretName)'"
    }

    [pscustomobject]@{
        PSTypeName   = 'NexusFleet.Connection'
        Platform     = $Platform
        BaseUrl      = $BaseUrl
        User         = $account.User
        PlatformRole = $account.Role
        TokenSaved   = $saved
        RunId        = $run.RunId
    }
}
