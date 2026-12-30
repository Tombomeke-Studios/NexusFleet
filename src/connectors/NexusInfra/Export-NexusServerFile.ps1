function Export-NexusServerFile {
    <#
    .SYNOPSIS
    Writes the files that let a NexusInfra server use the NexusFleet CA, ready to copy next to its docker-compose.yml.

    .DESCRIPTION
    Docker Compose reads docker-compose.override.yml by itself, so this works with every released NexusInfra and changes
    nothing in NexusInfra's own files. In -Folder it writes:
    - nexusfleet-ca.pem: the public certificate of the CA, no secret;
    - docker-compose.override.yml: the orchestrator trusts that CA (K34), and the broker also listens with TLS on port
      5671 (K53). Its plain port stays, for the services next to it and for agents that are not moved yet;
    - broker-tls/: the broker's certificate for -BrokerHost, its private key, and RabbitMQ's settings.

    The broker runs as its own user in its container, so it must be able to read the key: mode 644. The folder broker-tls
    keeps other users of the server out: mode 700 (docker compose reads it as root).

    The broker's certificate is valid for five years and is not renewed by itself: NexusFleet does not manage that server.

    .PARAMETER Folder
    Where to write the files. Made when it does not exist.

    .PARAMETER BrokerHost
    The broker's address as the nodes use it (Broker.Host): the certificate is only valid for that.

    .EXAMPLE
    Export-NexusServerFile -Folder ./for-nexusinfra -BrokerHost 'panel.example.com'
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [string]$Folder,

        [Parameter(Mandatory)]
        [string]$BrokerHost
    )

    $authority = Get-NexusCertificateAuthority -Create
    $broker = New-NexusNodeCertificate -Address $BrokerHost -ValidDays 1825
    $tlsFolder = Join-Path -Path $Folder -ChildPath 'broker-tls'
    $null = New-Item -Path $tlsFolder -ItemType Directory -Force
    if (-not $IsWindows) {
        chmod 700 $tlsFolder
    }

    $override = @'
# Made by NexusFleet (docs/security.md): TLS between NexusInfra and its nodes, with the NexusFleet CA.
services:
  # Trusts the certificates of the agent proxies.
  orchestrator:
    environment:
      - NODE_EXTRA_CA_CERTS=/etc/nexusfleet/nexusfleet-ca.pem
    volumes:
      - ./nexusfleet-ca.pem:/etc/nexusfleet/nexusfleet-ca.pem:ro
  # Listens with TLS on 5671, next to its plain port.
  rabbitmq:
    ports:
      - '${BROKER_TLS_BIND:-0.0.0.0}:5671:5671'
    volumes:
      - ./broker-tls/tls.conf:/etc/rabbitmq/conf.d/20-nexusfleet-tls.conf:ro
      - ./broker-tls/broker.crt:/etc/rabbitmq/nexusfleet/broker.crt:ro
      - ./broker-tls/broker.key:/etc/rabbitmq/nexusfleet/broker.key:ro
      - ./nexusfleet-ca.pem:/etc/rabbitmq/nexusfleet/nexusfleet-ca.pem:ro
'@
    # verify_none: the broker asks no certificate of an agent, which logs in with its user and password.
    $settings = @'
# Made by NexusFleet: a TLS listener for the node agents.
listeners.ssl.default = 5671
ssl_options.cacertfile = /etc/rabbitmq/nexusfleet/nexusfleet-ca.pem
ssl_options.certfile = /etc/rabbitmq/nexusfleet/broker.crt
ssl_options.keyfile = /etc/rabbitmq/nexusfleet/broker.key
ssl_options.verify = verify_none
ssl_options.fail_if_no_peer_cert = false
ssl_options.versions.1 = tlsv1.3
ssl_options.versions.2 = tlsv1.2
'@
    $files = [ordered]@{
        'nexusfleet-ca.pem'           = $authority.ExportCertificatePem() + "`n"
        'docker-compose.override.yml' = "$override`n"
        'broker-tls/tls.conf'         = "$settings`n"
        'broker-tls/broker.crt'       = $broker.CertificatePem
        'broker-tls/broker.key'       = $broker.KeyPem
    }
    foreach ($name in $files.Keys) {
        # Linux reads these files, so LF line endings, also when they are written on Windows.
        Set-Content -LiteralPath (Join-Path -Path $Folder -ChildPath $name) -Value $files[$name].Replace("`r", '') -NoNewline
    }

    [pscustomobject]@{
        Folder         = $Folder
        BrokerNotAfter = $broker.NotAfter
    }
}
