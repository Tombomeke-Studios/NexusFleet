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

    Without -Token, the token stored earlier is used (where Secrets.Store says, K20; by default on Windows a file in
    your user folder that only your Windows account can decrypt, on Linux and macOS SecretManagement). When none is
    stored, Connect-NexusFleet asks for it itself, hidden, and tries to store it after a successful connection, so the
    next session needs no token. When it cannot be stored (on Linux or macOS without SecretManagement or a vault), the
    connection still works and the next session asks again. The connection (platform, address, token as a
    SecureString, account and API settings) is kept for the rest of this PowerShell session. The token is never shown:
    not on the screen, not in the output, not in the run's log. With -Token it never asks anything.

    -BaseUrl is remembered in config.psd1 of your NexusFleet user folder (K19), after a successful connection, so the
    next session connects to the same address without it. A local config file (config/nexusinfra.local.psd1 or the
    file NEXUSFLEET_CONFIG names) still wins over what is remembered; Connect-NexusFleet warns when it does.

    The token is only sent over plain http:// to this machine (localhost). For another http:// address (a lab on a
    trusted network) use -AllowUnencryptedHttp once, which is remembered too, or Api.AllowUnencryptedHttp in the
    config. Connect-NexusFleet then warns once for the whole session; the cmdlets after it do not warn again.

    .PARAMETER Platform
    The platform to connect to, e.g. NexusInfra. Default: the config key Platform. A platform no connector has stops
    with NexusFleet.UnknownPlatform.

    .PARAMETER BaseUrl
    The address of the platform's API, e.g. https://panel.example.com or http://localhost:9400. Remembered for the
    next sessions after a successful connection. Default: Api.BaseUrl from the config (the remembered address).

    .PARAMETER Token
    The API token as a SecureString. For NexusInfra: created in the panel by a platform administrator, with the
    scopes write and admin. Default: the token stored earlier; when none is stored, Connect-NexusFleet asks for it.

    .PARAMETER Save
    Also store a token given with -Token (under Api.SecretName, where Secrets.Store says), so a later session connects
    without it. A token that Connect-NexusFleet asked for itself is always stored when that is possible. Supports
    -WhatIf.

    .PARAMETER AllowUnencryptedHttp
    Allow sending the token over plain http:// to another machine, for a lab on a trusted network (K5). Remembered
    with the address. You are warned once per session. Never use it over the internet: use https:// there.

    .EXAMPLE
    Connect-NexusFleet -BaseUrl https://panel.example.com

    The first time: asks for the API token (hidden), checks it, and remembers the address and the token.

    .EXAMPLE
    Connect-NexusFleet

    In a later session: connects to the remembered address with the stored token, without asking anything.

    .EXAMPLE
    Connect-NexusFleet -Platform NexusInfra -BaseUrl http://192.168.0.117:9400 -AllowUnencryptedHttp

    A lab panel without TLS on the home network: allowed, remembered, and warned about once per session.

    .EXAMPLE
    Connect-NexusFleet -BaseUrl 'https://panel.example.com' -Token $token

    Connects to another address than the one in the config, with a token already in $token.

    .INPUTS
    None. Connect-NexusFleet does not take pipeline input.

    .OUTPUTS
    NexusFleet.Connection
    Platform, BaseUrl, User (the account), PlatformRole, TokenSaved (was the token stored), Remembered (were the
    address and -AllowUnencryptedHttp written to the user settings), RunId (of the log).

    .NOTES
    Error ids: NexusFleet.PlatformMismatch (-Platform is not the config's platform), NexusFleet.UnknownPlatform,
    NexusFleet.TokenEmpty (nothing typed when asked for the token), NexusFleet.TokenNotSaved (-Save could not store
    it), the errors of the
    platform's check (NexusInfra: NexusFleet.NotPlatformAdmin, NexusFleet.TokenMissingAdminScope), and the NexusApi.*
    errors of the API client (Unauthorized for a wrong or expired token, Unreachable when the API does not answer).
    Connect-NexusInfra is the short form for NexusInfra.
    Logs: logs/<RunId>/run.log in your NexusFleet user folder, one line with the panel address and the account (never the token).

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

        [ValidatePattern('^https?://\S+$', ErrorMessage = "'{0}' is not a panel address: start it with https:// (or http://), e.g. https://panel.example.com.")]
        [string]$BaseUrl,

        [securestring]$Token,

        [switch]$Save,

        [switch]$AllowUnencryptedHttp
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
    # The token: the parameter, else the stored one, else ask (hidden). Asking here, with the question as the prompt,
    # means nobody types the token as the prompt of Read-Host (F7). An asked token is stored after a good connection.
    $tokenAsked = $false
    if (-not $Token) {
        try {
            $Token = Get-NexusStoredToken -SecretName $config.Api.SecretName
        }
        catch {
            $caught = $_
            # Only "nothing stored" leads to the question; any other problem (a broken config) is reported as it is.
            $nothingStored = $caught.FullyQualifiedErrorId -like 'NexusFleet.TokenNotStored*' -or
            $caught.FullyQualifiedErrorId -like 'NexusFleet.SecretManagementMissing*'
            if (-not $nothingStored) {
                $PSCmdlet.ThrowTerminatingError($caught)
            }
            Write-Verbose "No stored API token: $($caught.Exception.Message)"
            $Token = Read-NexusAnswer -Prompt "API token for $BaseUrl" -AsSecureString
            if ($null -eq $Token -or $Token.Length -eq 0) {
                $message = 'No API token was entered. Create one in the panel (for NexusInfra: scopes write and admin) and connect again.'
                $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                        [System.ArgumentException]::new($message), 'NexusFleet.TokenEmpty', 'InvalidArgument', $BaseUrl))
            }
            $tokenAsked = $true
        }
    }

    # The plain text is only used so the log can redact it.
    $run = Initialize-NexusRunContext -LogRoot $config.Log.Directory -KeepRuns $config.Log.KeepRuns -Secret ([System.Net.NetworkCredential]::new('', $Token).Password)
    Write-NexusLog -Context $run -Message "Connecting to $Platform at $BaseUrl"

    $api = @{
        BaseUrl              = $BaseUrl
        Token                = $Token
        TimeoutSeconds       = $config.Api.TimeoutSeconds
        RetryCount           = $config.Api.RetryCount
        AllowUnencryptedHttp = ([bool]$config.Api.AllowUnencryptedHttp -or [bool]$AllowUnencryptedHttp)
        SkipCertificateCheck = [bool]$config.Api.SkipCertificateCheck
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

    # The one warning of the session about a certificate that is not checked (K40, only with the config switch).
    if ($api.SkipCertificateCheck -and $panel.Scheme -eq 'https') {
        $message = "Api.SkipCertificateCheck is on: NexusFleet does not check the certificate of $($panel.Host) for this " +
        'whole session, so it cannot tell that server from another one that pretends to be it. Only use this for a ' +
        'self-signed certificate on a network you trust; give the server a certificate this computer trusts instead.'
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

    # The panel address the nodes are told (broker, agent link). Connected on localhost, as on the control plane itself,
    # that must be the panel's public address, when the platform gives one (K25); else the address connected to.
    $publicUrl = $BaseUrl
    if ((Test-NexusLoopbackHost -Name ([uri]$BaseUrl).Host) -and $account.PSObject.Properties['PanelUrl'] -and $account.PanelUrl) {
        $publicUrl = $account.PanelUrl
        Write-Verbose "Connected on this computer; the nodes are told the panel's public address $publicUrl."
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
        SkipCertificateCheck = $api.SkipCertificateCheck
        Features             = @($account.Features)
        PublicUrl            = $publicUrl
        ConnectedAt          = [datetime]::UtcNow
    }
    Write-NexusLog -Context $run -Message "Connected to $BaseUrl as $($account.User) ($($account.Role))"
    if ($publicUrl -ne $BaseUrl) {
        Write-NexusLog -Context $run -Message "Nodes are told the panel's public address $publicUrl"
    }

    $saved = $false
    if (($Save -or $tokenAsked) -and $PSCmdlet.ShouldProcess($config.Api.SecretName, 'Store the API token')) {
        try {
            Save-NexusStoredToken -SecretName $config.Api.SecretName -Token $Token
            $saved = $true
            Write-NexusLog -Context $run -Message "API token stored as '$($config.Api.SecretName)'"
        }
        catch {
            $caught = $_
            # Asked for -Save: storing is the job, so a failure is an error. An asked token: the connection still
            # works, only the next session asks again (e.g. no SecretManagement or no vault, K20).
            if ($Save) {
                $PSCmdlet.ThrowTerminatingError($caught)
            }
            Write-Warning "The API token was not stored, so the next session asks for it again: $($caught.Exception.Message)"
        }
    }

    # Remember the address (and the lab exception) for the next sessions, only after the connection worked, so a
    # mistyped address is never remembered.
    $remember = @{}
    if ($PSBoundParameters.ContainsKey('BaseUrl')) {
        $remember['Api.BaseUrl'] = $BaseUrl
    }
    if ($AllowUnencryptedHttp) {
        $remember['Api.AllowUnencryptedHttp'] = $true
    }
    $remembered = $false
    if ($remember.Count -gt 0 -and $PSCmdlet.ShouldProcess('your NexusFleet settings (config.psd1 in the user folder)', "Remember $($remember.Keys -join ', ')")) {
        $settingsPath = Save-NexusUserConfig -Setting $remember
        $remembered = $true
        Write-NexusLog -Context $run -Message "Remembered $($remember.Keys -join ', ') in $settingsPath"
        # A local config file wins over the user settings (K19); then the next session would use its address.
        $next = Get-NexusConfig
        if ($remember.ContainsKey('Api.BaseUrl') -and $next.Api.BaseUrl -ne $BaseUrl) {
            Write-Warning ("$BaseUrl is remembered, but a local config file (config/nexusinfra.local.psd1, or the file " +
                "NEXUSFLEET_CONFIG names) sets Api.BaseUrl to $($next.Api.BaseUrl), and that file wins. Remove it there " +
                'to use the remembered address.')
        }
    }

    [pscustomobject]@{
        PSTypeName   = 'NexusFleet.Connection'
        Platform     = $Platform
        BaseUrl      = $BaseUrl
        User         = $account.User
        PlatformRole = $account.Role
        TokenSaved   = $saved
        Remembered   = $remembered
        RunId        = $run.RunId
    }
}
