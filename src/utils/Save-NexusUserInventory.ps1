function Save-NexusUserInventory {
    <#
    .SYNOPSIS
    Records hosts in inventory.json of the user folder, so later runs (status, drift, removal) know them (K21).

    .DESCRIPTION
    Add-NexusNode installs hosts that are in no inventory file. To let Get-NexusFleetStatus, Sync-NexusFleet and
    Remove-NexusNode find them later, it records them here, in the same JSON format as any inventory (docs/inventory.md);
    Import-NexusInventory without -Path reads this file.

    The existing file is read and kept (its defaults and other hosts). An entry with the same name, or the same
    address and port, as a host given here is replaced, so adding a host again updates it instead of making a duplicate.
    The caller decides whether to write (ShouldProcess); this function just does it. Returns the path of the file.

    .PARAMETER HostInfo
    The hosts to record: NexusFleet.Host objects.

    .EXAMPLE
    Save-NexusUserInventory -HostInfo $installedHosts
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [PSTypeName('NexusFleet.Host')]
        [pscustomobject[]]$HostInfo
    )

    $path = Join-Path -Path (Get-NexusUserFolder) -ChildPath 'inventory.json'
    $inventory = @{}
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        $inventory = Copy-NexusHashtable -Table (Get-Content -LiteralPath $path -Raw | ConvertFrom-Json -AsHashtable)
    }

    # The entries already there, without the ones these hosts replace (same name, or same address and port behind the
    # same jump host: 10.0.0.4 in two private networks is two machines).
    $entries = [System.Collections.Generic.List[object]]::new()
    foreach ($old in @($inventory.hosts | Where-Object { $_ } | ForEach-Object { Copy-NexusHashtable -Table $_ })) {
        $oldPort = if ($old.port) { $old.port } else { 22 }
        $replaced = $HostInfo | Where-Object { $_.Name -eq $old.name -or ($_.Address -eq $old.address -and $_.Port -eq $oldPort -and "$($_.JumpHost)" -eq "$($old.jumpHost)") }
        if (-not $replaced) {
            $entries.Add($old)
        }
    }

    $config = Get-NexusConfig
    $scheme = Get-NexusAgentScheme -Config $config
    $agentPort = Get-NexusAgentPort -Config $config

    # Only the fields that say something: an empty keyFile or role, or the default reach, is left out. Unless the file has
    # a default of its own for it (you may write one by hand): leaving it out would then give the host that value.
    $defaults = Copy-NexusHashtable -Table $inventory.defaults
    foreach ($nexusHost in $HostInfo) {
        $entry = [ordered]@{
            name     = $nexusHost.Name
            address  = $nexusHost.Address
            port     = $nexusHost.Port
            user     = $nexusHost.User
            location = $nexusHost.Location
        }
        # Its own agentUrl (a port forward, a private network). Not the default one: that follows from the config, so it
        # must not be frozen here (#320). The hosts may have been read before the config changed (the proxy, TLS), so the
        # default of then counts as well (K54).
        $defaultUrls = @(
            Get-NexusDefaultAgentUrl -Address $nexusHost.Address -Scheme $scheme -Port $agentPort
            Get-NexusDefaultAgentUrl -Address $nexusHost.Address -Scheme 'http' -Port $config.Agent.Port
            Get-NexusDefaultAgentUrl -Address $nexusHost.Address -Scheme 'http' -Port $config.Agent.Proxy.Port
        )
        if ($nexusHost.AgentUrl -and $nexusHost.AgentUrl -notin $defaultUrls) { $entry.agentUrl = $nexusHost.AgentUrl }
        if ($nexusHost.KeyFile -or $defaults.keyFile) { $entry.keyFile = $nexusHost.KeyFile }
        if ($nexusHost.Role) { $entry.role = $nexusHost.Role }
        if ($nexusHost.Reach -and ($nexusHost.Reach -ne 'direct' -or $defaults.reach)) { $entry.reach = $nexusHost.Reach }
        if ($nexusHost.JumpHost -or $defaults.jumpHost) { $entry.jumpHost = "$($nexusHost.JumpHost)" }
        if ($nexusHost.JumpKeyFile) { $entry.jumpKeyFile = $nexusHost.JumpKeyFile }
        $entries.Add($entry)
    }

    $inventory.hosts = $entries.ToArray()
    $null = New-Item -Path (Split-Path -Path $path -Parent) -ItemType Directory -Force
    Set-Content -LiteralPath $path -Value ($inventory | ConvertTo-Json -Depth 5) -Encoding utf8
    $path
}
