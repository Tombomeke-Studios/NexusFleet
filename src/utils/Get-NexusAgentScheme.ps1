function Get-NexusAgentScheme {
    <#
    .SYNOPSIS
    The scheme the control plane calls a node's agent with: https when the agent proxy does TLS, else http.

    .DESCRIPTION
    With Agent.Proxy.Enabled and Agent.Proxy.Tls.Enabled (K34) the agent proxy speaks https only, with a certificate of
    the NexusFleet CA. A host's default agentUrl (<scheme>://<address>:<port>, with Get-NexusAgentPort) uses this
    scheme, so turning TLS on or off changes the agentUrl, and the next installation brings the agent and its
    registration in line.

    .PARAMETER Config
    The NexusFleet config (Get-NexusConfig).

    .EXAMPLE
    ConvertTo-NexusHostList -Entry $entries -AgentPort (Get-NexusAgentPort -Config $config) -AgentScheme (Get-NexusAgentScheme -Config $config)
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [hashtable]$Config
    )

    if ($Config.Agent.Proxy.Enabled -and $Config.Agent.Proxy.Tls.Enabled) {
        return 'https'
    }
    'http'
}
