function ConvertTo-NexusBrokerUrl {
    <#
    .SYNOPSIS
    Builds the broker URL (RABBITMQ_URL) a node agent needs from its parts, as a SecureString.

    .DESCRIPTION
    amqp://<user>:<password>@<host>:<port> (amqps:// with -Tls), with the user and the password URL-encoded: a password with @, : or /
    would otherwise break the URL in two. An IPv6 address gets its brackets. The URL is never returned as plain text.

    Set-NexusAgentSecret and Start-NexusFleetSetup build the URL here, so there is one way to build it. The caller
    checks it with Assert-NexusBrokerUrl.

    .PARAMETER User
    The broker user (RABBITMQ_USER in NexusInfra's .env).

    .PARAMETER Password
    The broker password (RABBITMQ_PASS), as a SecureString.

    .PARAMETER BrokerHost
    The broker's host as the nodes reach it (config Broker.Host).

    .PARAMETER Port
    The broker's port (config Broker.Port).

    .PARAMETER Tls
    Build amqps:// (config Broker.Tls, K35): the agent then connects over TLS and checks the broker's certificate.

    .EXAMPLE
    $url = ConvertTo-NexusBrokerUrl -User 'nexusinfra' -Password $password -BrokerHost '10.0.0.2' -Port 5672
    #>
    [CmdletBinding()]
    [OutputType([securestring])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$User,

        [Parameter(Mandatory)]
        [securestring]$Password,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$BrokerHost,

        [Parameter(Mandatory)]
        [int]$Port,
        [switch]$Tls
    )

    $plainPassword = [System.Net.NetworkCredential]::new('', $Password).Password
    $hostPart = if ($BrokerHost -match ':') { "[$BrokerHost]" } else { $BrokerHost }
    $scheme = if ($Tls) { 'amqps' } else { 'amqp' }
    $url = '{0}://{1}:{2}@{3}:{4}' -f $scheme, [uri]::EscapeDataString($User), [uri]::EscapeDataString($plainPassword), $hostPart, $Port
    # NetworkCredential turns the text into a SecureString (the reverse of .Password above).
    [System.Net.NetworkCredential]::new('', $url).SecurePassword
}
