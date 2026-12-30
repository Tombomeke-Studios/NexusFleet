function Read-NexusSetupHost {
    <#
    .SYNOPSIS
    Asks the guided setup's questions for one host and returns it as a NexusFleet.Host.

    .DESCRIPTION
    Asks, each checked at once with the inventory's rules (Read-NexusSetupField): the address, the SSH user, the SSH
    port, the key file (optional; it must exist), the node name (default node-<address>, Get-NexusNodeName), the
    location, and how the panel reaches the agent (direct, or outbound for a machine behind NAT or a firewall).

    Then the whole host is checked again together with the hosts entered before (ConvertTo-NexusHostList), so a name
    or a machine cannot be entered twice. When that finds a problem, it is shown and $null is returned: the caller asks
    for the host again.

    .PARAMETER Existing
    The host entries (hashtables) entered before in this setup.

    .PARAMETER Previous
    The previous host's entry, whose user, port, key file and location are offered as defaults.

    .PARAMETER AgentPort
    The agent's port (config Agent.Port).

    .PARAMETER DefaultReach
    The answer offered for how the panel reaches the agent: outbound when the link is encrypted, else direct.

    .EXAMPLE
    $entry = Read-NexusSetupHost -Existing @() -AgentPort 9100
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [hashtable[]]$Existing = @(),

        [hashtable]$Previous = @{},

        [Parameter(Mandatory)]
        [int]$AgentPort,

        [ValidateSet('direct', 'outbound')]
        [string]$DefaultReach = 'direct'
    )

    $address = Read-NexusSetupField -Field 'address' -Prompt 'Address of the machine (IP address or DNS name)' -AgentPort $AgentPort
    $user = Read-NexusSetupField -Field 'user' -Prompt 'SSH user on that machine (e.g. azureuser)' -Default $Previous.user -AgentPort $AgentPort
    $defaultPort = if ($Previous.port) { "$($Previous.port)" } else { '22' }
    $port = Read-NexusSetupField -Field 'port' -Prompt 'SSH port' -Default $defaultPort -AgentPort $AgentPort

    # The key file is optional (ssh then uses your default key), but when given it must exist.
    $keyFile = $null
    while ($true) {
        $answer = Read-NexusAnswer -Prompt 'SSH private key file (empty: your default key)' -Default $Previous.keyFile
        if (-not $answer) {
            break
        }
        if (Test-Path -LiteralPath $answer -PathType Leaf) {
            # A full path, so ssh gets no ~ and a saved inventory works from any folder.
            $keyFile = (Resolve-Path -LiteralPath $answer).ProviderPath
            break
        }
        Write-NexusSetupMessage -Message "  The file '$answer' does not exist. Give the path of the private key (e.g. ~/.ssh/azure.pem)."
    }

    $name = Read-NexusSetupField -Field 'name' -Prompt 'Node name' -Default (Get-NexusNodeName -Address $address) -AgentPort $AgentPort
    $defaultLocation = if ($Previous.location) { $Previous.location } else { 'default' }
    $location = Read-NexusSetupField -Field 'location' -Prompt 'Location (free text, e.g. azure-westeurope)' -Default $defaultLocation -AgentPort $AgentPort

    Write-NexusSetupMessage -Message ("  outbound: the agent connects to the panel itself, and no port of the machine is open. " +
        "direct: the panel connects to port $AgentPort of the machine.")
    $reach = Read-NexusAnswer -Prompt 'How does the panel reach the agent' -Choice 'outbound', 'direct' -Default $DefaultReach

    $entry = @{ name = $name; address = $address; user = $user; port = $port; location = $location; reach = $reach }
    if ($keyFile) {
        $entry.keyFile = $keyFile
    }

    # Together with the hosts entered before: the same name or the same machine twice is a problem.
    $problems = @((ConvertTo-NexusHostList -Entry (@($Existing) + $entry) -AgentPort $AgentPort).Problems)
    if ($problems.Count -gt 0) {
        foreach ($problem in $problems) {
            Write-NexusSetupMessage -Message "  $problem. Please enter this host again."
        }
        return $null
    }
    $entry
}
