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

    .PARAMETER Config
    The config of the run: a step with a -Switch (Register-NexusStep) is left out unless that value is $true in it.
    Without -Config every step is returned, switched or not.

    .EXAMPLE
    Get-NexusStep -Connector (Get-NexusConfig).Platform | Select-Object Order, Name, Description

    .EXAMPLE
    Get-NexusStep | Select-Object Connector, Order, Name
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [ValidateNotNullOrEmpty()]
        [string]$Connector,

        [hashtable]$Config
    )

    $steps = $script:NexusStepRegistry.Values
    if ($Connector) {
        # Stops with NexusFleet.UnknownPlatform for a platform no connector has.
        $null = Get-NexusConnector -Name $Connector
        $steps = $steps | Where-Object { -not $_.Connector -or $_.Connector -eq $Connector }
    }
    if ($Config) {
        # Section.Key: e.g. Broker.PerNodeUser is $Config.Broker.PerNodeUser.
        $steps = $steps | Where-Object {
            if (-not $_.Switch) {
                return $true
            }
            $section, $key = $_.Switch -split '\.', 2
            $Config[$section] -and $Config[$section][$key] -eq $true
        }
    }
    $steps | Sort-Object -Property Order
}
