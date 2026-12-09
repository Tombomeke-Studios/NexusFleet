function Assert-NexusBrokerUrl {
    <#
    .SYNOPSIS
    Checks the broker URL (RABBITMQ_URL) before anything runs on a host, and stops with a clear error when it is wrong.

    .DESCRIPTION
    A wrong broker URL is only noticed at the very end of an installation: the agent starts, cannot log in to the
    broker, and the node never becomes healthy. This check finds the usual mistakes before any host is touched (F6 in
    docs/verbeterplan.md):

      - < or > in it                   copied from an example such as amqp://<user>:<password>@<host>:5672
      - spaces in it
      - not a URL at all
      - a scheme other than amqp:// or amqps://
      - no user, or no password        the agent logs in with both

    All problems are reported in one error (NexusFleet.BrokerUrlInvalid). The error never contains the URL, the user or
    the password: only the host of a URL that is otherwise valid, which is not secret.

    A host other than -ExpectedHost (config Broker.Host, the address the preflight checks) is only a warning: the
    nodes may reach the broker under another name than this machine does.

    .PARAMETER Url
    The broker URL, as a SecureString.

    .PARAMETER ExpectedHost
    The broker host from the config (Broker.Host). Empty: no host comparison.

    .EXAMPLE
    Assert-NexusBrokerUrl -Url $rabbitMqUrl -ExpectedHost $config.Broker.Host
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [securestring]$Url,

        [string]$ExpectedHost
    )

    $plain = [System.Net.NetworkCredential]::new('', $Url).Password
    $problems = [System.Collections.Generic.List[string]]::new()

    # Decoded first, so a %3C that Set-NexusAgentSecret made of a typed < is found too.
    if ([uri]::UnescapeDataString($plain) -match '[<>]') {
        $problems.Add('it contains < or >: replace the whole placeholder of the example (e.g. <password>), brackets included')
    }
    if ($plain -match '\s') {
        $problems.Add('it contains a space or a line break')
    }

    $uri = $null
    if (-not [uri]::TryCreate($plain, [System.UriKind]::Absolute, [ref]$uri)) {
        $problems.Add('it is not a URL; expected amqp://user:password@host:5672')
    }
    else {
        if ($uri.Scheme -notin 'amqp', 'amqps') {
            # The scheme is not shown: a pasted secret could start with something that looks like one.
            $problems.Add('it does not start with amqp:// or amqps://')
        }
        # UserInfo is 'user:password'; split on the first ':' only (a password may contain ':' when encoded).
        $user, $password = $uri.UserInfo -split ':', 2
        if (-not $user) {
            $problems.Add('it has no user (amqp://user:password@host:5672)')
        }
        if (-not $password) {
            $problems.Add('it has no password (amqp://user:password@host:5672)')
        }
        if ($uri.Host -and (Test-NexusLoopbackHost -Name $uri.Host)) {
            # The host part is no secret; showing it says exactly what is wrong.
            $problems.Add("it points to $($uri.Host), the computer's own address: every node would look for the broker on itself. Set PANEL_URL in NexusInfra's .env to the panel's public address and connect again, or set Broker.Host to the address the nodes reach the control plane on (its public IP or name): in $(Join-Path -Path (Get-NexusUserFolder) -ChildPath 'config.psd1'), add Broker = @{ Host = 'nexus.example.com' }")
        }
        if ($ExpectedHost -and $problems.Count -eq 0 -and $uri.Host -ne $ExpectedHost) {
            Write-Warning ("The broker URL points to '$($uri.Host)', but Broker.Host in the config is '$ExpectedHost' " +
                '(the address the preflight checks from each host). Fine when the nodes reach the broker under that ' +
                'other name; otherwise fix one of them.')
        }
    }

    if ($problems.Count -gt 0) {
        $message = "The broker URL (RABBITMQ_URL) is not valid:`n- " + ($problems -join "`n- ") +
        "`nStore it again with Set-NexusAgentSecret (it builds the URL for you), or pass a corrected -RabbitMqUrl."
        $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                [System.ArgumentException]::new($message), 'NexusFleet.BrokerUrlInvalid', 'InvalidArgument', $null))
    }
}
