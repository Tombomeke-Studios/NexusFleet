function Get-NexusDefaultAgentUrl {
    <#
    .SYNOPSIS
    The agentUrl of a host that has none of its own: <scheme>://<address>:<port>.

    .DESCRIPTION
    In one place, because two functions need the same answer: ConvertTo-NexusHostList fills it in, and
    Save-NexusUserInventory leaves it out of the file. An IPv6 address gets brackets, as in every URL.

    .PARAMETER Address
    The host's address.

    .PARAMETER Scheme
    http, or https when the agent proxy does TLS (Get-NexusAgentScheme).

    .PARAMETER Port
    The agent's port (Get-NexusAgentPort).

    .EXAMPLE
    Get-NexusDefaultAgentUrl -Address '10.0.0.5' -Scheme http -Port 9100
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [AllowNull()]
        [AllowEmptyString()]
        [string]$Address,

        [Parameter(Mandatory)]
        [string]$Scheme,

        [Parameter(Mandatory)]
        [int]$Port
    )

    if ($Address -match ':') {
        $Address = "[$Address]"
    }
    "${Scheme}://${Address}:$Port"
}
