function Get-NexusAgentConfig {
    <#
    .SYNOPSIS
    Gives the config section that describes the agent container of the platform the config chooses.

    .DESCRIPTION
    Every platform NexusFleet knows runs an agent container on each host. Its name and env file are in a config section
    of the platform's own: Agent for NexusInfra, PortainerAgent for Portainer (K27). The connector names that section
    (Register-NexusConnector -AgentSection). The engine uses this function where it looks at the agent without the
    platform's steps: the status of a host and the removal of a host.

    .PARAMETER Config
    The NexusFleet config (Get-NexusConfig). Its key Platform chooses the connector.

    .EXAMPLE
    (Get-NexusAgentConfig -Config (Get-NexusConfig)).ContainerName

    The name of the agent container of the configured platform, e.g. nexusinfra-node-agent.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [hashtable]$Config
    )

    # Stops with NexusFleet.UnknownPlatform for a platform no connector has.
    $connector = Get-NexusConnector -Name $Config.Platform
    $Config[$connector.AgentSection]
}
