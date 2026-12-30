# Step 20: the node record in NexusInfra (POST /nodes). Before the agent, so the first heartbeat already finds the
# node with its name and location. The record alone is not a node: it stays offline until the agent sends heartbeats.
# A host with reach "outbound" is registered with connection "outbound" and no agentUrl: its agent connects to the
# control plane itself (docs/agent-link.md). A direct host is registered with connection "direct", so a host that was outbound is switched back (#113).
Register-NexusStep -Connector 'NexusInfra' -Name 'RegisterNode' -Order 20 -Description 'Node registered in NexusInfra (POST /nodes)' -Test {
    param($Context)
    $hostInfo = $Context.HostInfo
    $node = @(Invoke-NexusStepApi -Context $Context -Method GET -Path '/nodes') | Where-Object id -EQ $hostInfo.Name
    # Remembered for Rollback: only a record this run created may be deleted, and one it changed gets its old
    # labels back (#244).
    $Context.State.NodeExisted = [bool]$node
    $Context.State.PreviousRecord = $node
    # What differs between the inventory and the record in NexusInfra, in words (also the plan's Detail).
    $differs = @(
        if (-not $node) { 'the node is not registered' }
        else {
            if ($node.name -ne $hostInfo.Name) { "name is '$($node.name)'" }
            if ($node.location -cne $hostInfo.Location) { "location is '$($node.location)', not '$($hostInfo.Location)'" }
            if ($hostInfo.Reach -eq 'outbound') {
                if ($node.connection -ne 'outbound') { 'connection is direct, not outbound' }
            }
            else {
                # NexusInfra 0.4.0 reports no connection at all: that is direct.
                if ($node.connection -eq 'outbound') { 'connection is outbound, not direct' }
                if ($node.agentUrl -ne $hostInfo.AgentUrl) { "agentUrl is '$($node.agentUrl)', not '$($hostInfo.AgentUrl)'" }
            }
        }
    )
    if ($differs.Count -gt 0) {
        $Context.State.Detail = $differs -join '; '
    }
    $differs.Count -eq 0
} -Apply {
    param($Context)
    $hostInfo = $Context.HostInfo
    # POST /nodes creates the record, or updates the labels of an existing one.
    $body = @{ id = $hostInfo.Name; name = $hostInfo.Name; location = $hostInfo.Location }
    if ($hostInfo.Reach -eq 'outbound') {
        $body.connection = 'outbound'
    }
    else {
        # Said out loud: NexusInfra keeps an existing node outbound when the body names no connection (and then
        # ignores the agentUrl). NexusInfra 0.4.0 does not know the field and ignores it.
        $body.connection = 'direct'
        $body.agentUrl = $hostInfo.AgentUrl
    }
    $null = Invoke-NexusStepApi -Context $Context -Method POST -Path '/nodes' -Body $body
} -Rollback {
    param($Context)
    if (-not $Context.State.NodeExisted) {
        $null = Invoke-NexusStepApi -Context $Context -Method DELETE -Path "/nodes/$($Context.HostInfo.Name)"
        return
    }
    # The record was there before: POST /nodes again with what it said then. NexusInfra 0.4.0 reports no connection,
    # which is direct.
    $old = $Context.State.PreviousRecord
    if ($old) {
        $connection = if ($old.connection) { $old.connection } else { 'direct' }
        $body = @{ id = $old.id; name = $old.name; location = $old.location; connection = $connection }
        if ($connection -ne 'outbound') {
            $body.agentUrl = $old.agentUrl
        }
        $null = Invoke-NexusStepApi -Context $Context -Method POST -Path '/nodes' -Body $body
    }
}
