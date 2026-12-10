function Get-NexusStep {
    <#
    .SYNOPSIS
    Returns the registered installation steps, sorted by Order.

    .DESCRIPTION
    The steps registered with Register-NexusStep, in the order they run: the shared ones from src/steps/ and those
    of the connectors in src/connectors/<Name>/.

    With -Connector: the steps one run uses, the shared ones plus those of that platform (the config key Platform).
    A platform that no connector has stops with NexusFleet.UnknownPlatform (Get-NexusConnector). Without it: every
    registered step, of every platform.

    .PARAMETER Connector
    The platform whose steps to return, together with the shared steps.

    .EXAMPLE
    Get-NexusStep -Connector (Get-NexusConfig).Platform | Select-Object Order, Name, Description

    .EXAMPLE
    Get-NexusStep | Select-Object Connector, Order, Name
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [ValidateNotNullOrEmpty()]
        [string]$Connector
    )

    $steps = $script:NexusStepRegistry.Values
    if ($Connector) {
        # Stops with NexusFleet.UnknownPlatform for a platform no connector has.
        $null = Get-NexusConnector -Name $Connector
        $steps = $steps | Where-Object { -not $_.Connector -or $_.Connector -eq $Connector }
    }
    $steps | Sort-Object -Property Order
}
