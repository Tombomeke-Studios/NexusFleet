function ConvertTo-NexusCaddyfile {
    <#
    .SYNOPSIS
    Builds the Caddyfile of the agent proxy: only the allowlist reaches a port on 127.0.0.1 (K33).

    .DESCRIPTION
    Caddy listens with plain HTTP on -Port, on every address of the host. A connection from an address in -AllowFrom
    is passed on to 127.0.0.1:<TargetPort>, where the agent is published; every other connection is closed at once,
    without an answer (abort). Caddy's admin API and its automatic HTTPS are off: nothing else listens, and nothing
    asks a certificate authority for anything.

    With -Tls (K34) Caddy speaks https only on -Port, with the certificate and key that the step AgentProxy put on
    the host and mounted into the container as /etc/caddy/agent.crt and /etc/caddy/agent.key. Automatic HTTPS stays
    off: the certificate comes from the NexusFleet CA, Caddy never asks Let's Encrypt or makes one of its own.

    The text is the exact content of the file on the host: Linux line endings and one line break at the end, so the
    SHA-256 of this text is the SHA-256 of that file (the AgentProxy step compares them). The same input always gives
    the same text. The caller checks every entry of -AllowFrom with Test-NexusAddressRange (Get-NexusConfig does).

    .PARAMETER Port
    The port the proxy listens on (config Agent.Proxy.Port).

    .PARAMETER TargetPort
    The port the agent is published on, on 127.0.0.1 (config Agent.Port).

    .PARAMETER AllowFrom
    The addresses and CIDR ranges that may reach the agent (config Agent.Proxy.AllowFrom).

    .PARAMETER Tls
    Serve https with the node certificate instead of plain http (config Agent.Proxy.Tls.Enabled).

    .EXAMPLE
    ConvertTo-NexusCaddyfile -Port 9101 -TargetPort 9100 -AllowFrom '10.0.0.2'

    The Caddyfile that lets only 10.0.0.2 reach the agent on 127.0.0.1:9100, through port 9101.

    .EXAMPLE
    ConvertTo-NexusCaddyfile -Port 9101 -TargetPort 9100 -AllowFrom '10.0.0.2' -Tls

    The same, over https with the node's certificate.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [ValidateRange(1, 65535)]
        [int]$Port,

        [Parameter(Mandatory)]
        [ValidateRange(1, 65535)]
        [int]$TargetPort,

        [Parameter(Mandatory)]
        [string[]]$AllowFrom,

        [switch]$Tls
    )

    # The site: plain http, or (K34) https with the certificate NexusFleet put on the host.
    if ($Tls) {
        $site = @("https://:$Port {", '    tls /etc/caddy/agent.crt /etc/caddy/agent.key')
    }
    else {
        $site = @("http://:$Port {")
    }
    $lines = @(
        '# Written by NexusFleet (Agent.Proxy, K33). Only these addresses reach the node agent; changes here are undone.'
        '{'
        '    admin off'
        '    auto_https off'
        '}'
        $site
        # A refused address is logged, so AgentReachable can name it. Never the headers: they hold the agent's token.
        '    log {'
        '        output stdout'
        '        format filter {'
        '            wrap json'
        '            fields {'
        '                request>headers delete'
        '            }'
        '        }'
        '    }'
        "    @allowed remote_ip $($AllowFrom -join ' ')"
        '    log_skip @allowed'
        "    @denied not remote_ip $($AllowFrom -join ' ')"
        '    abort @denied'
        "    reverse_proxy 127.0.0.1:$TargetPort"
        '}'
    )
    # Joined with "`n" (never the Windows line ending), plus the line break the last line has in the file.
    ($lines -join "`n") + "`n"
}
