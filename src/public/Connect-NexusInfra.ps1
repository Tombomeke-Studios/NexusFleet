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

    Without -Token, the token is read from SecretManagement (stored earlier with -Save). The connection (address,
    token as a SecureString, account and API settings) is kept for the rest of this PowerShell session. The output
    shows the connection, never the token, and the run's log (logs/<RunId>/run.log) never contains the token.

    The token is only sent over plain http:// to this machine (localhost); for another http:// address set
    Api.AllowUnencryptedHttp = $true in config/nexusinfra.local.psd1, which is meant for a trusted lab network only.
    Connect-NexusInfra then warns once for the whole session; the cmdlets after it do not warn again.

    .PARAMETER BaseUrl
    The address of the panel: its gateway, e.g. https://panel.example.com or http://localhost:9400. Default:
    Api.BaseUrl from the config.

    .PARAMETER Token
    The API token (nxi_...) as a SecureString, e.g. from Read-Host -AsSecureString. Create it in the panel as a
    platform administrator, with the scopes write and admin. Default: the token stored earlier with -Save.

    .PARAMETER Save
    Also store the token with SecretManagement (in the default vault, under Api.SecretName), so a later session
    connects without -Token. Supports -WhatIf.

    .EXAMPLE
    Connect-NexusInfra -Token (Read-Host -AsSecureString 'API token') -Save

    Asks for the token, checks it against the panel from the config, and stores it for next time.

    .EXAMPLE
    Connect-NexusInfra

    Connects with the token stored earlier with -Save.

    .EXAMPLE
    Connect-NexusInfra -BaseUrl 'https://panel.example.com' -Token $token

    Connects to another panel than the one in the config, with a token already in $token.

    .INPUTS
    None. Connect-NexusInfra does not take pipeline input.

    .OUTPUTS
    NexusFleet.Connection
    Platform (NexusInfra), BaseUrl, User (the account's e-mail), PlatformRole, TokenSaved (did -Save store it),
    RunId (of the log).

    .NOTES
    Error ids: NexusFleet.PlatformMismatch (the config's Platform is not NexusInfra), NexusFleet.NotPlatformAdmin (the account is not admin or owner), NexusFleet.TokenMissingAdminScope,
    NexusFleet.TokenNotStored (no -Token and nothing stored), NexusFleet.SecretManagementMissing, and the NexusApi.*
    errors of the API client (Unauthorized for a wrong or expired token, Unreachable when the panel does not answer).
    Storing the token needs Microsoft.PowerShell.SecretManagement and a registered vault (see the user guide).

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
        [ValidatePattern('^https?://\S+$')]
        [string]$BaseUrl,

        [securestring]$Token,

        [switch]$Save
    )

    # Everything happens in Connect-NexusFleet; the parameters (also -WhatIf and -Confirm) go along as they are.
    Connect-NexusFleet -Platform 'NexusInfra' @PSBoundParameters
}
