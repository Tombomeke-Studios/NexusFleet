# The connector registry: every src/connectors/<Name>/Connector.ps1 calls Register-NexusConnector once when the module
# loads (K15, docs/connectors.md). The loader loads src/core before src/connectors, so this function exists by then.
$script:NexusConnectorRegistry = @{}

# The operations a connector can have (docs/connectors.md, "The platform operations").
$script:NexusPlatformOperationNames = @('Connect', 'GetNodes', 'RemoveNode', 'RemoveNodeAccess', 'GetServers', 'InvokeServerAction', 'GetHostChecks', 'GetSecrets',
    'GetBackups', 'InvokeBackup', 'GetBackupRetention', 'SetBackupRetention', 'SetMaintenance', 'MoveServer', 'GetWarnings', 'ResolveHosts')

function Register-NexusConnector {
    <#
    .SYNOPSIS
    Registers one connector: a platform NexusFleet can turn hosts into nodes of.

    .DESCRIPTION
    The engine of NexusFleet (inventory, ssh, preflight, steps, the parallel loop, logs) does not depend on the
    platform. A connector holds what does: the platform's own installation steps (Register-NexusStep -Connector)
    and the config sections with its values. The config key Platform chooses which connector a run uses.

    Adding a platform is adding a folder src/connectors/<Name>/ whose Connector.ps1 calls this function.

    .PARAMETER Name
    The platform's name, as the config key Platform names it (letters and digits), e.g. NexusInfra.

    .PARAMETER Description
    One line: what the platform is.

    .PARAMETER ConfigSection
    The top-level config sections that hold this platform's values (e.g. Api, Agent), so it is clear which values
    belong to which platform.

    .PARAMETER AgentSection
    The config section that describes the platform's agent container, with at least ContainerName and EnvFile. The
    engine reads it where it looks at the agent without the platform's steps: the status and the removal of a host.
    Default: Agent (NexusInfra's).

    .PARAMETER Operation
    The platform operations (docs/connectors.md): a hashtable of script blocks, keyed by the operation's name
    (GetNodes, RemoveNode, ...). Each script block gets one hashtable with the session, the config and the
    operation's own values. An operation the platform does not have is left out; Invoke-NexusPlatformOperation then
    says so. A name that is not an operation is refused, so a typo cannot hide an operation.

    .EXAMPLE
    Register-NexusConnector -Name 'NexusInfra' -Description 'Self-hosted server panel' -ConfigSection 'Api', 'Agent'

    .EXAMPLE
    Register-NexusConnector -Name 'Demo' -Operation @{ GetNodes = { param([hashtable]$Context) @() } }
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidatePattern('^[A-Za-z][A-Za-z0-9]*$')]
        [string]$Name,

        [string]$Description = '',

        [string[]]$ConfigSection = @(),

        [ValidatePattern('^[A-Za-z][A-Za-z0-9]*$')]
        [string]$AgentSection = 'Agent',

        [hashtable]$Operation = @{}
    )

    if ($script:NexusConnectorRegistry.ContainsKey($Name)) {
        throw "Connector '$Name' is already registered; connector names must be unique."
    }
    foreach ($key in $Operation.Keys) {
        if ($key -notin $script:NexusPlatformOperationNames) {
            throw "Connector '$Name' has an unknown operation '$key'. Operations: $($script:NexusPlatformOperationNames -join ', ')."
        }
        if ($Operation[$key] -isnot [scriptblock]) {
            throw "Connector '$Name': operation '$key' must be a script block."
        }
    }
    $script:NexusConnectorRegistry[$Name] = [pscustomobject]@{
        PSTypeName    = 'NexusFleet.Connector'
        Name          = $Name
        Description   = $Description
        ConfigSection = @($ConfigSection)
        AgentSection  = $AgentSection
        Operation     = $Operation
    }
}
