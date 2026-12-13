function Test-NexusBackupRetention {
    <#
    .SYNOPSIS
    Checks the backup retention of every server: its policy, and backups older than or beyond that policy.

    .DESCRIPTION
    A retention policy says how many backups a server keeps (KeepLast) and for how long (KeepDays). NexusInfra keeps
    one per server and removes what it no longer keeps by itself, after each backup and every hour.
    Test-NexusBackupRetention checks the fleet against one policy, the configured one (Backup.KeepLast and
    Backup.KeepDays, or -KeepLast and -KeepDays):

    - a server whose own policy differs from it;
    - backups that policy would no longer keep: older than KeepDays days, or beyond the newest KeepLast. The newest
      backup is always kept, as NexusInfra does.

    Without a configured policy (both 0) each server is checked against its own policy: a backup beyond it is one
    NexusInfra could not remove yet, for example because its node did not answer.

    Every server gets a result with Ok and, when not Ok, its Problem in plain words. Set-NexusBackupRetention
    repairs what this reports. The servers come from the pipeline (Get-NexusServer), or, without input, every
    server, or only those of -Node or with -Name in their name. A server that cannot be read gets its Error; the
    others are still checked.

    Nothing is changed.

    .PARAMETER Server
    The servers to check: the objects of Get-NexusServer, through the pipeline.

    .PARAMETER Node
    Without pipeline input: only the servers on this node (its name in the inventory).

    .PARAMETER Name
    Without pipeline input: only the servers whose name contains this text.

    .PARAMETER KeepLast
    The policy to check against: keep at most this many backups; 0 = no limit. Default: Backup.KeepLast.

    .PARAMETER KeepDays
    The policy to check against: keep no backup older than this many days; 0 = no limit. Default: Backup.KeepDays.

    .EXAMPLE
    Test-NexusBackupRetention | Where-Object { -not $_.Ok } | Format-List Server, Policy, Wanted, Expired, Problem

    Shows every server that is not in order with the configured policy, and why.

    .EXAMPLE
    Test-NexusBackupRetention -KeepLast 7 -KeepDays 30

    Checks the fleet against "keep the last 7, at most 30 days", whatever the config says.

    .INPUTS
    NexusFleet.Server
    The servers from Get-NexusServer.

    .OUTPUTS
    NexusFleet.RetentionStatus
    Server, ServerId, Node, Ok, Policy (the server's own, in words), KeepLast and KeepDays (the server's own; 0 = no
    limit), Wanted (the configured policy in words, empty when none), Backups (how many), Newest (UTC), Expired (how
    many backups are beyond the policy), ExpiredBackup (those backups), Problem and Error.

    .NOTES
    Needs Connect-NexusInfra first (error NexusFleet.NotConnected otherwise). Logs: logs/<RunId>/run.log in your
    NexusFleet user folder, one line per server that is not in order.
    NexusInfra may hold a server's owner to a plan ceiling on backups per server, which it does not show; such a
    server keeps fewer backups than its policy says.
    The policy and the backups come from the platform's connector (docs/connectors.md); a platform without them
    stops with NexusFleet.OperationNotSupported.

    .LINK
    https://github.com/Tombomeke-Studios/NexusFleet/blob/dev/docs/user-guide.md#test-nexusbackupretention

    .LINK
    about_NexusFleet

    .LINK
    Set-NexusBackupRetention

    .LINK
    Get-NexusBackup
    #>
    [CmdletBinding(DefaultParameterSetName = 'Filter')]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory, ValueFromPipeline, ParameterSetName = 'Server')]
        [PSTypeName('NexusFleet.Server')]
        [pscustomobject[]]$Server,

        [Parameter(ParameterSetName = 'Filter')]
        [ValidatePattern('^[a-z][a-z0-9-]{0,62}$')]
        [string]$Node,

        [Parameter(ParameterSetName = 'Filter')]
        [ValidateNotNullOrEmpty()]
        [string]$Name,

        [ValidateRange(0, 1000)]
        [int]$KeepLast,

        [ValidateRange(0, 3650)]
        [int]$KeepDays
    )

    begin {
        $collected = [System.Collections.Generic.List[object]]::new()
    }

    process {
        foreach ($item in $Server) {
            $collected.Add($item)
        }
    }

    end {
        $session = Get-NexusSession
        $config = Get-NexusConfig
        $run = Initialize-NexusRunContext -LogRoot $config.Log.Directory -KeepRuns $config.Log.KeepRuns -Secret ([System.Net.NetworkCredential]::new('', $session.Token).Password)

        # The policy to check against: the parameters, else the config.
        if (-not $PSBoundParameters.ContainsKey('KeepLast')) { $KeepLast = $config.Backup.KeepLast }
        if (-not $PSBoundParameters.ContainsKey('KeepDays')) { $KeepDays = $config.Backup.KeepDays }
        $wanted = Format-NexusRetention -KeepLast $KeepLast -KeepDays $KeepDays
        if ($KeepLast -eq 0 -and $KeepDays -eq 0) {
            $wanted = "each server's own policy"
        }

        try {
            $servers = @(Resolve-NexusServerList -Server $collected -FromPipeline:$MyInvocation.ExpectingInput -Session $session -Config $config -Node $Node -Name $Name)
        }
        catch {
            $caught = $_
            Write-NexusLog -Context $run -Level Error -Message "Listing servers failed: $($caught.Exception.Message)"
            $PSCmdlet.ThrowTerminatingError($caught)
        }
        Write-NexusLog -Context $run -Message "Retention check of $($servers.Count) server(s) against '$wanted'"

        $now = [datetime]::UtcNow
        $inOrder = 0
        foreach ($item in $servers) {
            $status = Get-NexusServerRetention -Server $item -KeepLast $KeepLast -KeepDays $KeepDays -Session $session -Config $config -Now $now
            if ($status.Ok) {
                $inOrder++
            }
            elseif ($status.Error) {
                Write-NexusLog -Context $run -Level Warning -Message "$($item.Name) ($($item.Id)) could not be checked: $($status.Error)"
            }
            else {
                Write-NexusLog -Context $run -Level Warning -Message "$($item.Name) ($($item.Id)): $($status.Problem -join '; ')"
            }
            $status
        }
        Write-NexusLog -Context $run -Message "Retention check done: $inOrder of $($servers.Count) server(s) in order"
    }
}
