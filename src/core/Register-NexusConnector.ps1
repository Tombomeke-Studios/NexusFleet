# The connector registry: every src/connectors/<Name>/Connector.ps1 calls Register-NexusConnector once when the module
# loads (K15, docs/connectors.md). The loader loads src/core before src/connectors, so this function exists by then.
$script:NexusConnectorRegistry = @{}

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

    .EXAMPLE
    Register-NexusConnector -Name 'NexusInfra' -Description 'Self-hosted server panel' -ConfigSection 'Api', 'Agent'
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidatePattern('^[A-Za-z][A-Za-z0-9]*$')]
        [string]$Name,

        [string]$Description = '',

        [string[]]$ConfigSection = @()
    )

    if ($script:NexusConnectorRegistry.ContainsKey($Name)) {
        throw "Connector '$Name' is already registered; connector names must be unique."
    }
    $script:NexusConnectorRegistry[$Name] = [pscustomobject]@{
        PSTypeName    = 'NexusFleet.Connector'
        Name          = $Name
        Description   = $Description
        ConfigSection = @($ConfigSection)
    }
}
