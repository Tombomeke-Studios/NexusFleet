function Get-NexusBrokerPermission {
    <#
    .SYNOPSIS
    The RabbitMQ permissions one node's agent needs: its own queue and the shared exchanges, nothing else.

    .DESCRIPTION
    RabbitMQ gives a user three regular expressions per virtual host: configure (declare and delete), write (publish,
    bind a queue) and read (consume, bind from an exchange). What the NexusInfra node agent does with the broker
    (shared/src/rabbitmq.ts and services/node-agent/src/index.ts in NexusInfra, K45):
    - declares the exchanges finvault.events (topic) and finvault.events.dlx (fanout) and the queue finvault.events.dlq,
      and binds that queue to finvault.events.dlx;
    - declares its own queue nexusinfra.node-agent.<node>, with finvault.events.dlx as dead-letter exchange, binds it
      to finvault.events and consumes from it;
    - publishes its heartbeats and reports to finvault.events.
    So configure covers those four names, write the same four, and read only its own queue and the two exchanges it
    binds from. Another node's queue matches none of them: this node cannot read or delete it. (Commands are still
    broadcast to every node's queue, NexusInfra #604.) The same rules are in NexusInfra's docs/security.md (#605).
    Every name is anchored
    (^...$) and its dots escaped, so nexusinfra.node-agent.node1 does not also match node10.

    .PARAMETER NodeName
    The node's name (its NODE_ID): lower-case letters, digits and hyphens, so nothing in it has a meaning in a regex.

    .EXAMPLE
    Get-NexusBrokerPermission -NodeName 'node-web01'

    Returns Configure, Write and Read for the agent of node-web01.
    #>
    [CmdletBinding()]
    [OutputType([System.Collections.Specialized.OrderedDictionary])]
    param(
        [Parameter(Mandatory)]
        [ValidatePattern('^[a-z][a-z0-9-]{0,62}$')]
        [string]$NodeName
    )

    $ownQueue = "nexusinfra\.node-agent\.$NodeName"
    $shared = 'finvault\.events|finvault\.events\.dlx|finvault\.events\.dlq'
    [ordered]@{
        Configure = "^($ownQueue|$shared)$"
        Write     = "^($ownQueue|$shared)$"
        Read      = "^($ownQueue|finvault\.events|finvault\.events\.dlx)$"
    }
}
