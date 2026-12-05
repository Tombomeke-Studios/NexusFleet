function Get-NexusConnector {
    <#
    .SYNOPSIS
    Returns the registered connectors, or the one with the given name.

    .DESCRIPTION
    The connectors registered by src/connectors/<Name>/Connector.ps1 (see Register-NexusConnector), sorted by name.
    With -Name, only that one; a name that no connector has stops with NexusFleet.UnknownPlatform, which lists the
    platforms there are (usually a typo in the config key Platform).

    .PARAMETER Name
    The connector to return.

    .EXAMPLE
    Get-NexusConnector | Select-Object Name, Description

    .EXAMPLE
    Get-NexusConnector -Name (Get-NexusConfig).Platform
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [ValidateNotNullOrEmpty()]
        [string]$Name
    )

    if (-not $Name) {
        return $script:NexusConnectorRegistry.Values | Sort-Object -Property Name
    }
    if (-not $script:NexusConnectorRegistry.ContainsKey($Name)) {
        $known = @($script:NexusConnectorRegistry.Keys | Sort-Object) -join ', '
        $exception = [System.InvalidOperationException]::new(
            "NexusFleet has no connector for the platform '$Name' (config key Platform). Known platforms: $known.")
        $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                $exception, 'NexusFleet.UnknownPlatform', 'InvalidArgument', $Name))
    }
    $script:NexusConnectorRegistry[$Name]
}
