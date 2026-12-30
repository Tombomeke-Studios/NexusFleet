function Install-NexusNode {
    <#
    .SYNOPSIS
    Turns Linux hosts into healthy NexusInfra nodes, in parallel, idempotent, with a rollback per host.

    .DESCRIPTION
    For every host from Import-NexusInventory, Install-NexusNode does what adding a machine to NexusInfra takes by
    hand, and checks before each step whether it is still needed:

      1. Preflight   the checks of Test-NexusHost; a host that is not ready is not touched at all
      2. Docker      installs Docker Engine (Ubuntu's docker.io package) when it is missing, and starts it
      3. RegisterNode  registers the node in NexusInfra (POST /nodes) with its name, location and agentUrl
      3b. BrokerUser  only with Broker.PerNodeUser (K45): gives the node its own broker user nexusfleet-<name> with
                     only the rights its agent needs, made with rabbitmqctl over ssh on the control plane
      3c. AgentToken, AgentAuthority  when NexusInfra supports it: a token for this agent alone (K50), and NexusInfra
                     trusts the certificate of this node (K54)
      4. AgentContainer  starts the NexusInfra node agent with every option it needs, including the three that
                     fail silently when forgotten: the restart policy, the published port and the backups volume
      4b. AgentProxy  puts Caddy in front of a direct agent, so only the NexusInfra server reaches it (K33, K54)
      5. VerifyHealthy  waits until NexusInfra reports the node healthy (at most Health.VerifyTimeoutSeconds)
      6. AgentReachable checks that NexusInfra can call the agent (GET /nodes/<id>/disk), not only hear it

    Each step first checks whether the host is already in order for it; only then does it change something. So a
    second run on a finished host changes nothing (Changed = $false), and a host that was half done is finished.
    When a step fails, everything this run changed on that host is undone in reverse order; what was already there
    before the run is left alone. The result says per step what happened.

    Hosts run at the same time, at most -ThrottleLimit at once. One failing host never stops the others: every host
    gets its own result.

    -WhatIf is the dry run: per host only the checks run, and each step reports AlreadyDone or WouldApply. Nothing on
    the hosts or in NexusInfra changes, and no secrets are needed. With -Confirm you are asked per host; a host you
    decline only gets its plan.

    The agent needs two of NexusInfra's secrets, the broker URL and the INTERNAL_API_TOKEN. They come from the
    parameters, or else from where Set-NexusAgentSecret stored them (Agent.SecretNames in the config), or else from
    NexusInfra's own .env when ControlPlane.EnvFile says where it is (read on every run, never stored). The broker URL
    is checked before any host is touched (amqp:// or amqps://, a user and a password, no < or > of an example);
    a wrong one stops the run with NexusFleet.BrokerUrlInvalid. They reach the host over the
    stdin of ssh and are written there to /etc/nexusinfra/agent.env (mode 600, root only); they never appear on a
    command line, and every log of the run has them redacted.

    A warning says when the agent's port of a node is open to everyone, or when its traffic is not encrypted, and how
    to fix that (docs/security.md); once per run, in a dry run too. It does not stop the installation.

    With Platform = 'Portainer' in the config (docs/connectors.md) the steps are those of Portainer: Docker, the
    Portainer agent container (port 9001), the environment registered through Portainer's API, and a check that
    Portainer reports it up. Its one secret is the AGENT_SECRET it shares with the Portainer server: -AgentSecret, or
    the one stored with Set-NexusAgentSecret -AgentSecret.

    .PARAMETER InputObject
    The hosts to install: NexusFleet.Host objects from Import-NexusInventory, usually through the pipeline.

    .PARAMETER RabbitMqUrl
    The broker URL the agents connect to, amqp://user:password@broker:5672, as a SecureString. Default: the secret
    stored by Set-NexusAgentSecret (Agent.SecretNames.RabbitMqUrl), else built from NexusInfra's .env
    (ControlPlane.EnvFile). Not needed with -WhatIf.

    .PARAMETER InternalApiToken
    NexusInfra's INTERNAL_API_TOKEN, shared by the orchestrator and the agents, as a SecureString. Default: the
    secret stored by Set-NexusAgentSecret (Agent.SecretNames.InternalApiToken), else read from NexusInfra's .env
    (ControlPlane.EnvFile). Not needed with -WhatIf.

    .PARAMETER AgentSecret
    Only for Platform Portainer: the AGENT_SECRET of the Portainer server, as a SecureString. Default: the secret
    stored by Set-NexusAgentSecret -AgentSecret (Portainer.AgentSecretName). Not needed with -WhatIf.

    .PARAMETER Force
    Recreate the agent container on every host, even when it looks in order. Use it after changing the broker
    password or the INTERNAL_API_TOKEN: the check never reads the secrets back from a host, so it cannot see a change.

    .PARAMETER ThrottleLimit
    How many hosts are installed at the same time (1-256). Default: Install.ThrottleLimit from the config. 1 installs
    them one after the other, in the order of the inventory.

    .EXAMPLE
    Import-NexusInventory ./config/inventory.json | Install-NexusNode -WhatIf

    Shows per host what would be done, and changes nothing.

    .EXAMPLE
    Import-NexusInventory ./config/inventory.json | Install-NexusNode | Format-Table Host, Success, Changed, Step, Error

    Installs every host and shows one line per host. Run it again: every host then reports Changed = False.

    .EXAMPLE
    $broker = Read-Host -AsSecureString -Prompt 'RABBITMQ_URL'; $internal = Read-Host -AsSecureString -Prompt 'INTERNAL_API_TOKEN'; Import-NexusInventory ./config/inventory.json | Install-NexusNode -RabbitMqUrl $broker -InternalApiToken $internal

    Passes the agent's secrets as parameters instead of reading the stored ones.

    .EXAMPLE
    (Import-NexusInventory ./config/inventory.json | Install-NexusNode -ThrottleLimit 1 | Where-Object Host -EQ 'node-home01').Steps

    Installs the hosts one by one and shows what happened in every step of one host.

    .EXAMPLE
    Import-NexusInventory ./config/inventory.json | Install-NexusNode -Force

    After changing the broker password: recreates the agent on every host with the new secrets.

    .INPUTS
    NexusFleet.Host
    The hosts from Import-NexusInventory.

    .OUTPUTS
    NexusFleet.InstallResult
    Host, Success, PlanOnly (a -WhatIf result), Changed (did this run change anything), Step (where it failed),
    Error, Steps (per step: Step, Outcome AlreadyDone/Applied/WouldApply/Failed/NotRun, Rollback Done/Failed, Error),
    Preflight (the checks of Test-NexusHost).

    .NOTES
    Needs Connect-NexusInfra first (error NexusFleet.NotConnected otherwise), with a token that has the scopes write
    and admin. The hosts need what Test-NexusHost checks: SSH with a key, sudo without a password, Ubuntu, disk
    space, and the broker reachable from the host; the orchestrator must reach each host's agentUrl. Store the
    agent's secrets once with Set-NexusAgentSecret (it asks for them and builds the broker URL).
    Error ids: NexusFleet.BrokerUrlInvalid (also a broker on localhost), NexusFleet.AgentLinkLoopback (an outbound
    host, and an agent link URL on localhost), NexusFleet.AgentUrlNotHttps (Agent.Proxy.Tls on, and an agentUrl with
    http://), NexusFleet.TokenNotStored (no secret stored and no .env set),
    NexusFleet.EnvFileUnreadable, NexusFleet.EnvFileIncomplete, NexusFleet.NotConnected.
    Logs: logs/<RunId>/<host>.log per host and run.log for the run, in your NexusFleet user folder. Called by
    Add-NexusNode, Update-NexusNode or Sync-NexusFleet, it writes into the run of that command.

    .LINK
    https://github.com/Tombomeke-Studios/NexusFleet/blob/dev/docs/user-guide.md#install-nexusnode

    .LINK
    about_NexusFleet

    .LINK
    Test-NexusHost

    .LINK
    Get-NexusFleetStatus
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory, ValueFromPipeline)]
        [PSTypeName('NexusFleet.Host')]
        [pscustomobject[]]$InputObject,

        [securestring]$RabbitMqUrl,

        [securestring]$InternalApiToken,

        [securestring]$AgentSecret,

        [switch]$Force,

        [ValidateRange(1, 256)]
        [int]$ThrottleLimit
    )

    begin {
        $hosts = [System.Collections.Generic.List[object]]::new()
    }

    process {
        # Only collect here; the parallel work starts in end, when all hosts are known.
        foreach ($item in $InputObject) {
            $hosts.Add($item)
        }
    }

    end {
        $session = Get-NexusSession
        $config = Get-NexusConfig
        if (-not $PSBoundParameters.ContainsKey('ThrottleLimit')) {
            $ThrottleLimit = $config.Install.ThrottleLimit
        }

        # The platform may still have to work out something about these hosts, e.g. who may reach their agents (K54).
        if ((Get-NexusConnector -Name $config.Platform).Operation.ResolveHosts -and $hosts.Count -gt 0) {
            $hosts = @(Invoke-NexusPlatformOperation -Name 'ResolveHosts' -Config $config -Context @{ HostInfo = $hosts.ToArray() })
        }

        # ShouldProcess does not work inside -Parallel, so -WhatIf / -Confirm are decided here, per host.
        $stepNames = @(Get-NexusStep -Connector $config.Platform -Config $config).Name -join ', '
        $work = foreach ($hostInfo in $hosts) {
            [pscustomobject]@{
                HostInfo = $hostInfo
                PlanOnly = -not $PSCmdlet.ShouldProcess($hostInfo.Name, "Turn into a $($config.Platform) node ($stepNames)")
            }
        }

        # With TLS to the agent proxy (K34) the proxy speaks https only: an agentUrl with http:// would leave the node
        # unreachable for the orchestrator. Stop before any host is touched. (The default agentUrl is https already.)
        $tls = $config.Agent.Proxy.Enabled -and $config.Agent.Proxy.Tls.Enabled
        if ($tls) {
            $plainHosts = @($hosts | Where-Object { $_.Reach -ne 'outbound' -and $_.AgentUrl -notmatch '^https://' })
            if ($plainHosts.Count -gt 0) {
                $message = "Agent.Proxy.Tls.Enabled is on, so the agent proxy speaks https only, but these hosts have an agentUrl that is not https: " +
                "$(($plainHosts | ForEach-Object { "$($_.Name) ($($_.AgentUrl))" }) -join ', '). Fix: remove agentUrl from the inventory " +
                "(the default is https://<address>:$($config.Agent.Proxy.Port)), or write it with https://."
                $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                        [System.ArgumentException]::new($message), 'NexusFleet.AgentUrlNotHttps', 'InvalidArgument', $plainHosts[0].Name))
            }
        }

        # The agent's secrets, only when something will really be installed (a dry run needs none).
        $secrets = $null
        if (@($work | Where-Object { -not $_.PlanOnly }).Count -gt 0) {
            # The platform finds and checks its own secrets (K28): what was passed, else what is stored, else (for
            # NexusInfra) its .env (K23). A wrong one stops the run here, before any host is touched.
            $given = @{}
            foreach ($key in 'RabbitMqUrl', 'InternalApiToken', 'AgentSecret') {
                if ($PSBoundParameters.ContainsKey($key)) { $given[$key] = $PSBoundParameters[$key] }
            }
            $secrets = Invoke-NexusPlatformOperation -Name 'GetSecrets' -Config $config -Context @{ Given = $given }

            # An agent with reach outbound dials the link URL. Derived from a panel address on localhost (NexusFleet on
            # the control plane itself), it would dial its own machine: stop before any host is touched.
            if (@($work | Where-Object { -not $_.PlanOnly -and $_.HostInfo.Reach -eq 'outbound' }).Count -gt 0) {
                $linkUrl = Get-NexusAgentLinkUrl -Link $config.Agent.Link -BaseUrl (Get-NexusPublicUrl -Session $session)
                if (Test-NexusLoopbackHost -Name ([uri]$linkUrl).Host) {
                    $message = "The agent link URL $linkUrl points to this computer's own address, so an outbound agent would dial its own machine. " +
                    "Set PANEL_URL in NexusInfra's .env to the panel's public address and connect again, or set Agent.Link.Url to the address the nodes reach the panel on: in $(Join-Path -Path (Get-NexusUserFolder) -ChildPath 'config.psd1'), add Agent = @{ Link = @{ Url = 'wss://nexus.example.com/agent-link' } }."
                    $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                            [System.ArgumentException]::new($message), 'NexusFleet.AgentLinkLoopback', 'InvalidArgument', $linkUrl))
                }
            }
        }

        # The NexusFleet CA signs each node's certificate (K34). It is made here, once, before the hosts run in
        # parallel: two hosts must never each make a CA of their own. A dry run makes nothing.
        # With TLS on the broker (K53) every agent, outbound too, trusts the same CA.
        $signed = @($work | Where-Object { -not $_.PlanOnly -and ($config.Broker.Tls -or ($tls -and $_.HostInfo.Reach -ne 'outbound')) })
        if ($config.Platform -eq 'NexusInfra' -and $signed.Count -gt 0) {
            $authority = Get-NexusCertificateAuthority -Create
            Write-Verbose "Node certificates are signed by $($authority.Subject), valid until $($authority.NotAfter)."
        }

        # Every secret of this run is redacted from its logs: the API token, the agent secrets, and a broker password
        # on its own, because an error message can show it without the rest of the URL.
        $secureList = @($session.Token)
        if ($secrets) { $secureList += @($secrets.Values) }
        $plain = foreach ($secure in $secureList) {
            if ($secure) { [System.Net.NetworkCredential]::new('', $secure).Password }
        }
        if ($secrets -and $secrets.RabbitMqUrl) {
            $plain = @($plain) + @(Get-NexusUrlPassword -Url ([System.Net.NetworkCredential]::new('', $secrets.RabbitMqUrl).Password))
        }
        $run = Initialize-NexusRunContext -LogRoot $config.Log.Directory -KeepRuns $config.Log.KeepRuns -Secret $plain
        $planCount = @($work | Where-Object PlanOnly).Count
        Write-NexusLog -Context $run -Message ("Install on $($hosts.Count) host(s), $ThrottleLimit at a time" +
            $(if ($planCount) { "; $planCount host(s) plan only" } else { '' }))

        # An open port or readable traffic is said, not changed (K52), in a dry run too. The platform knows which.
        if ((Get-NexusConnector -Name $config.Platform).Operation.GetWarnings) {
            foreach ($warning in Invoke-NexusPlatformOperation -Name 'GetWarnings' -Config $config -Context @{ HostInfo = @($hosts); Session = $session }) {
                if ($run.Warned -notcontains $warning.Id) {
                    if ($null -ne $run.Warned) { $run.Warned.Add($warning.Id) }
                    Write-Warning $warning.Message
                    Write-NexusLog -Context $run -Level Warning -Message $warning.Message
                }
            }
        }

        # Every host on its own, $ThrottleLimit at a time (see Invoke-NexusHostLoop); one result per host, always.
        # Importing the module in a runspace also registers the steps there.
        $loop = @{
            InputObject     = @($work | ForEach-Object { @{ HostInfo = $_.HostInfo; PlanOnly = $_.PlanOnly } })
            FunctionName    = 'Invoke-NexusHostInstall'
            Parameter       = @{ Config = $config; Session = $session; Secrets = $secrets; Force = [bool]$Force; RunContext = $run }
            FailureFunction = 'ConvertTo-NexusInstallFailure'
            ThrottleLimit   = $ThrottleLimit
            Activity        = 'NexusFleet install'
        }
        $results = @(Invoke-NexusHostLoop @loop)

        $succeeded = @($results | Where-Object Success).Count
        $changed = @($results | Where-Object Changed).Count
        Write-NexusLog -Context $run -Message "Install done: $succeeded of $($hosts.Count) host(s) succeeded, $changed changed"
        foreach ($result in $results) {
            $result
        }
    }
}
