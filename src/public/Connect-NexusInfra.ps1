function Connect-NexusInfra {
    <#
    .SYNOPSIS
    Connects NexusFleet to a NexusInfra panel with an API token and checks that the token may manage nodes.

    .DESCRIPTION
    Every other NexusFleet cmdlet that talks to NexusInfra (Install-NexusNode, Get-NexusFleetStatus) needs this
    connection first. Connect-NexusInfra checks the token before anything else happens, so a missing right shows
    up now and not halfway through an installation:

      GET /me     the account behind the token must be a platform administrator (role admin or owner)
      GET /users  the token must have the admin scope; this read-only route sits behind the same check as the
                  node routes, so it answers 200 with the scope and 403 without it
      GET /config the features of this control plane, e.g. agent-link (needed for hosts with reach outbound);
                  an older NexusInfra lists none, which is not an error

    The write scope, also needed to register nodes, cannot be checked without changing something. A token
    without it fails on the first change with a clear NexusApi.Forbidden error.

    Without -Token, the token stored earlier is used (see Secrets.Store: on Windows a file only your Windows account
    can decrypt, on Linux and macOS SecretManagement). When none is stored, Connect-NexusInfra asks for it itself,
    hidden, and stores it after a successful connection, so the next session needs no token at all. It never shows
    the token: not on the screen, not in the output, not in the run's log.

    -BaseUrl is remembered in config.psd1 of your NexusFleet user folder (K18), after a successful connection, so the
    next session connects to the same panel without it. A local config file (config/nexusinfra.local.psd1 or the
    file NEXUSFLEET_CONFIG names) still wins over what is remembered; Connect-NexusInfra warns when it does.

    The token is only sent over plain http:// to this machine (localhost). For another http:// address (a lab on a
    trusted network) use -AllowUnencryptedHttp once, which is remembered too, or Api.AllowUnencryptedHttp in the
    config. Connect-NexusInfra then warns once for the whole session; the cmdlets after it do not warn again.

    .PARAMETER BaseUrl
    The address of the panel: its gateway, e.g. https://panel.example.com or http://localhost:9400. Remembered for
    the next sessions after a successful connection. Default: Api.BaseUrl from the config (the remembered address).

    .PARAMETER Token
    The API token (nxi_...) as a SecureString. Create it in the panel as a platform administrator, with the scopes
    write and admin. Default: the token stored earlier; when none is stored, Connect-NexusInfra asks for it.

    .PARAMETER Save
    Also store a token given with -Token (under Api.SecretName, where Secrets.Store says), so a later session connects
    without it. A token that Connect-NexusInfra asked for itself is always stored. Supports -WhatIf.

    .PARAMETER AllowUnencryptedHttp
    Allow sending the token over plain http:// to another machine, for a lab on a trusted network (K5). Remembered
    with the address. You are warned once per session. Never use it over the internet: use https:// there.

    .EXAMPLE
    Connect-NexusInfra -BaseUrl https://panel.example.com

    The first time: asks for the API token (hidden), checks it, and remembers the address and the token.

    .EXAMPLE
    Connect-NexusInfra

    In a later session: connects to the remembered panel with the stored token, without asking anything.

    .EXAMPLE
    Connect-NexusInfra -BaseUrl http://192.168.0.117:9400 -AllowUnencryptedHttp

    A lab panel without TLS on the home network: allowed, remembered, and warned about once per session.

    .EXAMPLE
    Connect-NexusInfra -BaseUrl 'https://panel.example.com' -Token $token

    Connects to another panel than the one in the config, with a token already in $token.

    .INPUTS
    None. Connect-NexusInfra does not take pipeline input.

    .OUTPUTS
    NexusFleet.Connection
    BaseUrl, User (the account's e-mail), PlatformRole, TokenSaved (was the token stored), Remembered (were the address
    and -AllowUnencryptedHttp written to the user settings), RunId (of the log).

    .NOTES
    Error ids: NexusFleet.NotPlatformAdmin (the account is not admin or owner), NexusFleet.TokenMissingAdminScope,
    NexusFleet.TokenEmpty (nothing typed when asked for the token), NexusFleet.TokenNotSaved, and the NexusApi.*
    errors of the API client (Unauthorized for a wrong or expired token, Unreachable when the panel does not answer).
    On Linux and macOS storing needs SecretManagement and a vault; without it the token is asked again next session.

    .LINK
    https://github.com/Tombomeke-Studios/NexusFleet/blob/dev/docs/user-guide.md#connect-nexusinfra

    .LINK
    about_NexusFleet

    .LINK
    Install-NexusNode

    .LINK
    Get-NexusFleetStatus
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([pscustomobject])]
    param(
        [ValidatePattern('^https?://\S+$')]
        [string]$BaseUrl,

        [securestring]$Token,

        [switch]$Save,

        [switch]$AllowUnencryptedHttp
    )

    $config = Get-NexusConfig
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
            if ($caught.FullyQualifiedErrorId -notlike 'NexusFleet.TokenNotStored*' -and $caught.FullyQualifiedErrorId -notlike 'NexusFleet.SecretManagementMissing*') {
                $PSCmdlet.ThrowTerminatingError($caught)
            }
            Write-Verbose "No stored API token: $($caught.Exception.Message)"
            $Token = Read-NexusAnswer -Prompt "API token for $BaseUrl (nxi_..., scopes write and admin)" -AsSecureString
            if ($null -eq $Token -or $Token.Length -eq 0) {
                $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                        [System.ArgumentException]::new('No API token was entered. Create one in the panel (scopes write and admin) and run Connect-NexusInfra again.'),
                        'NexusFleet.TokenEmpty', 'InvalidArgument', $BaseUrl))
            }
            $tokenAsked = $true
        }
    }

    # The plain text is only used so the log can redact it.
    $run = Initialize-NexusRunContext -LogRoot $config.Log.Directory -KeepRuns $config.Log.KeepRuns -Secret ([System.Net.NetworkCredential]::new('', $Token).Password)
    Write-NexusLog -Context $run -Message "Connecting to $BaseUrl"

    $api = @{
        BaseUrl              = $BaseUrl
        Token                = $Token
        TimeoutSeconds       = $config.Api.TimeoutSeconds
        RetryCount           = $config.Api.RetryCount
        AllowUnencryptedHttp = ([bool]$config.Api.AllowUnencryptedHttp -or [bool]$AllowUnencryptedHttp)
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

    try {
        $me = Invoke-NexusApi @api -Method GET -Path '/me'
    }
    catch {
        Write-NexusLog -Context $run -Level Error -Message $_.Exception.Message
        $PSCmdlet.ThrowTerminatingError($_)
    }

    if ($me.platformRole -notin 'admin', 'owner') {
        $message = "The account $($me.email) is not a platform administrator (role: $($me.platformRole)); " +
        'NexusFleet manages nodes, which needs an admin or owner account.'
        Write-NexusLog -Context $run -Level Error -Message $message
        $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                [System.InvalidOperationException]::new($message), 'NexusFleet.NotPlatformAdmin', 'PermissionDenied', $me.email))
    }

    try {
        # A read-only route behind the same admin check as the node routes: 200 with the admin scope, 403 without.
        $null = Invoke-NexusApi @api -Method GET -Path '/users'
    }
    catch {
        Write-NexusLog -Context $run -Level Error -Message $_.Exception.Message
        if ($_.FullyQualifiedErrorId -like 'NexusApi.Forbidden*') {
            $message = 'The API token does not have the admin scope. Create a token with the scopes write and admin.'
            $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                    [System.InvalidOperationException]::new($message, $_.Exception), 'NexusFleet.TokenMissingAdminScope', 'PermissionDenied', $BaseUrl))
        }
        $PSCmdlet.ThrowTerminatingError($_)
    }

    # What this control plane supports beyond NexusInfra 0.4.0, e.g. 'agent-link' (docs/agent-link.md). An older
    # version lists no features; a failure here is not a reason to refuse the connection, it only means "none".
    $features = @()
    try {
        $features = @((Invoke-NexusApi @api -Method GET -Path '/config').features | Where-Object { $_ })
    }
    catch {
        Write-Verbose "GET /config failed, so no extra features are assumed: $($_.Exception.Message)"
    }

    $script:NexusSession = [pscustomobject]@{
        PSTypeName           = 'NexusFleet.Session'
        BaseUrl              = $BaseUrl
        Token                = $Token
        User                 = $me.email
        PlatformRole         = $me.platformRole
        TimeoutSeconds       = $api.TimeoutSeconds
        RetryCount           = $api.RetryCount
        AllowUnencryptedHttp = $api.AllowUnencryptedHttp
        Features             = $features
        ConnectedAt          = [datetime]::UtcNow
    }
    Write-NexusLog -Context $run -Message "Connected to $BaseUrl as $($me.email) ($($me.platformRole))"

    $saved = $false
    if (($Save -or $tokenAsked) -and $PSCmdlet.ShouldProcess($config.Api.SecretName, 'Store the API token')) {
        try {
            Save-NexusStoredToken -SecretName $config.Api.SecretName -Token $Token
            $saved = $true
            Write-NexusLog -Context $run -Message "API token stored as '$($config.Api.SecretName)'"
        }
        catch {
            # Asked for -Save: storing is the job, so a failure is an error. An asked token: the connection still
            # works, only the next session asks again (e.g. Linux without SecretManagement, K19).
            if ($Save) {
                $PSCmdlet.ThrowTerminatingError($_)
            }
            Write-Warning "The API token was not stored, so the next session asks for it again: $($_.Exception.Message)"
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
        # A local config file wins over the user settings (K18); then the next session would use its address.
        $next = Get-NexusConfig
        if ($remember.ContainsKey('Api.BaseUrl') -and $next.Api.BaseUrl -ne $BaseUrl) {
            Write-Warning ("$BaseUrl is remembered, but a local config file (config/nexusinfra.local.psd1, or the file " +
                "NEXUSFLEET_CONFIG names) sets Api.BaseUrl to $($next.Api.BaseUrl), and that file wins. Remove it there " +
                'to use the remembered address.')
        }
    }

    [pscustomobject]@{
        PSTypeName   = 'NexusFleet.Connection'
        BaseUrl      = $BaseUrl
        User         = $me.email
        PlatformRole = $me.platformRole
        TokenSaved   = $saved
        Remembered   = $remembered
        RunId        = $run.RunId
    }
}
