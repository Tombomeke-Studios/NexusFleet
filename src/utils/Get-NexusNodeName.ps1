function Get-NexusNodeName {
    <#
    .SYNOPSIS
    The default node name for an address: node-<address>, in the form a node name must have.

    .DESCRIPTION
    20.31.4.5 becomes node-20-31-4-5 and vm1.example.com becomes node-vm1-example-com: lowercase, every other character
    a dash, at most 63 characters. Add-NexusNode and Start-NexusFleetSetup use it when no name is given, so a host gets
    the same name both ways.

    .PARAMETER Address
    The host's address (name, IPv4 or IPv6).

    .EXAMPLE
    Get-NexusNodeName -Address '20.31.4.5'
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Address
    )

    $nodeName = 'node-' + ($Address.ToLowerInvariant() -replace '[^a-z0-9]+', '-').Trim('-')
    $nodeName.Substring(0, [Math]::Min(63, $nodeName.Length)).TrimEnd('-')
}
