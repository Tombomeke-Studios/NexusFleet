function Test-NexusHost {
    <#
    .SYNOPSIS
    Checks in parallel whether hosts are ready to become NexusInfra nodes (preflight); changes nothing.

    .DESCRIPTION
    For every host from Import-NexusInventory, Test-NexusHost logs in over SSH and checks, in this order:

      Reachable  the host answers on its SSH port within Ssh.ConnectTimeoutSeconds
      SshAuth    the host accepts the key for the inventory's user
      OS         the operating system is supported (Preflight.SupportedOs, e.g. ubuntu)
      Sudo       the user may use sudo without a password (needed to install Docker and the agent)
      DiskSpace  at least Preflight.MinDiskFreeMB free on /
      Docker     Docker is installed; only a warning when it is not, because Install-NexusNode installs it
      Broker     the broker (Broker.Host:Broker.Port) can be reached from the host itself, as the agent will need it
      AgentLink  only for a host with reach "outbound": the control plane supports the agent link (known when
                 connected with Connect-NexusInfra), and the host reaches the link's address (Agent.Link.Url, or
                 the panel address of the connection or of Api.BaseUrl)

    When the host cannot be reached or refuses the key, the other checks are not run. A host is ready (Success) when
    no check failed; Step names the first failed check and Error says why, in plain words.

    Hosts are checked at the same time, at most -ThrottleLimit at once. One host that fails or misbehaves never stops
    the others: every host gets its own result. With more than one host at a time the results appear as hosts
    finish, so the order can differ from the inventory; with -ThrottleLimit 1 they run one after the other, in order.
    Nothing on the hosts changes. Every check is logged per host in logs/<RunId>/<host>.log.

    .PARAMETER InputObject
    The hosts to check: NexusFleet.Host objects from Import-NexusInventory, usually through the pipeline. Without
    input: the hosts recorded in your user folder (Add-NexusNode, the guided setup).

    .PARAMETER ThrottleLimit
    How many hosts are checked at the same time (1-256). Default: Preflight.ThrottleLimit from the config.
    1 checks them one after the other, in the order of the inventory.

    .EXAMPLE
    Import-NexusInventory ./config/inventory.json | Test-NexusHost

    Checks all hosts and shows one result per host.

    .EXAMPLE
    Import-NexusInventory ./config/inventory.json | Test-NexusHost | Where-Object { -not $_.Success } | Format-Table Host, Step, Error

    Shows only the hosts that are not ready, with the first failed check and why.

    .EXAMPLE
    (Import-NexusInventory ./config/inventory.json | Test-NexusHost -ThrottleLimit 1)[0].Checks

    Checks the hosts one by one and shows every check of the first host.

    .INPUTS
    NexusFleet.Host
    The hosts from Import-NexusInventory.

    .OUTPUTS
    NexusFleet.PreflightResult
    Host, Address, Success, Step (the first failed check), Error, Checks (Name, Status Pass/Fail/Warning, Detail).

    .NOTES
    Needs the OpenSSH client (ssh) and a key the hosts accept; ssh never asks for a password (BatchMode). Does not
    need Connect-NexusInfra: it only talks to the hosts. A new host key is accepted and remembered once; a changed
    host key is refused (StrictHostKeyChecking=accept-new).
    Logs: logs/<RunId>/<host>.log per host (every check) and run.log for the run, in your NexusFleet user folder.

    .LINK
    https://github.com/Tombomeke-Studios/NexusFleet/blob/dev/docs/user-guide.md#test-nexushost

    .LINK
    about_NexusFleet

    .LINK
    Import-NexusInventory

    .LINK
    Install-NexusNode
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(ValueFromPipeline)]
        [PSTypeName('NexusFleet.Host')]
        [pscustomobject[]]$InputObject,

        [ValidateRange(1, 256)]
        [int]$ThrottleLimit
    )

    begin {
        $hosts = [System.Collections.Generic.List[object]]::new()
    }

    process {
        # Only collect here; the parallel work starts in end, when all hosts are known.
        foreach ($item in $InputObject) {
            $hosts.Add($item)
        }
    }

    end {
        # Nothing piped in and no -InputObject: the hosts Add-NexusNode recorded in your user folder (K21, #228). None
        # recorded: Import-NexusInventory's error says how to add one.
        if ($hosts.Count -eq 0 -and -not $MyInvocation.ExpectingInput) {
            try {
                foreach ($item in Import-NexusInventory) {
                    $hosts.Add($item)
                }
            }
            catch {
                $PSCmdlet.ThrowTerminatingError($_)
            }
        }

        $config = Get-NexusConfig
        if (-not $PSBoundParameters.ContainsKey('ThrottleLimit')) {
            $ThrottleLimit = $config.Preflight.ThrottleLimit
        }
        $run = Initialize-NexusRunContext -LogRoot $config.Log.Directory -KeepRuns $config.Log.KeepRuns
        Write-NexusLog -Context $run -Message "Preflight of $($hosts.Count) host(s), $ThrottleLimit at a time"

        $parameter = @{ Config = $config; RunContext = $run }
        # Hosts whose agent connects outbound also need the agent link (docs/agent-link.md). Without a connection
        # the panel address comes from the config, and whether the control plane supports the link is unknown.
        if ($hosts | Where-Object Reach -EQ 'outbound') {
            $session = $null
            try { $session = Get-NexusSession } catch { $session = $null }
            $baseUrl = if ($session) { Get-NexusPublicUrl -Session $session } else { $config.Api.BaseUrl }
            $parameter.LinkUrl = Get-NexusAgentLinkUrl -Link $config.Agent.Link -BaseUrl $baseUrl
            if ($session -and 'agent-link' -notin @($session.Features)) {
                $parameter.LinkUnsupported = $true
            }
        }

        # Every host on its own, $ThrottleLimit at a time (see Invoke-NexusHostLoop); one result per host, always.
        $loop = @{
            InputObject     = @($hosts | ForEach-Object { @{ HostInfo = $_ } })
            FunctionName    = 'Invoke-NexusHostPreflight'
            Parameter       = $parameter
            FailureFunction = 'ConvertTo-NexusPreflightFailure'
            ThrottleLimit   = $ThrottleLimit
            Activity        = 'NexusFleet preflight'
        }
        $results = @(Invoke-NexusHostLoop @loop)

        $ready = @($results | Where-Object Success).Count
        Write-NexusLog -Context $run -Message "Preflight done: $ready of $($hosts.Count) host(s) ready"
        foreach ($result in $results) {
            $result
        }
    }
}
