# Step 27: a token of its own for this node's agent (K50, NexusInfra #582). Without it every agent accepts the one shared
# INTERNAL_API_TOKEN, so whoever takes over one node can call every other agent. With it, NexusInfra calls this agent
# with a token that opens no other one, and the shared token never reaches the host.
# NexusInfra makes the token (POST /nodes/<id>/agent-token) and shows it once; the step AgentContainer (30) puts it in
# the agent's env file, the only place NexusFleet leaves it. A NexusInfra without this (0.4) names no agentToken in
# GET /nodes: then this step has nothing to do and the shared token is used, as before.
Register-NexusStep -Connector 'NexusInfra' -Name 'AgentToken' -Order 27 -Description 'Own token for the agent, when NexusInfra supports it' -Test {
    param($Context)
    $agent = $Context.Config.Agent
    $name = $Context.HostInfo.Name
    $nodes = @(Invoke-NexusStepApi -Context $Context -Method GET -Path '/nodes')
    $supported = @($nodes | Where-Object { $null -ne $_.agentToken }).Count -gt 0
    if (-not $supported) {
        return $true
    }
    $node = $nodes | Where-Object id -EQ $name
    $Context.State.NodeHadToken = [bool]$node.agentToken

    # The token in the agent's env file now. sed prints only the value, and it is hidden in the log.
    $envFile = ConvertTo-NexusShellArgument -Value $agent.EnvFile
    $tokenName = $agent.EnvNames.AgentToken
    $answer = Invoke-NexusStepCommand -Context $Context -Purpose 'read the token of the agent' -AllowFailure `
        -Command "sudo -n sed -n 's/^$tokenName=//p' $envFile 2>/dev/null | head -n 1"
    $current = "$($answer.StdOut)".Trim()
    if ($current -and $Context.RunContext) {
        Add-NexusLogSecret -Context $Context.RunContext -Secret $current
    }

    $problem = $null
    if (-not $agent.PerNodeToken) {
        # Switched off: both sides go back to the shared token.
        if ($node.agentToken -or $current) {
            $problem = 'the agent has a token of its own, and Agent.PerNodeToken is off'
        }
    }
    elseif (-not $node.agentToken -or -not $current) {
        $problem = 'the agent has no token of its own'
    }
    elseif ($Context.Force) {
        # -Force repairs: a token NexusInfra cannot use to call this agent is replaced. One that works is kept.
        try {
            $null = Invoke-NexusStepApi -Context $Context -Method GET -Path "/nodes/$name/disk"
        }
        catch {
            $problem = 'NexusInfra cannot call the agent with the token it has'
        }
    }

    if ($problem) {
        $Context.State.Detail = $problem
        # For AgentContainer: another token means another env file, so a new container.
        $Context.State.AgentTokenChanging = $true
        return $false
    }
    if ($current) {
        $Context.State.AgentToken = [System.Net.NetworkCredential]::new('', $current).SecurePassword
    }
    $true
} -Apply {
    param($Context)
    $path = "/nodes/$($Context.HostInfo.Name)/agent-token"
    if (-not $Context.Config.Agent.PerNodeToken) {
        if ($Context.State.NodeHadToken) {
            $null = Invoke-NexusStepApi -Context $Context -Method DELETE -Path $path
        }
        return
    }
    # From this answer on NexusInfra uses only the new token for this node, so AgentContainer follows right after.
    try {
        $minted = Invoke-NexusStepApi -Context $Context -Method POST -Path $path
    }
    catch {
        $caught = $_
        if ($caught.Exception.Message -match 'SECRETS_KEY') {
            throw "$($caught.Exception.Message) Fix: set SECRETS_KEY in NexusInfra's .env and restart it, or turn Agent.PerNodeToken off in the config (every agent then shares one token)."
        }
        throw
    }
    if ($Context.RunContext) {
        Add-NexusLogSecret -Context $Context.RunContext -Secret $minted.token
    }
    $Context.State.AgentToken = [System.Net.NetworkCredential]::new('', $minted.token).SecurePassword
    $Context.State.AgentTokenMinted = $true
} -Rollback {
    param($Context)
    # The agent that ran before (AgentContainer has already brought it back) knows only the shared token: NexusInfra must
    # use that again. When the node had a token before this run, that one did not work or was lost, so there is nothing
    # to go back to; the next installation makes a new one.
    if ($Context.State.AgentTokenMinted -and -not $Context.State.NodeHadToken) {
        $null = Invoke-NexusStepApi -Context $Context -Method DELETE -Path "/nodes/$($Context.HostInfo.Name)/agent-token"
    }
}
