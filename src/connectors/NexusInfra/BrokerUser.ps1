# Step 26: the node's own broker user (K45), only with Broker.PerNodeUser. Before AgentContainer (30), which puts the
# user's URL in the agent's env file. Off (the default): Get-NexusStep -Config leaves the step out (-Switch).
# The broker is the source of truth: the Test asks it whether nexusfleet-<node> exists with the right permissions, and
# reads on the host which URL the agent uses now. NexusFleet keeps no password: the only copy is in the agent's env file
# (mode 600, root only) and, as a hash, in the broker.
Register-NexusStep -Connector 'NexusInfra' -Name 'BrokerUser' -Order 26 -Switch 'Broker.PerNodeUser' -Description 'Own broker user for the agent, with only the rights it needs' -Test {
    param($Context)
    $config = $Context.Config
    if (-not $config.Broker.PerNodeUser) {
        return $true
    }
    $userName = Get-NexusBrokerUserName -NodeName $Context.HostInfo.Name
    $user = Get-NexusBrokerUser -Config $config -Name $userName
    $Context.State.BrokerUserExists = $user.Exists

    # The broker URL in the agent's env file now. sed prints only the value; it comes back as output, never as an
    # argument. An agent that already uses this user keeps its URL (and so its password).
    $envFile = ConvertTo-NexusShellArgument -Value $config.Agent.EnvFile
    $urlName = $config.Agent.EnvNames.RabbitMqUrl
    $answer = Invoke-NexusStepCommand -Context $Context -Purpose 'read the broker URL of the agent' -AllowFailure `
        -Command "sudo -n sed -n 's/^$urlName=//p' $envFile 2>/dev/null | head -n 1"
    $current = "$($answer.StdOut)".Trim()
    if ($current -and $Context.RunContext) {
        # Hidden in the log, should it ever appear in a message.
        Add-NexusLogSecret -Context $Context.RunContext -Secret $current
        Add-NexusLogSecret -Context $Context.RunContext -Secret (Get-NexusUrlPassword -Url $current)
    }
    $usesOwnUser = $false
    $uri = $null
    if ([uri]::TryCreate($current, [System.UriKind]::Absolute, [ref]$uri)) {
        $usesOwnUser = $uri.UserInfo -like "$($userName):*"
    }
    if ($usesOwnUser) {
        $Context.State.BrokerUrl = [System.Net.NetworkCredential]::new('', $current).SecurePassword
    }

    # With node-routing (K51) the rights go down to this node's own queue and keys.
    $Context.State.NodeRouting = 'node-routing' -in $Context.Features
    $wanted = Get-NexusBrokerPermission -NodeName $Context.HostInfo.Name -NodeRouting:$Context.State.NodeRouting
    $have = $user.Permission
    # For the Rollback: the rights the agent that runs now works with.
    $Context.State.PreviousPermission = $have
    $rightsOk = [bool]$have
    foreach ($right in $wanted.Keys) {
        if ($have -and $have[$right] -cne $wanted[$right]) { $rightsOk = $false }
    }

    $problems = @()
    if (-not $user.Exists) {
        $problems += "the broker has no user $userName"
    }
    elseif (-not $rightsOk) {
        $problems += "$userName does not have exactly the rights an agent needs"
    }
    if (-not $usesOwnUser) {
        $problems += "the agent does not use $userName"
        # For AgentContainer: the agent gets a new broker URL, so it must be started again.
        $Context.State.BrokerUrlChanging = $true
    }
    if ($problems.Count -gt 0) {
        $Context.State.Detail = $problems -join '; '
    }
    $problems.Count -eq 0
} -Apply {
    param($Context)
    $config = $Context.Config
    $userName = Get-NexusBrokerUserName -NodeName $Context.HostInfo.Name

    # A new password only when the agent does not have one for this user yet. Random, 48 hex characters: nothing in it
    # needs escaping in a URL or a shell.
    if (-not $Context.State.BrokerUrl) {
        if (-not $Context.Secrets) {
            throw 'the agent needs RABBITMQ_URL and INTERNAL_API_TOKEN, and none were given'
        }
        $password = [Convert]::ToHexString([System.Security.Cryptography.RandomNumberGenerator]::GetBytes(24)).ToLower()
        if ($Context.RunContext) {
            Add-NexusLogSecret -Context $Context.RunContext -Secret $password
        }
        $securePassword = [System.Net.NetworkCredential]::new('', $password).SecurePassword
        # The broker gets only the salted hash of the password (rabbitmqctl import_definitions): the password itself
        # goes to the agent's env file and nowhere else. A definitions import makes the user, or gives one that exists
        # the new hash, with no tags (no access to the management UI).
        $definitions = @{
            users = @(@{
                    name              = $userName
                    password_hash     = ConvertTo-NexusBrokerPasswordHash -Password $securePassword
                    hashing_algorithm = 'rabbit_password_hashing_sha256'
                    tags              = @()
                })
        } | ConvertTo-Json -Depth 4 -Compress
        $purpose = "create the broker user $userName"
        if ($Context.State.BrokerUserExists) {
            $purpose = "set a new password for the broker user $userName"
        }
        $null = Invoke-NexusBrokerCommand -Config $config -Purpose $purpose -Script "rmq_import $(ConvertTo-NexusShellArgument -Value $definitions)"
        if ($Context.State.BrokerUserExists) {
            $Context.State.BrokerPasswordChanged = $true
        }
        else {
            # For the Rollback: this run made the user.
            $Context.State.BrokerUserCreated = $true
        }
        # The same broker as the shared URL (scheme, host, port), only another user.
        $shared = [uri][System.Net.NetworkCredential]::new('', $Context.Secrets.RabbitMqUrl).Password
        $Context.State.BrokerUrl = ConvertTo-NexusBrokerUrl -User $userName -Password $securePassword `
            -BrokerHost $shared.Host.Trim('[', ']') -Port $shared.Port -Tls:($shared.Scheme -eq 'amqps')
        $Context.State.BrokerUrlChanging = $true
    }

    # Always set, so a user with other rights gets exactly these. Each regex is a single-quoted shell argument.
    $wanted = Get-NexusBrokerPermission -NodeName $Context.HostInfo.Name -NodeRouting:$Context.State.NodeRouting
    Set-NexusBrokerPermission -Config $config -Name $userName -Permission $wanted
} -Rollback {
    param($Context)
    $userName = Get-NexusBrokerUserName -NodeName $Context.HostInfo.Name
    # Only a user this run made is removed. A user that existed keeps its new password: the agent before this run did
    # not use it (else there would have been no new password), so nothing that worked stops working. Its rights go back
    # to what they were: an older agent cannot connect with the narrower ones.
    if (-not $Context.State.BrokerUserCreated) {
        if ($Context.State.PreviousPermission) {
            Set-NexusBrokerPermission -Config $Context.Config -Name $userName -Permission $Context.State.PreviousPermission
        }
        return
    }
    $quoted = ConvertTo-NexusShellArgument -Value $userName
    $null = Invoke-NexusBrokerCommand -Config $Context.Config -Purpose "delete the broker user $userName" `
        -Script "rmq delete_user $quoted"
} -Complete {
    param($Context)
    # An agent from before node-routing left its old queue, which keeps receiving messages nobody reads.
    if ($Context.State.NodeRouting) {
        $queue = ConvertTo-NexusShellArgument -Value "nexusinfra.node-agent.$($Context.HostInfo.Name)"
        $null = Invoke-NexusBrokerCommand -Config $Context.Config -Purpose 'delete the queue the agent used before' `
            -Script "rmq delete_queue $queue >/dev/null 2>&1 || true"
    }
}
