function ConvertFrom-NexusJumpHost {
    <#
    .SYNOPSIS
    Splits a jump host as written in an inventory, [user@]host[:port], into its user, address and port.

    .DESCRIPTION
    The inventory field jumpHost is written the way ssh -J takes it: bastion.example.com, azureuser@20.31.4.5, or
    azureuser@bastion.example.com:2222. An IPv6 address goes in brackets: azureuser@[2001:db8::1]:22. A missing user
    is the host's own user (DefaultUser), a missing port 22. Returns $null when the text is not a jump host, so
    ConvertTo-NexusHostList can report it with the other problems.

    .PARAMETER Text
    The jumpHost value.

    .PARAMETER DefaultUser
    The user when the text names none: the host's own user.

    .EXAMPLE
    ConvertFrom-NexusJumpHost -Text 'bastion.example.com:2222' -DefaultUser 'azureuser'

    Returns User azureuser, Address bastion.example.com, Port 2222.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [AllowEmptyString()]
        [string]$Text,

        [string]$DefaultUser
    )

    # The address follows the same rules as a host's address (never starting with a dash, so never an ssh option).
    $pattern = '^(?:(?<user>[a-z_][a-z0-9_-]{0,31})@)?' +
    '(?:\[(?<v6>[0-9A-Fa-f:]*:[0-9A-Fa-f:]*)\]|(?<name>[A-Za-z0-9](?:[A-Za-z0-9.-]*[A-Za-z0-9])?))' +
    '(?::(?<port>[0-9]{1,5}))?$'
    if (-not $Text -or $Text -notmatch $pattern) {
        return $null
    }
    $port = if ($Matches.port) { [int]$Matches.port } else { 22 }
    if ($port -lt 1 -or $port -gt 65535) {
        return $null
    }
    $user = if ($Matches.user) { $Matches.user } else { $DefaultUser }
    [pscustomobject]@{
        User    = $user
        Address = if ($Matches.v6) { $Matches.v6 } else { $Matches.name }
        Port    = $port
    }
}
