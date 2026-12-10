function Connect-NexusInfra {
    <#
    .SYNOPSIS
    Connects NexusFleet to a NexusInfra panel with an API token and checks that the token may manage nodes.

    .DESCRIPTION
    The short form of Connect-NexusFleet -Platform NexusInfra: it takes the same parameters and does exactly that.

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

    Without -Token, the token stored earlier is used. When none is stored, it asks for the token itself, hidden, and
    stores it after a successful connection when it can (K20: on Windows in a file only your Windows account can
    decrypt, on Linux and macOS with SecretManagement); otherwise the next session asks again. It never shows the token: not on the screen, not in the output, not in the run's log.

    -BaseUrl is remembered in config.psd1 of your NexusFleet user folder (K19) after a successful connection, so the
    next session connects to the same panel without it. A local config file still wins; you are warned when it does.

    The token is only sent over plain http:// to this machine (localhost). For another http:// address (a lab on a
    trusted network) use -AllowUnencryptedHttp once, which is remembered too. You are warned once per session.

    .PARAMETER BaseUrl
    The address of the panel: its gateway, e.g. https://panel.example.com or http://localhost:9400. Remembered for
    the next sessions after a successful connection. Default: Api.BaseUrl from the config (the remembered address).

    .PARAMETER Token
    The API token (nxi_...) as a SecureString. Create it in the panel as a platform administrator, with the scopes
    write and admin. Default: the token stored earlier; when none is stored, Connect-NexusInfra asks for it.

    .PARAMETER Save
    Also store a token given with -Token (under Api.SecretName), so a later session connects without it. A token that
    Connect-NexusInfra asked for itself is always stored when that is possible. Supports -WhatIf.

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
    Platform (NexusInfra), BaseUrl, User (the account's e-mail), PlatformRole, TokenSaved (was the token stored),
    Remembered (were the address and -AllowUnencryptedHttp written to the user settings), RunId (of the log).

    .NOTES
    Error ids: NexusFleet.PlatformMismatch (the config's Platform is not NexusInfra), NexusFleet.NotPlatformAdmin (the account is not admin or owner), NexusFleet.TokenMissingAdminScope,
    NexusFleet.TokenEmpty (nothing typed when asked for the token), NexusFleet.TokenNotSaved (-Save could not store
    it), and the NexusApi.* errors of the API client (Unauthorized for a wrong or expired token, Unreachable when the
    panel does not answer). Storing the token (Secrets.Store, K20): on Windows a file only your Windows account can
    decrypt; on Linux and macOS SecretManagement and a registered vault (see the user guide).
    Logs: logs/<RunId>/run.log in your NexusFleet user folder, one line with the panel address and the account (never the token).

    .LINK
    https://github.com/Tombomeke-Studios/NexusFleet/blob/dev/docs/user-guide.md#connect-nexusinfra

    .LINK
    about_NexusFleet

    .LINK
    Connect-NexusFleet

    .LINK
    Install-NexusNode

    .LINK
    Get-NexusFleetStatus
    #>
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSShouldProcess', '',
        Justification = 'Connect-NexusFleet asks; -WhatIf and -Confirm reach it through PSBoundParameters.')]
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([pscustomobject])]
    param(
        [ValidatePattern('^https?://\S+$', ErrorMessage = "'{0}' is not a panel address: start it with https:// (or http://), e.g. https://panel.example.com.")]
        [string]$BaseUrl,

        [securestring]$Token,

        [switch]$Save,

        [switch]$AllowUnencryptedHttp
    )

    # Everything happens in Connect-NexusFleet; the parameters (also -WhatIf and -Confirm) go along as they are.
    Connect-NexusFleet -Platform 'NexusInfra' @PSBoundParameters
}
