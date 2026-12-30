# Step 50: NexusInfra can control the node, not only see it.
# "Healthy" (step 40) says the heartbeats arrive: the node calls the broker. Deploying, files, the console and
# backups go the other way: the orchestrator calls the agent at the node's agentUrl, with the INTERNAL_API_TOKEN.
# A closed or unforwarded port, or a different token, leaves a node that is healthy but cannot run anything.
# GET /nodes/<id>/disk is the smallest NexusInfra call that makes that trip: it only reads, it is for platform
# administrators, and NexusInfra answers 502 when the agent cannot be reached or refuses the token.
Register-NexusStep -Connector 'NexusInfra' -Name 'AgentReachable' -Order 50 -Description 'NexusInfra reaches the agent' -Test {
    param($Context)
    try {
        $null = Invoke-NexusStepApi -Context $Context -Method GET -Path "/nodes/$($Context.HostInfo.Name)/disk"
        $true
    }
    catch {
        $false
    }
} -Apply {
    param($Context)
    # Nothing to change here: check once more, and when it still fails, say what to look at.
    try {
        $null = Invoke-NexusStepApi -Context $Context -Method GET -Path "/nodes/$($Context.HostInfo.Name)/disk"
    }
    catch {
        $caught = $_
        $name = $Context.HostInfo.Name
        # The two ways NexusInfra reaches an agent fail for different reasons, so each gets its own advice.
        if ($Context.HostInfo.Reach -eq 'outbound') {
            throw "NexusInfra cannot reach the agent of $name over its agent link: $($caught.Exception.Message) " +
            "Does the agent reach $($Context.LinkUrl) (see: sudo docker logs $($Context.Config.Agent.ContainerName)), " +
            'and does a proxy in front of the gateway pass WebSocket connections?'
        }
        # With the agent proxy on (K33) the control plane calls the proxy's port, and the proxy only lets AllowFrom in.
        $port = Get-NexusAgentPort -Config $Context.Config
        $allowList = if ($Context.Config.Agent.Proxy.Enabled) { ', is its address in Agent.Proxy.AllowFrom' } else { '' }
        # Caddy logs who it refused. When someone asked for /disk, that was most likely NexusInfra, just now (K54).
        $refused = ''
        if ($Context.Config.Agent.Proxy.Enabled) {
            $proxyName = ConvertTo-NexusShellArgument -Value $Context.Config.Agent.Proxy.ContainerName
            $log = Invoke-NexusStepCommand -Context $Context -Purpose 'read who the agent proxy refused' -AllowFailure `
                -Command "sudo -n docker logs --since 2m $proxyName 2>&1 | grep '`"uri`":`"/disk' | tail -n 20"
            $addresses = @([regex]::Matches("$($log.StdOut)", '"remote_ip":"([0-9A-Fa-f:.]+)"') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
            if ($addresses) {
                $refused = " The agent proxy refused $($addresses -join ', ') just now. Is that your NexusInfra server? Then set " +
                "Agent = @{ Proxy = @{ AllowFrom = @('$($addresses -join "', '")') } } in $(Join-Path -Path (Get-NexusUserFolder) -ChildPath 'config.psd1')."
            }
        }
        # Which token NexusInfra calls the agent with: the node's own (K50), or the shared one.
        $tokenAdvice = 'is the INTERNAL_API_TOKEN the same as in its .env?'
        if ($Context.State.AgentToken) {
            $tokenAdvice = 'does it still work after Install-NexusNode -Force, which gives the agent a new token?'
        }
        throw "NexusInfra cannot reach the agent of $name at $($Context.HostInfo.AgentUrl): " +
        "$($caught.Exception.Message) Can the control plane open port $port on this host " +
        "(firewall, port forwarding, the agentUrl in the inventory)$allowList, and $tokenAdvice$refused"
    }
}
