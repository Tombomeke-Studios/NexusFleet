function ConvertTo-NexusHostList {
    <#
    .SYNOPSIS
    Checks host entries (name, address, port, user, ...) and turns them into NexusFleet.Host objects.

    .DESCRIPTION
    The one place where a host description becomes a NexusFleet.Host. Import-NexusInventory uses it for the hosts of
    a JSON file, Add-NexusNode for the hosts given as parameters, so both get exactly the same checks and objects.

    Every entry is a hashtable with the inventory's fields (name, address, port, user, location, role, keyFile, reach,
    agentUrl, jumpHost, jumpKeyFile). jumpHost ([user@]host[:port]) becomes JumpHost as user@host:port, the user
    defaulting to the host's own. A field an entry does not set is taken from -Defaults; port defaults to 22 and reach to direct. Every
    problem is collected with the host it belongs to ("host 3 (node-vps01): port must be 1-65535"), duplicate names
    and duplicate address:port pairs (behind the same jump host) included. An unknown field gives a warning.

    Returns one object with Hosts (the NexusFleet.Host objects, in order) and Problems (the messages; empty when all
    is well). The caller decides what to do with problems, so it can name its own source in the error.

    .PARAMETER Entry
    The host entries, as hashtables.

    .PARAMETER Defaults
    Values for the fields an entry does not set.

    .PARAMETER AgentPort
    The agent's port (config Agent.Port, Get-NexusAgentPort), for the default agentUrl <scheme>://<address>:<port>.

    .PARAMETER AgentScheme
    The scheme of the default agentUrl: http, or https when the agent proxy does TLS (Get-NexusAgentScheme, K34).

    .EXAMPLE
    $list = ConvertTo-NexusHostList -Entry @(@{ name = 'node-a'; address = '10.0.0.5'; user = 'fleet'; location = 'home' }) -AgentPort 9100
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [hashtable[]]$Entry,

        [hashtable]$Defaults = @{},

        [Parameter(Mandatory)]
        [int]$AgentPort,

        [ValidateSet('http', 'https')]
        [string]$AgentScheme = 'http'
    )

    $knownFields = 'name', 'address', 'port', 'user', 'location', 'role', 'keyFile', 'reach', 'agentUrl', 'jumpHost', 'jumpKeyFile'
    $Defaults = Copy-NexusHashtable -Table $Defaults
    $problems = [System.Collections.Generic.List[string]]::new()
    $hosts = [System.Collections.Generic.List[object]]::new()

    for ($i = 0; $i -lt $Entry.Count; $i++) {
        $item = Copy-NexusHashtable -Table $Entry[$i]
        # The host's name if it has a usable one, else its position (1-based).
        $label = if ($item.name -is [string] -and $item.name) { "host $($i + 1) ($($item.name))" } else { "host $($i + 1)" }

        foreach ($field in $item.Keys | Where-Object { $_ -notin $knownFields }) {
            Write-Warning "Inventory ${label}: unknown field '$field' (check the spelling); it is ignored."
        }

        # A value on the host wins; otherwise the default.
        $value = @{}
        foreach ($field in $knownFields) {
            $value[$field] = if ($item.ContainsKey($field)) { $item[$field] } else { $Defaults[$field] }
        }
        if ($null -eq $value.port) { $value.port = 22 }
        if ($null -eq $value.reach) { $value.reach = 'direct' }
        # Like Add-NexusNode (#231): no name is node-<address>, no location is 'default', so a big inventory can be
        # little more than a list of addresses.
        if ([string]::IsNullOrWhiteSpace([string]$value.name) -and $value.address -is [string] -and $value.address.Trim()) {
            $value.name = Get-NexusNodeName -Address $value.address
        }
        if ([string]::IsNullOrWhiteSpace([string]$value.location)) { $value.location = 'default' }

        foreach ($required in 'address', 'user') {
            if ([string]::IsNullOrWhiteSpace([string]$value[$required])) {
                $problems.Add("${label}: $required is missing")
            }
        }
        # -cnotmatch: -notmatch would let upper case through. Node ids are case-sensitive in NexusInfra (#326).
        if ($value.name -and $value.name -cnotmatch '^[a-z][a-z0-9-]{0,62}$') {
            $problems.Add("${label}: name '$($value.name)' must be lowercase letters, digits and dashes, starting with a letter (max 63)")
        }
        # Same rule as Invoke-NexusHostCommand: not starting with a dash, so it can never become an ssh option.
        if ($value.address -and $value.address -notmatch '^([A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?|[0-9A-Fa-f]*:[0-9A-Fa-f:]*)$') {
            $problems.Add("${label}: address '$($value.address)' is not a host name, IPv4 or IPv6 address")
        }
        $portIsValid = ($value.port -is [long] -or $value.port -is [int]) -and $value.port -ge 1 -and $value.port -le 65535
        if (-not $portIsValid) {
            $problems.Add("${label}: port '$($value.port)' must be a whole number 1-65535")
        }
        if ($value.user -and $value.user -notmatch '^[a-z_][a-z0-9_-]{0,31}$') {
            $problems.Add("${label}: user '$($value.user)' is not a Linux user name")
        }
        if ($value.agentUrl -and $value.agentUrl -notmatch '^https?://\S+$') {
            $problems.Add("${label}: agentUrl '$($value.agentUrl)' must be an http(s) URL")
        }
        if ($value.reach -notin 'direct', 'outbound') {
            $problems.Add("${label}: reach '$($value.reach)' must be direct or outbound")
        }
        if ($value.reach -eq 'outbound' -and $item.ContainsKey('agentUrl')) {
            $problems.Add("${label}: agentUrl is never used for a host with reach outbound (its agent connects to the control plane); remove it")
        }

        # A jump host (bastion) for a host on a private network: [user@]host[:port]. An empty jumpHost on a host turns a
        # default jump host off for that host.
        $jump = $null
        if (-not [string]::IsNullOrWhiteSpace([string]$value.jumpHost)) {
            $jump = ConvertFrom-NexusJumpHost -Text ([string]$value.jumpHost) -DefaultUser ([string]$value.user)
            if (-not $jump -or -not $jump.User) {
                $problems.Add("${label}: jumpHost '$($value.jumpHost)' must be [user@]host[:port], e.g. azureuser@bastion.example.com (an IPv6 address in brackets)")
                $jump = $null
            }
        }
        elseif ($item.ContainsKey('jumpKeyFile') -and $item.jumpKeyFile) {
            $problems.Add("${label}: jumpKeyFile is only used with a jumpHost; add the jumpHost or remove it")
        }
        $jumpHost = $null
        if ($jump) {
            $jumpAddress = if ($jump.Address -match ':') { "[$($jump.Address)]" } else { $jump.Address }
            $jumpHost = "$($jump.User)@${jumpAddress}:$($jump.Port)"
        }

        # An outbound agent is never called on an address of its own, so it has no agent URL.
        $agentUrl = if ($value.reach -eq 'outbound') { $null }
        elseif ($value.agentUrl) { $value.agentUrl }
        else { Get-NexusDefaultAgentUrl -Address $value.address -Scheme $AgentScheme -Port $AgentPort }
        $hosts.Add([pscustomobject]@{
                PSTypeName  = 'NexusFleet.Host'
                Name        = $value.name
                Address     = $value.address
                # 0 for a port with a problem: [int] of text such as 'ssh' would throw instead of reporting it.
                Port        = if ($portIsValid) { [int]$value.port } else { 0 }
                User        = $value.user
                Location    = $value.location
                Role        = $value.role
                KeyFile     = $value.keyFile
                Reach       = $value.reach
                AgentUrl    = $agentUrl
                # user@host:port, or $null: the host is reached directly.
                JumpHost    = $jumpHost
                JumpKeyFile = if ($jumpHost -and $value.jumpKeyFile) { [string]$value.jumpKeyFile } else { $null }
            })
    }

    # Duplicates: two hosts with the same node name, or the same machine twice.
    foreach ($group in $hosts | Where-Object Name | Group-Object -Property Name | Where-Object Count -GT 1) {
        $problems.Add("name '$($group.Name)' is used more than once")
    }
    # Behind different jump hosts the same private address is a different machine (10.0.0.4 in two networks).
    foreach ($group in $hosts | Where-Object Address | Group-Object -Property { "$($_.Address):$($_.Port)$(if ($_.JumpHost) { " via $($_.JumpHost)" })" } | Where-Object Count -GT 1) {
        $problems.Add("$($group.Name) is listed more than once")
    }

    [pscustomobject]@{
        Hosts    = $hosts.ToArray()
        Problems = $problems.ToArray()
    }
}
