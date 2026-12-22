function Get-NexusBrokerUserName {
    <#
    .SYNOPSIS
    The name of a node's own broker user: nexusfleet-<node>.

    .DESCRIPTION
    One place for the name, so the installation and Remove-NexusNode always mean the same user (K45). The prefix
    shows in the broker which users NexusFleet made, and keeps a name from starting with a hyphen.

    .PARAMETER NodeName
    The node's name.

    .EXAMPLE
    Get-NexusBrokerUserName -NodeName 'node-web01'

    Returns nexusfleet-node-web01.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [ValidatePattern('^[a-z][a-z0-9-]{0,62}$')]
        [string]$NodeName
    )

    "nexusfleet-$NodeName"
}

function Get-NexusBrokerUser {
    <#
    .SYNOPSIS
    Whether a broker user exists, and its permissions on the virtual host '/'.

    .DESCRIPTION
    Asks the broker itself (K45: the broker is the source of truth, NexusFleet stores nothing about its users) with
    rabbitmqctl list_users and list_user_permissions, both as JSON, in one ssh call to the control plane
    (Invoke-NexusBrokerCommand). A line with only the marker --nexusfleet-- separates the two answers. A user that
    does not exist has no permissions: list_user_permissions fails, and the script answers an empty list instead.

    Returns an object with Name, Exists, and Permission: the entry for '/' with configure, write and read, or $null.

    .PARAMETER Config
    The config (Get-NexusConfig).

    .PARAMETER Name
    The user's name (Get-NexusBrokerUserName).

    .EXAMPLE
    Get-NexusBrokerUser -Config $config -Name 'nexusfleet-node-web01'
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [hashtable]$Config,

        [Parameter(Mandatory)]
        [ValidatePattern('^nexusfleet-[a-z][a-z0-9-]{0,62}$')]
        [string]$Name
    )

    $quoted = ConvertTo-NexusShellArgument -Value $Name
    $script = @"
rmq list_users --formatter json
echo '--nexusfleet--'
rmq list_user_permissions --formatter json $quoted 2>/dev/null || echo '[]'
"@
    $answer = Invoke-NexusBrokerCommand -Config $Config -Purpose "look up the broker user $Name" -Script $script
    $usersText, $permissionsText = $answer.StdOut -split '--nexusfleet--', 2
    $users = @($usersText | ConvertFrom-Json)
    $permissions = @($permissionsText | ConvertFrom-Json)

    [pscustomobject]@{
        Name       = $Name
        Exists     = $users.user -contains $Name
        Permission = $permissions | Where-Object vhost -EQ '/' | Select-Object -First 1
    }
}
