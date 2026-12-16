function Invoke-NexusHostPreflight {
    <#
    .SYNOPSIS
    Checks whether one host is ready to become a node, and returns one NexusFleet.PreflightResult. Never throws.

    .DESCRIPTION
    The per-host work of Test-NexusHost (E3: tested directly, the parallel loop around it stays thin).
      1. One ssh call ('true'): Reachable and SshAuth. Exit 255 with "Permission denied" means the host answered but
         refused the key (SshAuth fails); any other exit 255 means it could not be reached. Then nothing else runs.
      2. One ssh call with a small script that prints key=value facts: OS, sudo, free disk space on /, Docker, and
         the answer (yes or no) of each test of the platform's own checks.
    Checks: Reachable, SshAuth, OS, Sudo, DiskSpace, Docker, then the platform's own checks: the connector's
    GetHostChecks operation (docs/connectors.md), left out when the platform has none. For NexusInfra: Broker (the
    broker, config Broker.Host:Port, can be reached from the host) and, for a host with reach "outbound",
    AgentLink (the control plane supports the agent link, and the host reaches the link's address). Each check is
    Pass, Fail or Warning, and a failed one ends with a "Fix:" sentence. A missing Docker
    is only a Warning: Install-NexusNode installs it. Success is $true when no check failed; Step is the first
    failed check and Error its detail. Any unexpected error becomes a failed result (Step 'Preflight'), so one bad
    host never stops the others.

    .PARAMETER HostInfo
    A NexusFleet.Host from Import-NexusInventory.

    .PARAMETER Config
    The NexusFleet config (Get-NexusConfig): Platform, Ssh and Preflight are used, and the platform's checks use
    their own sections (NexusInfra: Broker).

    .PARAMETER LinkUrl
    The agent link URL (Get-NexusAgentLinkUrl), for a host with reach "outbound"; passed to the platform's checks.

    .PARAMETER LinkUnsupported
    The connected control plane does not list the agent-link feature: an outbound host then fails AgentLink.

    .PARAMETER RunContext
    Optional run context: every check is then logged in the host's log.

    .EXAMPLE
    Invoke-NexusHostPreflight -HostInfo $host -Config (Get-NexusConfig)
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [PSTypeName('NexusFleet.Host')]
        [pscustomobject]$HostInfo,

        [Parameter(Mandatory)]
        [hashtable]$Config,

        [PSTypeName('NexusFleet.RunContext')]
        [pscustomobject]$RunContext,

        [string]$LinkUrl,

        [switch]$LinkUnsupported
    )

    # What to do about a failed check, in plain words, added to its Detail (and so to the Error of the result).
    # A message that only says what failed leaves the user searching (verbeterplan, F11).
    $user = $HostInfo.User
    # The Add-NexusNode line that prepares this host (K24), with -Port when it is not the default.
    $addLine = "Add-NexusNode -Address $($HostInfo.Address) -User $user" + $(if ($HostInfo.Port -and $HostInfo.Port -ne 22) { " -Port $($HostInfo.Port)" } else { '' })
    $fixes = @{
        Reachable = if ($HostInfo.PSObject.Properties['JumpHost'] -and $HostInfo.JumpHost) {
            "Fix: check that the jump host $($HostInfo.JumpHost) lets you in with ssh from this machine (same key), and that it reaches $($HostInfo.Address) on port $($HostInfo.Port) (the private address as the jump host sees it)."
        }
        else {
            "Fix: check that the host is on, that the address and port in the inventory are right, and that port $($HostInfo.Port) is open from this machine. A machine with only a private address (another network, an Azure VM without a public IP) needs a jumpHost in the inventory."
        }
        SshAuth   = "Fix: check the user and keyFile in the inventory; the public key must be in ~/.ssh/authorized_keys of $user on the host. A freshly installed machine: $addLine prepares it with $user's password."
        OS        = 'Fix: use a supported OS (Preflight.SupportedOs in the config).'
        Sudo      = "Fix: $addLine sets it up with $user's password; or on the host, as root: echo '$user ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/$user && chmod 440 /etc/sudoers.d/$user"
        DiskSpace = 'Fix: free up or add disk space on /.'
    }

    $checks = [System.Collections.Generic.List[object]]::new()
    $addCheck = {
        param([string]$Name, [string]$Status, [string]$Detail)
        if ($Status -eq 'Fail' -and $fixes.ContainsKey($Name)) {
            # ssh's own messages end in a full stop already: no second one.
            $Detail = "$($Detail.TrimEnd('.', ' ')). $($fixes[$Name])"
        }
        $checks.Add([pscustomobject]@{ Name = $Name; Status = $Status; Detail = $Detail })
        if ($RunContext) {
            $level = @{ Pass = 'Info'; Warning = 'Warning'; Fail = 'Error' }[$Status]
            Write-NexusLog -Context $RunContext -HostName $HostInfo.Name -Step $Name -Level $level -Message "$Status - $Detail"
        }
    }

    $ssh = Get-NexusSshParameter -HostInfo $HostInfo -Config $Config

    $unexpected = $null
    try {
        # The platform's own checks (the connector's GetHostChecks), each: Name, Test (a shell condition, or $null
        # when the check fails without asking the host), Pass, Fail and Fix. A platform may have none.
        $platformChecks = @()
        if ((Get-NexusConnector -Name $Config.Platform).Operation.GetHostChecks) {
            $context = @{ HostInfo = $HostInfo; LinkUrl = $LinkUrl; LinkUnsupported = [bool]$LinkUnsupported }
            $platformChecks = @(Invoke-NexusPlatformOperation -Name 'GetHostChecks' -Config $Config -Context $context)
        }

        # 1. Can we get in?
        $login = Invoke-NexusHostCommand @ssh -Command 'true'
        if ($login.TransportFailed) {
            if ($login.StdErr -match 'Permission denied') {
                & $addCheck 'Reachable' 'Pass' "$($HostInfo.Address):$($HostInfo.Port) answers"
                & $addCheck 'SshAuth' 'Fail' "the host refused the key for user $($HostInfo.User): $($login.StdErr)"
            }
            else {
                & $addCheck 'Reachable' 'Fail' "cannot reach $($HostInfo.Address):$($HostInfo.Port) over ssh: $($login.StdErr)"
            }
        }
        else {
            & $addCheck 'Reachable' 'Pass' "$($HostInfo.Address):$($HostInfo.Port) answers"
            & $addCheck 'SshAuth' 'Pass' "logged in as $($HostInfo.User)"

            # 2. The facts, in one connection.
            $script = @'
. /etc/os-release 2>/dev/null; echo "os=${ID:-unknown}"; echo "osversion=${VERSION_ID:-}"
if sudo -n true 2>/dev/null; then echo "sudo=yes"; else echo "sudo=no"; fi
echo "diskfreemb=$(df -Pm / | awk 'NR==2 {print $4}')"
if command -v docker >/dev/null 2>&1; then echo "docker=$(docker --version 2>/dev/null)"; else echo "docker="; fi
'@
            # Each test of a platform check on a line of its own, printing <name>=yes or <name>=no. A here-string has
            # no newline after its last line, so every line starts with one.
            foreach ($check in $platformChecks | Where-Object Test) {
                $key = $check.Name.ToLowerInvariant()
                $script += "`nif $($check.Test) 2>/dev/null; then echo `"$key=yes`"; else echo `"$key=no`"; fi"
            }
            $script += "`n"
            $answer = Invoke-NexusHostCommand @ssh -Command $script
            # The first call got in, this one did not (the connection dropped, the host refused a second login): then
            # nothing was read, and every fact would look empty ("OS '' is not supported"). Say what really happened.
            if ($answer.TransportFailed) {
                throw "ssh to $($HostInfo.Address):$($HostInfo.Port) failed while reading the host's facts: $($answer.StdErr)"
            }

            $facts = ConvertFrom-NexusFactLine -Text $answer.StdOut

            $supported = @($Config.Preflight.SupportedOs)
            if ($facts.os -in $supported) {
                & $addCheck 'OS' 'Pass' "$($facts.os) $($facts.osversion)"
            }
            else {
                & $addCheck 'OS' 'Fail' "OS '$($facts.os)' is not supported (supported: $($supported -join ', '))"
            }

            if ($facts.sudo -eq 'yes') {
                & $addCheck 'Sudo' 'Pass' "$($HostInfo.User) may use sudo without a password"
            }
            else {
                & $addCheck 'Sudo' 'Fail' "$($HostInfo.User) cannot use sudo without a password (needed to install Docker and the agent)"
            }

            $freeMb = 0
            $minMb = $Config.Preflight.MinDiskFreeMB
            if ([int]::TryParse($facts.diskfreemb, [ref]$freeMb) -and $freeMb -ge $minMb) {
                & $addCheck 'DiskSpace' 'Pass' "$freeMb MB free on /"
            }
            else {
                & $addCheck 'DiskSpace' 'Fail' "$($facts.diskfreemb) MB free on /, at least $minMb MB needed"
            }

            if ($facts.docker) {
                & $addCheck 'Docker' 'Pass' $facts.docker
            }
            else {
                & $addCheck 'Docker' 'Warning' 'Docker is not installed; Install-NexusNode will install it'
            }

            # The platform's checks: Pass when its test printed yes; a check without a test always fails.
            foreach ($check in $platformChecks) {
                if ($check.Fix) {
                    $fixes[$check.Name] = $check.Fix
                }
                if ($check.Test -and $facts[$check.Name.ToLowerInvariant()] -eq 'yes') {
                    & $addCheck $check.Name 'Pass' $check.Pass
                }
                else {
                    & $addCheck $check.Name 'Fail' $check.Fail
                }
            }
        }
    }
    catch {
        $unexpected = "preflight of $($HostInfo.Name) failed unexpectedly: $($_.Exception.Message)"
        if ($RunContext) {
            Write-NexusLog -Context $RunContext -HostName $HostInfo.Name -Step 'Preflight' -Level Error -Message $unexpected
        }
    }

    $firstFail = $checks | Where-Object Status -EQ 'Fail' | Select-Object -First 1
    [pscustomobject]@{
        PSTypeName = 'NexusFleet.PreflightResult'
        Host       = $HostInfo.Name
        Address    = $HostInfo.Address
        Success    = -not $unexpected -and -not $firstFail
        Step       = if ($unexpected) { 'Preflight' } elseif ($firstFail) { $firstFail.Name } else { $null }
        Error      = if ($unexpected) { $unexpected } elseif ($firstFail) { $firstFail.Detail } else { $null }
        Checks     = @($checks)
    }
}
