function Get-NexusTrafficWarning {
    <#
    .SYNOPSIS
    Returns the warnings about nodes whose agent port is open or whose traffic can be read on the network.

    .DESCRIPTION
    NexusInfra's operation GetWarnings, which Install-NexusNode shows (K52). The safe settings cannot be the
    default: the agent proxy needs the address of the NexusInfra server, and TLS needs a file on that server. So
    NexusFleet says when they are off, and how to turn them on.

    - A direct host without the agent proxy: anyone who reaches the machine reaches the agent, over plain HTTP.
    - A direct host with the proxy but without TLS: only the NexusInfra server gets in, but the token is readable.
    - Any host while the broker connection has no TLS (Broker.Tls): the broker password is readable.
    - An outbound host whose link is ws://: no open port, but the link is not encrypted.

    One warning per kind, naming the hosts. Returns objects with Id (the kind) and Message; nothing when all is well.

    .PARAMETER HostInfo
    The hosts (NexusFleet.Host).

    .PARAMETER Config
    The config (Get-NexusConfig).

    .PARAMETER Session
    The connection (Get-NexusSession), for the address outbound agents connect to.

    .EXAMPLE
    Get-NexusTrafficWarning -HostInfo $hosts -Config $config -Session $session | ForEach-Object { Write-Warning $_.Message }
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [pscustomobject[]]$HostInfo,

        [Parameter(Mandatory)]
        [hashtable]$Config,

        [Parameter(Mandatory)]
        [pscustomobject]$Session
    )

    $agent = $Config.Agent
    $direct = @($HostInfo | Where-Object { $_.Reach -ne 'outbound' }).Name -join ', '
    $outbound = @($HostInfo | Where-Object { $_.Reach -eq 'outbound' }).Name -join ', '

    if ($direct -and -not $agent.Proxy.Enabled) {
        [pscustomobject]@{
            Id      = 'AgentPortOpen'
            Message = "The agent of $direct listens on port $($agent.Port) for everyone who can reach the machine, and the token NexusInfra sends it is not encrypted. " +
            'Fix: run Start-NexusFleetSetup, which offers to protect it, or turn on Agent.Proxy with Tls (docs/security.md#the-agent-proxy). For a NexusInfra on https, reach outbound opens no port at all.'
        }
    }
    elseif ($direct -and -not $agent.Proxy.Tls.Enabled) {
        [pscustomobject]@{
            Id      = 'AgentNotEncrypted'
            Message = "Only the addresses in Agent.Proxy.AllowFrom reach the agent of $direct, but the token NexusInfra sends it is not encrypted. " +
            'Fix: turn on Agent.Proxy.Tls (docs/security.md#tls-to-the-agent-proxy).'
        }
    }
    if (-not $Config.Broker.Tls) {
        [pscustomobject]@{
            Id      = 'BrokerNotEncrypted'
            Message = "The agent of $($HostInfo.Name -join ', ') connects to the broker without encryption, its password included. " +
            'Fix: run Start-NexusFleetSetup, which offers it, or turn on Broker.Tls (docs/security.md#tls-to-the-broker).'
        }
    }
    if ($outbound) {
        $linkUrl = Get-NexusAgentLinkUrl -Link $agent.Link -BaseUrl (Get-NexusPublicUrl -Session $Session)
        if ($linkUrl -notmatch '^wss://') {
            [pscustomobject]@{
                Id      = 'AgentLinkNotEncrypted'
                Message = "The agent of $outbound connects to $linkUrl, which is not encrypted. " +
                'Fix: put NexusInfra behind https and connect to that address, so the link becomes wss://.'
            }
        }
    }
}
