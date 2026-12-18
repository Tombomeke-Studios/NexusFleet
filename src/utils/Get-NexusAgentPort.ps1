function Get-NexusAgentPort {
    <#
    .SYNOPSIS
    The port the control plane calls a node's agent on: the agent proxy's port when it is on, else the agent's own.

    .DESCRIPTION
    With Agent.Proxy.Enabled (K33) the agent is published on 127.0.0.1 only, and the control plane reaches it through
    the proxy on Agent.Proxy.Port. A host's default agentUrl (http://<address>:<port>) uses this port, so turning the
    proxy on or off changes the agentUrl, and the next installation brings the agent and its registration in line.

    Another platform has its own agent section (Get-NexusAgentConfig, K27): for Portainer the port is
    PortainerAgent.Port, so a host's default agentUrl is the address Portainer calls its agent on (K38). A config
    without Platform is NexusInfra's.

    .PARAMETER Config
    The NexusFleet config (Get-NexusConfig).

    .EXAMPLE
    ConvertTo-NexusHostList -Entry $entries -AgentPort (Get-NexusAgentPort -Config (Get-NexusConfig))
    #>
    [CmdletBinding()]
    [OutputType([int])]
    param(
        [Parameter(Mandatory)]
        [hashtable]$Config
    )

    $agent = $Config.Agent
    if ($Config.Platform) {
        $agent = Get-NexusAgentConfig -Config $Config
    }
    if ($agent.Proxy -and $agent.Proxy.Enabled) {
        return [int]$agent.Proxy.Port
    }
    [int]$agent.Port
}
