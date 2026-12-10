function Invoke-NexusPlatformOperation {
    <#
    .SYNOPSIS
    Runs one platform operation (GetNodes, RemoveNode, ...) of the connector the config chooses.

    .DESCRIPTION
    The engine never calls a platform's API itself: status, drift and removal ask the active connector (the config
    key Platform) through this function (K15, docs/connectors.md, "The platform operations").

    The operation's script block gets one hashtable: the values of -Context plus Config. What it returns is
    returned as it is; what it throws is passed on as it is, so an error id such as NexusFleet.NodeInUse stays.

    A platform without the operation stops with NexusFleet.OperationNotSupported, which names the platform and the
    operation. A platform no connector has stops with NexusFleet.UnknownPlatform (Get-NexusConnector).

    .PARAMETER Name
    The operation, e.g. GetNodes.

    .PARAMETER Config
    The NexusFleet config (Get-NexusConfig). Its key Platform chooses the connector; the operation gets it as Config.

    .PARAMETER Platform
    The platform whose connector to use, instead of the config's Platform. Only for Connect-NexusFleet, which checks
    that the two agree.

    .PARAMETER Context
    The operation's own values, e.g. @{ Session = $session; Id = 'node-web01' }. Not changed.

    .EXAMPLE
    Invoke-NexusPlatformOperation -Name GetNodes -Config (Get-NexusConfig) -Context @{ Session = (Get-NexusSession) }

    .EXAMPLE
    Invoke-NexusPlatformOperation -Name RemoveNode -Config $config -Context @{ Session = $session; Id = $node.Id }
    #>
    [CmdletBinding()]
    [OutputType([object])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Name,

        [Parameter(Mandatory)]
        [hashtable]$Config,

        [ValidateNotNullOrEmpty()]
        [string]$Platform,

        [hashtable]$Context = @{}
    )

    if (-not $Platform) {
        $Platform = $Config.Platform
    }
    $connector = Get-NexusConnector -Name $Platform
    $operation = $connector.Operation[$Name]
    if (-not $operation) {
        $exception = [System.NotSupportedException]::new(
            "The platform '$($connector.Name)' does not support the operation $Name, so this cannot be done for it.")
        $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                $exception, 'NexusFleet.OperationNotSupported', 'NotImplemented', $Name))
    }

    # A copy, so the caller's hashtable does not change.
    $arguments = $Context.Clone()
    $arguments.Config = $Config
    & $operation $arguments
}
