function Get-NexusBrokerPermission {
    <#
    .SYNOPSIS
    The RabbitMQ permissions one node's agent needs: its own queue and keys, as far as NexusInfra allows it.

    .DESCRIPTION
    RabbitMQ gives a user three regular expressions per virtual host: configure (declare and delete), write (publish,
    bind a queue) and read (consume, bind from an exchange). Topic permissions limit the routing keys on top of that:
    write for what it may publish, read for what it may listen for.

    With -NodeRouting (a NexusInfra that lists node-routing in GET /config, its #603 and #604; K51) every queue and key
    of an agent carries its node's name, so the rights can too:
    - configure only its own queue nexusinfra.node-commands.<node>: it cannot delete anything the fleet shares;
    - publish only heartbeats, statistics and reports that end in its own name;
    - listen only for commands that end in its own name.

    Without it (NexusInfra 0.4) the agent declares the shared exchanges itself and hears every node's commands, so it
    needs rights on them, and there are no topic permissions: TopicWrite and TopicRead are empty.

    The same rules are in NexusInfra's docs/security.md. Every name is anchored (^...$) and its dots escaped, so
    nexusinfra.node-commands.node1 does not also match node10.

    .PARAMETER NodeName
    The node's name (its NODE_ID): lower-case letters, digits and hyphens, so nothing in it has a meaning in a regex.

    .PARAMETER NodeRouting
    The control plane routes commands and reports per node.

    .EXAMPLE
    Get-NexusBrokerPermission -NodeName 'node-web01'

    Returns Configure, Write, Read, TopicWrite and TopicRead for the agent of node-web01.
    #>
    [CmdletBinding()]
    [OutputType([System.Collections.Specialized.OrderedDictionary])]
    param(
        [Parameter(Mandatory)]
        [ValidatePattern('^[a-z][a-z0-9-]{0,62}$')]
        [string]$NodeName,

        [switch]$NodeRouting
    )

    if ($NodeRouting) {
        $ownQueue = "nexusinfra\.node-commands\.$NodeName"
        $reports = 'started|stopped|crashed|health|image-updated|update-failed'
        return [ordered]@{
            Configure  = "^$ownQueue$"
            Write      = "^($ownQueue|finvault\.events|finvault\.events\.dlx)$"
            Read       = "^($ownQueue|finvault\.events)$"
            TopicWrite = "^(monitoring\.(heartbeat|stats)\.node\.$NodeName|infra\.server\.($reports)\.$NodeName|infra\.node\.inventory\.$NodeName)$"
            TopicRead  = "^infra\.server\.(start|stop|kill|restart|update)\.$NodeName$"
        }
    }

    $ownQueue = "nexusinfra\.node-agent\.$NodeName"
    $shared = 'finvault\.events|finvault\.events\.dlx|finvault\.events\.dlq'
    [ordered]@{
        Configure  = "^($ownQueue|$shared)$"
        Write      = "^($ownQueue|$shared)$"
        Read       = "^($ownQueue|finvault\.events|finvault\.events\.dlx)$"
        TopicWrite = ''
        TopicRead  = ''
    }
}
