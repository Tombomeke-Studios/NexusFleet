function Set-NexusBrokerPermission {
    <#
    .SYNOPSIS
    Gives a node's broker user exactly these rights on the virtual host '/'.

    .DESCRIPTION
    rabbitmqctl set_permissions for the queues and exchanges, and set_topic_permissions for the routing keys on
    finvault.events. Without topic rights in -Permission (NexusInfra 0.4) the topic permissions are cleared, so the user
    may use every key again. Each regular expression goes to rabbitmqctl as one quoted argument.

    .PARAMETER Config
    The config (Get-NexusConfig).

    .PARAMETER Name
    The user's name (Get-NexusBrokerUserName).

    .PARAMETER Permission
    The rights, from Get-NexusBrokerPermission: Configure, Write, Read, TopicWrite and TopicRead.

    .EXAMPLE
    Set-NexusBrokerPermission -Config $config -Name 'nexusfleet-node1' -Permission (Get-NexusBrokerPermission -NodeName 'node1')
    #>
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Internal: only an installation step calls it, after the cmdlet asked.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [hashtable]$Config,

        [Parameter(Mandatory)]
        [ValidatePattern('^nexusfleet-[a-z][a-z0-9-]{0,62}$')]
        [string]$Name,

        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Permission
    )

    $user = ConvertTo-NexusShellArgument -Value $Name
    $quoted = @{}
    foreach ($right in $Permission.Keys) {
        $quoted[$right] = ConvertTo-NexusShellArgument -Value $Permission[$right]
    }
    $topic = "rmq clear_topic_permissions -p / $user"
    if ($Permission.TopicWrite) {
        $topic = "rmq set_topic_permissions -p / $user finvault.events $($quoted.TopicWrite) $($quoted.TopicRead)"
    }
    $null = Invoke-NexusBrokerCommand -Config $Config -Purpose "set the rights of the broker user $Name" `
        -Script "rmq set_permissions -p / $user $($quoted.Configure) $($quoted.Write) $($quoted.Read) && $topic"
}
