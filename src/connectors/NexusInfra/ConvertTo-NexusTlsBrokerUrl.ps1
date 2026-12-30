function ConvertTo-NexusTlsBrokerUrl {
    <#
    .SYNOPSIS
    Turns an amqp:// broker URL into amqps:// on the broker's TLS port.

    .DESCRIPTION
    With Broker.Tls (K53) every agent connects over TLS. A URL stored before that (Set-NexusAgentSecret), or passed by
    hand, still says amqp:// and the plain port. Changing only those two parts keeps the user, the password and the host.
    A URL that is amqps:// already, or that is not a broker URL at all, is returned as it is: Assert-NexusBrokerUrl
    judges it.

    .PARAMETER Url
    The broker URL.

    .PARAMETER Port
    The broker's TLS port (Broker.Port with Broker.Tls on).

    .EXAMPLE
    ConvertTo-NexusTlsBrokerUrl -Url $secrets.RabbitMqUrl -Port 5671
    #>
    [CmdletBinding()]
    [OutputType([securestring])]
    param(
        [Parameter(Mandatory)]
        [securestring]$Url,

        [Parameter(Mandatory)]
        [int]$Port
    )

    $plain = [System.Net.NetworkCredential]::new('', $Url).Password
    # amqp://<user:password>@<host or [IPv6]><:port, perhaps>
    if ($plain -notmatch '^amqp://(?<login>[^@]+)@(?<host>\[[^\]]+\]|[^:/]+)(:\d+)?(?<rest>/.*)?$') {
        return $Url
    }
    [System.Net.NetworkCredential]::new('', "amqps://$($Matches.login)@$($Matches.host):$Port$($Matches.rest)").SecurePassword
}
