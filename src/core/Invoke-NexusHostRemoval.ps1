function Invoke-NexusHostRemoval {
    <#
    .SYNOPSIS
    Removes one node: deregisters it on the platform and removes the agent from its host. Never throws.

    .DESCRIPTION
    The per-host work of Remove-NexusNode (E3: tested directly, the parallel loop around it stays thin).
      1. Host   one ssh call: is the agent container there, and its env file? Nothing is changed.
      2. Node   the connector's GetNodes: is the node registered?
      3. Node   the connector's RemoveNode. The platform may refuse (NexusFleet.NodeInUse: NexusInfra while the node
                hosts a running server); the host is then left alone, so a refused removal changes nothing.
      3b. Access the node's own access to the platform, when the connector has RemoveNodeAccess (NexusInfra: its
                broker user with Broker.PerNodeUser, K45), before the agent goes, so its credentials stop working at once.
      4. Agent  removes the agent container and its env file (it holds the secrets) from the host, and the agent
                proxy with its Caddyfile (and TLS certificate and key, K34) when there is one (Agent.Proxy, K33).
      5. Node   a heartbeat the agent sent just before it stopped can make the platform create the node again
                (NexusInfra does), so the node is looked up once more and removed again when it is back.
    Only what is there is removed, so a second run changes nothing (Changed = $false). Docker and the backups volume
    stay: Docker may have been on the host before NexusFleet, and the volume is data.

    With -PlanOnly only 1, 2 and the look-up of 3b run (the dry run of -WhatIf). A dry run cannot see whether the platform would refuse
    the node: only the removal itself answers that.

    Returns one NexusFleet.RemoveResult: Host, Success, PlanOnly, Changed, Step (where it failed), Error, Node and
    Agent (Absent, Present, Removed, WouldRemove, or Unknown for a host that was not reached), and BrokerUser (NotUsed,
    Absent, WouldRemove, Removed, or Unknown when it stopped before looking at the user).

    .PARAMETER HostInfo
    A NexusFleet.Host from Import-NexusInventory.

    .PARAMETER Config
    The NexusFleet config (Get-NexusConfig).

    .PARAMETER Session
    The connection from Connect-NexusInfra (passed in: in a parallel runspace the module's session does not exist).

    .PARAMETER PlanOnly
    Only check and report what would be removed.

    .PARAMETER IgnoreUnreachableHost
    Deregister the node even when its host cannot be reached over ssh (a machine that is gone). Without it an
    unreachable host is a failure and nothing is changed.

    .PARAMETER RunContext
    Optional run context: the outcome is then logged in the host's log.

    .EXAMPLE
    Invoke-NexusHostRemoval -HostInfo $host -Config (Get-NexusConfig) -Session (Get-NexusSession)
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [PSTypeName('NexusFleet.Host')]
        [pscustomobject]$HostInfo,

        [Parameter(Mandatory)]
        [hashtable]$Config,

        [Parameter(Mandatory)]
        [PSTypeName('NexusFleet.Session')]
        [pscustomobject]$Session,

        [switch]$PlanOnly,

        [switch]$IgnoreUnreachableHost,

        [PSTypeName('NexusFleet.RunContext')]
        [pscustomobject]$RunContext
    )

    $result = [pscustomobject]@{
        PSTypeName = 'NexusFleet.RemoveResult'
        Host       = $HostInfo.Name
        Success    = $false
        PlanOnly   = [bool]$PlanOnly
        Changed    = $false
        Step       = $null
        Error      = $null
        Node       = 'Unknown'
        Agent      = 'Unknown'
        BrokerUser = 'Unknown'
    }
    $name = $HostInfo.Name

    try {
        $ssh = Get-NexusSshParameter -HostInfo $HostInfo -Config $Config
        # The agent container of the configured platform (K27): Agent for NexusInfra, PortainerAgent for Portainer.
        $agent = $Config.Agent
        if ($Config.Platform) {
            $agent = Get-NexusAgentConfig -Config $Config
        }
        $container = ConvertTo-NexusShellArgument -Value $agent.ContainerName
        $envFile = ConvertTo-NexusShellArgument -Value $agent.EnvFile
        # What an installation keeps until it succeeded (#243); an interrupted one may have left it behind.
        $previous = ConvertTo-NexusShellArgument -Value "$($agent.ContainerName)-previous"
        $envPrevious = ConvertTo-NexusShellArgument -Value "$($agent.EnvFile).previous"
        # The agent proxy (K33, NexusInfra's Agent.Proxy) and what an interrupted installation kept of it.
        $proxy = ConvertTo-NexusShellArgument -Value $Config.Agent.Proxy.ContainerName
        $proxyPrevious = ConvertTo-NexusShellArgument -Value "$($Config.Agent.Proxy.ContainerName)-previous"
        $caddyfile = ConvertTo-NexusShellArgument -Value $Config.Agent.Proxy.ConfigFile
        # Its files: the Caddyfile and, with TLS (K34), the certificate and its key; each with its .previous.
        $proxyFiles = @($Config.Agent.Proxy.ConfigFile, $Config.Agent.Proxy.Tls.CertificateFile, $Config.Agent.Proxy.Tls.KeyFile |
                Where-Object { $_ } | ForEach-Object { ConvertTo-NexusShellArgument -Value $_; ConvertTo-NexusShellArgument -Value "$_.previous" }) -join ' '

        # 1. What is on the host? Printed as key=value lines; nothing is changed.
        $result.Step = 'Host'
        $look = "if sudo -n true 2>/dev/null; then echo sudo=yes; else echo sudo=no; fi; " +
        "if sudo -n docker inspect $container >/dev/null 2>&1; then echo exists=yes; else echo exists=no; fi; " +
        "if sudo -n test -e $envFile; then echo envfile=yes; else echo envfile=no; fi; " +
        "if sudo -n docker inspect $previous >/dev/null 2>&1 || sudo -n test -e $envPrevious; then echo previous=yes; else echo previous=no; fi; " +
        "if sudo -n docker inspect $proxy >/dev/null 2>&1 || sudo -n docker inspect $proxyPrevious >/dev/null 2>&1 || sudo -n test -e $caddyfile; then echo proxy=yes; else echo proxy=no; fi"
        $answer = Invoke-NexusHostCommand @ssh -Command $look
        $reachable = -not $answer.TransportFailed
        if (-not $reachable -and -not $IgnoreUnreachableHost) {
            throw "cannot reach $($HostInfo.Address):$($HostInfo.Port) over ssh, nothing was changed: $($answer.StdErr)"
        }
        $facts = ConvertFrom-NexusFactLine -Text $answer.StdOut
        # Without sudo every look below says "no": the agent would seem absent, keep running, and its next heartbeat would
        # make the node again (#324).
        if ($facts.sudo -eq 'no') {
            throw "$($HostInfo.User) may not use sudo without a password on $name, so NexusFleet cannot see or remove the agent; nothing was changed. " +
            "Fix: Add-NexusNode -Address $($HostInfo.Address) -User $($HostInfo.User) sets it up, or allow it on the host."
        }
        $containerThere = $facts.exists -eq 'yes'
        $agentThere = $containerThere -or $facts.envfile -eq 'yes' -or $facts.previous -eq 'yes' -or $facts.proxy -eq 'yes'
        if ($reachable) {
            $result.Agent = if ($agentThere) { 'Present' } else { 'Absent' }
        }

        # 2. Is the node registered? The platform's id of it is needed to remove it.
        $result.Step = 'Node'
        $node = @(Invoke-NexusPlatformOperation -Name 'GetNodes' -Config $Config -Context @{ Session = $Session }) | Where-Object Name -EQ $name | Select-Object -First 1
        $nodeThere = [bool]$node
        $result.Node = if ($nodeThere) { 'Present' } else { 'Absent' }

        # A platform may give each node its own access, to revoke on removal (NexusInfra: a broker user, K45).
        $revoke = $Config.Platform -and (Get-NexusConnector -Name $Config.Platform).Operation.ContainsKey('RemoveNodeAccess')
        if (-not $revoke) { $result.BrokerUser = 'NotUsed' }

        if ($PlanOnly) {
            if ($nodeThere) { $result.Node = 'WouldRemove' }
            if ($agentThere) { $result.Agent = 'WouldRemove' }
            if ($revoke) {
                $result.Step = 'Access'
                $result.BrokerUser = Invoke-NexusPlatformOperation -Name 'RemoveNodeAccess' -Config $Config -Context @{ Name = $name; PlanOnly = $true }
            }
        }
        else {
            # 3. Deregister first: the platform may refuse (NexusInfra: running servers), and then the host stays as it is.
            if ($nodeThere) {
                try {
                    $null = Invoke-NexusPlatformOperation -Name 'RemoveNode' -Config $Config -Context @{ Session = $Session; Id = $node.Id }
                }
                catch {
                    $caught = $_
                    if ($caught.FullyQualifiedErrorId -like 'NexusFleet.NodeInUse*') {
                        throw "$($caught.Exception.Message), nothing was changed. Stop or move what runs on it first."
                    }
                    throw
                }
                $result.Node = 'Removed'
                $result.Changed = $true
            }

            # 3b. Its own access next, before the agent goes: from here on the node's credentials no longer work.
            if ($revoke) {
                $result.Step = 'Access'
                $result.BrokerUser = Invoke-NexusPlatformOperation -Name 'RemoveNodeAccess' -Config $Config -Context @{ Name = $name; PlanOnly = $false }
                if ($result.BrokerUser -eq 'Removed') {
                    $result.Changed = $true
                }
            }

            # 4. The agent container and its env file. Only what step 1 saw, so a missing one is not an error.
            if ($agentThere) {
                $result.Step = 'Agent'
                $remove = "sudo -n rm -f $envFile"
                if ($agent.CaFile) {
                    # The CA certificate the agent trusted for TLS to the broker (K53).
                    $remove += " $(ConvertTo-NexusShellArgument -Value $agent.CaFile)"
                }
                if ($containerThere) {
                    $remove = "sudo -n docker rm -f $container >/dev/null && $remove"
                }
                $remove += " && { sudo -n docker rm -f $previous >/dev/null 2>&1 || true; sudo -n rm -f $envPrevious; }"
                $remove += " && { sudo -n docker rm -f $proxy $proxyPrevious >/dev/null 2>&1 || true; sudo -n rm -f $proxyFiles; }"
                $removed = Invoke-NexusHostCommand @ssh -Command $remove
                if (-not $removed.Succeeded) {
                    throw "could not remove the agent from $name (exit $($removed.ExitCode)): $($removed.StdErr)"
                }
                $result.Agent = 'Removed'
                $result.Changed = $true
            }

            # 5. A last heartbeat of the agent that just stopped can create the node again (NexusInfra does).
            if ($nodeThere -and $containerThere) {
                $result.Step = 'Node'
                $back = @(Invoke-NexusPlatformOperation -Name 'GetNodes' -Config $Config -Context @{ Session = $Session }) | Where-Object Name -EQ $name | Select-Object -First 1
                if ($back) {
                    $null = Invoke-NexusPlatformOperation -Name 'RemoveNode' -Config $Config -Context @{ Session = $Session; Id = $back.Id }
                }
            }
        }
        $result.Success = $true
        $result.Step = $null
    }
    catch {
        $result.Error = $_.Exception.Message
    }

    if ($RunContext) {
        $message = if ($result.Success) { "node $($result.Node), agent $($result.Agent)" } else { $result.Error }
        $level = if ($result.Success) { 'Info' } else { 'Error' }
        Write-NexusLog -Context $RunContext -HostName $name -Step 'Remove' -Level $level -Message $message
    }
    $result
}
