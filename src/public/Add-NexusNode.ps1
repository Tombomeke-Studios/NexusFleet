function Add-NexusNode {
    <#
    .SYNOPSIS
    Turns one or a few machines into healthy NexusInfra nodes, given by their address, without an inventory file.

    .DESCRIPTION
    The short way for a few hosts (F3 in docs/verbeterplan.md): give the address, the SSH user and the key, and
    Add-NexusNode does the rest. It is not a second installation: it builds the same NexusFleet.Host objects as
    Import-NexusInventory (with the same checks) and passes them to Install-NexusNode, which runs the same preflight
    and steps as always:

      1. Preflight       the checks of Test-NexusHost; a host that is not ready is not touched
      2. Docker          installed when it is missing
      3. RegisterNode    the node is registered in NexusInfra
      4. AgentContainer  the node agent is started, with every option it needs
      5. VerifyHealthy   NexusInfra must report the node healthy
      6. AgentReachable  NexusInfra must be able to call the agent

    Every host gets its own result; one failing host does not stop the others; a second run changes nothing.

    The name of each node is node-<address> with dots as dashes (node-20-31-4-5), unless -Name is given for a single
    address. A host that was installed successfully is recorded in inventory.json of your NexusFleet user folder
    (K21), so Import-NexusInventory (without -Path) gives it to Get-NexusFleetStatus, Sync-NexusFleet and
    Remove-NexusNode later. Adding the same host again updates its entry.

    -WhatIf shows the plan per host and changes nothing (nothing is recorded either). The agent's secrets come from
    Set-NexusAgentSecret, or from -RabbitMqUrl and -InternalApiToken.

    .PARAMETER Address
    The IP address or host name of each machine, as this computer reaches it over SSH. Several with commas:
    -Address 20.31.4.5, 20.31.4.6.

    .PARAMETER User
    The SSH user on the machines, which may use sudo without a password (e.g. azureuser on Azure, ubuntu on AWS).

    .PARAMETER KeyFile
    The SSH private key for the machines, e.g. ~/.ssh/azure.pem. Default: ssh's own keys and agent.

    .PARAMETER Port
    The SSH port of the machines (1-65535). Default: 22.

    .PARAMETER Name
    The node name in NexusInfra (lowercase letters, digits and dashes, starting with a letter). Only with one address.
    Default: node-<address>, e.g. node-20-31-4-5.

    .PARAMETER Location
    Where the machines are, as NexusInfra shows it (e.g. azure-westeurope). Default: default.

    .PARAMETER Reach
    How the control plane reaches the agent: direct (it calls the agent on port 9100 of the address, the default) or
    outbound (the agent connects to the control plane itself, for a machine behind NAT; see docs/agent-link.md).

    .PARAMETER RabbitMqUrl
    The broker URL for the agents, as a SecureString. Default: the one stored by Set-NexusAgentSecret.

    .PARAMETER InternalApiToken
    NexusInfra's INTERNAL_API_TOKEN, as a SecureString. Default: the one stored by Set-NexusAgentSecret.

    .PARAMETER ThrottleLimit
    How many machines are installed at the same time (1-256). Default: Install.ThrottleLimit from the config.

    .EXAMPLE
    Add-NexusNode -Address 20.31.4.5 -User azureuser -KeyFile ~/.ssh/azure.pem

    Turns the machine at 20.31.4.5 into the healthy node node-20-31-4-5 and records it in your inventory.

    .EXAMPLE
    Add-NexusNode -Address 20.31.4.5, 20.31.4.6 -User azureuser -KeyFile ~/.ssh/azure.pem -Location azure-westeurope -WhatIf

    Shows per machine what would be done, and changes nothing.

    .EXAMPLE
    Add-NexusNode -Address 192.168.0.50 -User fleet -Name node-home01 -Location home

    One machine on the home network, with a name of your own.

    .INPUTS
    None. Add-NexusNode does not take pipeline input; for many hosts use an inventory and Install-NexusNode.

    .OUTPUTS
    NexusFleet.InstallResult
    One per machine, as Install-NexusNode returns it: Host, Success, Changed, PlanOnly, Step, Error, Steps, Preflight.

    .NOTES
    Needs Connect-NexusInfra first and the agent's secrets (Set-NexusAgentSecret). Error ids: NexusFleet.HostInvalid
    (an address, user, port or name that is not valid, every problem at once; nothing is touched), and those of
    Install-NexusNode (NexusFleet.NotConnected, NexusFleet.BrokerUrlInvalid, NexusFleet.TokenNotStored).

    .LINK
    https://github.com/Tombomeke-Studios/NexusFleet/blob/dev/docs/user-guide.md#add-nexusnode

    .LINK
    about_NexusFleet

    .LINK
    Install-NexusNode

    .LINK
    Import-NexusInventory
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string[]]$Address,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$User,

        [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf }, ErrorMessage = "The key file '{0}' does not exist.")]
        [string]$KeyFile,

        [ValidateRange(1, 65535)]
        [int]$Port = 22,

        [string]$Name,

        [ValidateNotNullOrEmpty()]
        [string]$Location = 'default',

        [ValidateSet('direct', 'outbound')]
        [string]$Reach = 'direct',

        [securestring]$RabbitMqUrl,

        [securestring]$InternalApiToken,

        [ValidateRange(1, 256)]
        [int]$ThrottleLimit
    )

    $config = Get-NexusConfig
    # A full path, so ssh gets no ~ and the recorded inventory works from any folder.
    $keyPath = if ($KeyFile) { (Resolve-Path -LiteralPath $KeyFile).ProviderPath } else { $null }

    # The same entries an inventory file has, one per address.
    $entries = foreach ($item in $Address) {
        $nodeName = $Name
        if (-not $nodeName) {
            # 20.31.4.5 -> node-20-31-4-5; vm1.example.com -> node-vm1-example-com (at most 63 characters).
            $nodeName = 'node-' + ($item.ToLowerInvariant() -replace '[^a-z0-9]+', '-').Trim('-')
            $nodeName = $nodeName.Substring(0, [Math]::Min(63, $nodeName.Length)).TrimEnd('-')
        }
        $entry = @{ name = $nodeName; address = $item; port = $Port; user = $User; location = $Location; reach = $Reach }
        if ($keyPath) {
            $entry.keyFile = $keyPath
        }
        $entry
    }

    # The checks of Import-NexusInventory, so an address or a name is held to the same rules.
    $list = ConvertTo-NexusHostList -Entry @($entries) -AgentPort $config.Agent.Port
    $problems = @($list.Problems)
    if ($Name -and $Address.Count -gt 1) {
        $problems += '-Name can only be used with one address (every node needs its own name)'
    }
    if ($problems.Count -gt 0) {
        $message = "Add-NexusNode cannot add these hosts; nothing was touched:`n- " + ($problems -join "`n- ")
        $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                [System.ArgumentException]::new($message), 'NexusFleet.HostInvalid', 'InvalidArgument', $Address))
    }

    # Exactly Install-NexusNode, with only the parameters that were given. -WhatIf and -Confirm reach it by themselves
    # ($WhatIfPreference and $ConfirmPreference are inherited).
    $install = @{}
    foreach ($parameterName in 'RabbitMqUrl', 'InternalApiToken', 'ThrottleLimit') {
        if ($PSBoundParameters.ContainsKey($parameterName)) {
            $install[$parameterName] = $PSBoundParameters[$parameterName]
        }
    }
    $results = @($list.Hosts | Install-NexusNode @install)

    # Record the hosts that are now nodes, so status, drift and removal know them later (K21).
    $installed = @($results | Where-Object { $_.Success -and -not $_.PlanOnly } | ForEach-Object Host)
    if ($installed.Count -gt 0 -and $PSCmdlet.ShouldProcess('your NexusFleet inventory (inventory.json in the user folder)', "Record $($installed -join ', ')")) {
        $inventoryPath = Save-NexusUserInventory -HostInfo @($list.Hosts | Where-Object Name -In $installed)
        Write-Verbose "Recorded $($installed -join ', ') in $inventoryPath"
    }

    # One result per host, each on its own (not the array as one object).
    foreach ($result in $results) {
        $result
    }
}
