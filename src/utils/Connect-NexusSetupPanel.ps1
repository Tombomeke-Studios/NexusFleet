function Connect-NexusSetupPanel {
    <#
    .SYNOPSIS
    Asks for the panel's address and an API token until the connection works, for the guided setup.

    .DESCRIPTION
    Step 2 of Start-NexusFleetSetup. Every answer is checked at once: the address must look like one, http:// to another
    machine needs a yes that this is a lab on a trusted network, and Connect-NexusInfra checks the token. A failed
    connection is explained and can be tried again. Returns the connection, or nothing when the user stops.

    .PARAMETER Config
    The configuration (Get-NexusConfig); its Api.BaseUrl is the first default for the address.

    .PARAMETER CanStore
    This computer can store secrets, so the token may be offered for storing.

    .EXAMPLE
    $connection = Connect-NexusSetupPanel -Config (Get-NexusConfig) -CanStore
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [hashtable]$Config,

        [switch]$CanStore
    )

    $connection = $null
    $baseUrl = $Config.Api.BaseUrl
    while (-not $connection) {
        # The default is the address from the config, or the one typed last (after a failed try).
        $baseUrl = Read-NexusAnswer -Prompt 'Address of the panel (e.g. https://panel.example.com)' -Default $baseUrl
        if ("$baseUrl" -notmatch '^https?://\S+$') {
            Write-NexusSetupMessage -Message '  That is not an address: it starts with https:// (or http:// for a lab), e.g. https://panel.example.com.'
            continue
        }
        $connect = @{ BaseUrl = $baseUrl }

        # A token over plain http:// to another machine can be read on the way; only for a lab on a trusted network.
        $panel = [uri]$baseUrl
        if ($panel.Scheme -eq 'http' -and -not $panel.IsLoopback -and -not $Config.Api.AllowUnencryptedHttp) {
            Write-NexusSetupMessage -Message '  With http:// the token travels unencrypted. That is only acceptable for a lab on a network you trust.'
            $lab = Read-NexusAnswer -Prompt 'Is this a lab on a network you trust' -Choice 'yes', 'no' -Default 'no'
            if ($lab -eq 'no') {
                Write-NexusSetupMessage -Message '  Then use the https:// address of the panel.'
                continue
            }
            $connect.AllowUnencryptedHttp = $true
        }

        $token = Read-NexusAnswer -Prompt 'API token (made in the panel by a platform administrator, scopes write and admin)' -AsSecureString
        if ($null -eq $token -or $token.Length -eq 0) {
            Write-NexusSetupMessage -Message '  Nothing was typed. Create a token in the panel, copy it, and paste it here.'
            continue
        }
        $connect.Token = $token
        if ($CanStore) {
            $store = Read-NexusAnswer -Prompt 'Store the token, so the next session does not ask for it' -Choice 'yes', 'no' -Default 'yes'
            $connect.Save = ($store -eq 'yes')
        }

        try {
            $connection = Connect-NexusInfra @connect
        }
        catch {
            $caught = $_
            Write-NexusSetupMessage -Message "  Could not connect: $($caught.Exception.Message)"
            Write-NexusSetupMessage -Message '  Check the address (open it in a browser) and the token, then try again.'
            $next = Read-NexusAnswer -Prompt 'Try again or stop' -Choice 'retry', 'stop' -Default 'retry'
            if ($next -eq 'stop') {
                Write-NexusSetupMessage -Message 'Stopped. Nothing was installed.'
                return
            }
        }
    }
    Write-NexusSetupMessage -Message "  Connected to $($connection.BaseUrl) as $($connection.User)."
    $connection
}
