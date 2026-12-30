function Resolve-NexusAgentRoute {
    <#
    .SYNOPSIS
    Works out how NexusInfra reaches the agents of these hosts: which address may pass the proxy, and the agentUrl.

    .DESCRIPTION
    NexusInfra's operation ResolveHosts, called by Install-NexusNode and Sync-NexusFleet before the hosts are handled (K54).
    With the agent proxy on (Agent.Proxy, the default):

    - An empty Agent.Proxy.AllowFrom is filled with every IP address of the NexusInfra server: of ControlPlane.Host and of
      Broker.Host, which are the same machine seen from two sides. Only that server then reaches the agents. Sorted, so
      the same addresses always give the same Caddyfile.
    - An agentUrl on the agent's own port (9100) becomes one on the proxy's port, with https when TLS is on: the agent
      itself only listens on 127.0.0.1 then. With the proxy off it goes the other way. An agentUrl on any other port is
      your own (port forwarding) and stays.

    Returns the hosts (copies where something changed); AllowFrom is filled in in the given config.

    .PARAMETER HostInfo
    The hosts (NexusFleet.Host).

    .PARAMETER Config
    The config (Get-NexusConfig).

    .EXAMPLE
    $hosts = Resolve-NexusAgentRoute -HostInfo $hosts -Config $config
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [pscustomobject[]]$HostInfo,

        [Parameter(Mandatory)]
        [hashtable]$Config
    )

    $agent = $Config.Agent
    $direct = @($HostInfo | Where-Object { $_.Reach -ne 'outbound' })
    if ($direct.Count -gt 0 -and $agent.Proxy.Enabled -and @($agent.Proxy.AllowFrom).Count -eq 0) {
        $names = @($Config.ControlPlane.Host, $Config.Broker.Host) | Where-Object { $_ -and -not (Test-NexusLoopbackHost -Name $_) }
        $addresses = @(foreach ($name in $names) { Resolve-NexusAddress -Name $name -All }) | Sort-Object -Unique
        if (-not $addresses) {
            $message = "NexusFleet cannot work out the IP address of the NexusInfra server ($(if ($names) { $names -join ', ' } else { 'only this computer itself is known' })), " +
            "so it does not know who may reach the agents. Fix: set it, as the nodes see it, in $(Join-Path -Path (Get-NexusUserFolder) -ChildPath 'config.psd1'): " +
            "Agent = @{ Proxy = @{ AllowFrom = @('192.168.1.10') } }"
            $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                    [System.InvalidOperationException]::new($message), 'NexusFleet.AllowFromUnknown', 'ObjectNotFound', "$names"))
        }
        $agent.Proxy.AllowFrom = @($addresses)
    }

    $port = Get-NexusAgentPort -Config $Config
    $scheme = Get-NexusAgentScheme -Config $Config
    foreach ($item in $HostInfo) {
        $url = $item.AgentUrl -as [uri]
        $ours = $url -and $url.Port -in $agent.Port, $agent.Proxy.Port
        if ($item.Reach -eq 'outbound' -or -not $ours -or ($url.Port -eq $port -and $url.Scheme -eq $scheme)) {
            $item
            continue
        }
        $changed = $item.PSObject.Copy()
        $changed.AgentUrl = Get-NexusDefaultAgentUrl -Address $url.DnsSafeHost -Scheme $scheme -Port $port
        $changed
    }
}
