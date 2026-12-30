function Import-NexusInventory {
    <#
    .SYNOPSIS
    Reads a JSON inventory of target hosts, checks every field and returns one NexusFleet.Host object per host.

    .DESCRIPTION
    The inventory is the list of machines NexusFleet works on. It is a JSON file with an optional "defaults" object
    and a "hosts" list; a field a host does not set is taken from "defaults". The fields of a host:

      name      the node id in NexusInfra (required): lowercase letters, digits and dashes, starting with a letter,
                at most 63 characters, so it is safe as NODE_ID, as a file name and as a DNS name
      address   host name, IPv4 or IPv6 address to reach the host over SSH (required)
      port      SSH port (default 22)
      user      SSH user that may use sudo without a password (required)
      location  where the node is, shown in NexusInfra (required)
      role      a free label, e.g. "worker" (optional)
      keyFile   SSH private key for this host (optional; otherwise ssh's default keys and agent)
      reach     how the control plane reaches this host's agent: "direct" (default) calls the agent on its
                agentUrl; "outbound" means the agent connects to the control plane itself, for a host behind NAT
                (needs a NexusInfra with the agent link, see docs/agent-link.md)
      agentUrl  the address the orchestrator uses to reach this host's agent, only for reach "direct"
                (default http://<address>:<Agent.Port from the config>)

    Every problem in the file is reported in one error, each with the host it belongs to ("host 3 (node-vps01):
    port must be 1-65535"), so a broken inventory is fixed in one go. Duplicate names and duplicate address:port
    pairs are refused. An unknown field, probably a typo, gives a warning. Nothing is contacted: this only reads and
    checks the file. The objects go straight into Test-NexusHost, Install-NexusNode and Get-NexusFleetStatus.

    .PARAMETER Path
    The inventory file (JSON). Several files can come in through the pipeline; each is read and checked on its own.
    Default: inventory.json in your NexusFleet user folder, where Add-NexusNode records the hosts it added (K21).

    .EXAMPLE
    Import-NexusInventory -Path ./config/inventory.json

    Reads and checks the inventory and shows the hosts.

    .EXAMPLE
    Import-NexusInventory -Path ./config/inventory.json | Format-Table Name, Address, Port, User, Location

    Shows the hosts as a table, to check what NexusFleet will work on.

    .EXAMPLE
    Import-NexusInventory -Path ./config/inventory.json | Test-NexusHost

    Reads the inventory and checks every host (the usual first step).

    .EXAMPLE
    Import-NexusInventory | Get-NexusFleetStatus

    Reads the hosts Add-NexusNode recorded in your user folder, and shows their status.

    .INPUTS
    System.String
    The path of an inventory file.

    .OUTPUTS
    NexusFleet.Host
    Name, Address, Port, User, Location, Role, KeyFile, Reach, AgentUrl (empty for an outbound host): one object per host, in the order of the file.

    .NOTES
    Error ids: NexusFleet.InventoryNotFound (no such file; without -Path: no host added yet) and NexusFleet.InventoryInvalid (broken JSON, or every
    problem found, in one message). The format is described in docs/inventory.md; config/inventory.example.json is
    an example. Without -Path the inventory in your NexusFleet user folder is read (inventory.json, where
    Add-NexusNode records the machines it added).
    Logs: logs/<RunId>/run.log in your NexusFleet user folder, one line with the file and the number of hosts.

    .LINK
    https://github.com/Tombomeke-Studios/NexusFleet/blob/dev/docs/inventory.md

    .LINK
    about_NexusFleet

    .LINK
    Test-NexusHost

    .LINK
    Install-NexusNode
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(ValueFromPipeline)]
        [ValidateNotNullOrEmpty()]
        [string]$Path
    )

    process {
        $message = "Inventory file not found: '$Path'."
        if (-not $Path) {
            # Without -Path: the hosts Add-NexusNode recorded in the user folder (K21).
            $Path = Join-Path -Path (Get-NexusUserFolder) -ChildPath 'inventory.json'
            $message = "No inventory in your NexusFleet folder yet ('$Path'). Add a host with Add-NexusNode, or pass -Path."
        }
        if (-not (Test-Path -Path $Path -PathType Leaf)) {
            $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                    [System.IO.FileNotFoundException]::new($message), 'NexusFleet.InventoryNotFound', 'ObjectNotFound', $Path))
        }
        $config = Get-NexusConfig
        $run = Initialize-NexusRunContext -LogRoot $config.Log.Directory -KeepRuns $config.Log.KeepRuns

        try {
            $inventory = Copy-NexusHashtable -Table (Get-Content -Path $Path -Raw | ConvertFrom-Json -AsHashtable -ErrorAction Stop)
        }
        catch {
            $message = "Inventory '$Path' is not valid JSON: $($_.Exception.Message)"
            Write-NexusLog -Context $run -Level Error -Message $message
            $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                    [System.InvalidOperationException]::new($message), 'NexusFleet.InventoryInvalid', 'InvalidData', $Path))
        }

        $defaults = if ($inventory.defaults -is [hashtable]) { $inventory.defaults } else { @{} }
        $entries = @($inventory.hosts)
        $problems = [System.Collections.Generic.List[string]]::new()
        $hosts = @()

        # Every host must be a JSON object. A plain address ("hosts": ["10.0.0.5"]) would otherwise stop with
        # PowerShell's own "Cannot convert ... to type Hashtable", which names no host.
        for ($i = 0; $i -lt $entries.Count; $i++) {
            if ($null -ne $entries[$i] -and $entries[$i] -isnot [hashtable]) {
                $problems.Add("host $($i + 1): '$($entries[$i])' is not an object; write each host as { `"address`": `"$($entries[$i])`" }, with `"user`" there or in `"defaults`"")
            }
        }

        if ($entries.Count -eq 0 -or $null -eq $entries[0]) {
            $problems.Add('the inventory has no hosts (expected a "hosts" list)')
        }
        elseif ($problems.Count -eq 0) {
            # The checks and the objects are shared with Add-NexusNode (ConvertTo-NexusHostList).
            $list = ConvertTo-NexusHostList -Entry $entries -Defaults $defaults -AgentPort (Get-NexusAgentPort -Config $config) -AgentScheme (Get-NexusAgentScheme -Config $config)
            $hosts = $list.Hosts
            foreach ($problem in $list.Problems) {
                $problems.Add($problem)
            }
        }

        if ($problems.Count -gt 0) {
            $message = "Inventory '$Path' is not valid:`n- " + ($problems -join "`n- ")
            Write-NexusLog -Context $run -Level Error -Message $message
            $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                    [System.InvalidOperationException]::new($message), 'NexusFleet.InventoryInvalid', 'InvalidData', $Path))
        }

        Write-NexusLog -Context $run -Message "Imported $($hosts.Count) host(s) from $Path"
        # One object at a time into the pipeline, so Test-NexusHost can start on the first host right away.
        foreach ($nexusHost in $hosts) {
            $nexusHost
        }
    }
}
