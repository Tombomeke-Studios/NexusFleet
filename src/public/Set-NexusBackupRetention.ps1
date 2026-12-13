function Set-NexusBackupRetention {
    <#
    .SYNOPSIS
    Gives every server the configured backup retention policy; the platform then removes the backups it no longer keeps.

    .DESCRIPTION
    Sets the retention policy (keep at most KeepLast backups, none older than KeepDays days) on each server that
    Test-NexusBackupRetention reports as not in order (NexusInfra: PUT /deployments/<id>/backups/retention).
    NexusInfra applies a new policy at once: it removes the backups the policy no longer keeps, from the node and
    off-site, and says how many (Removed). Set-NexusBackupRetention never deletes a backup itself.

    The policy is -KeepLast and -KeepDays, else Backup.KeepLast and Backup.KeepDays from the config. 0 means no
    limit of that kind; with both 0 there is nothing to set (NexusFleet.BackupRetentionNotSet).

    A server that already has the policy and keeps nothing beyond it is left alone, so a second run changes nothing.
    A server that has the policy but still keeps backups beyond it is set again, which makes NexusInfra remove them
    now instead of at its next hourly round.

    Removing backups cannot be undone, so this asks before each server (ConfirmImpact High); -Confirm:$false does not
    ask. -WhatIf changes nothing and gives each server a result with PlanOnly = $true and the number of backups that
    would go. A server that fails gets its own result; the others are still set.

    .PARAMETER Server
    The servers to set: the objects of Get-NexusServer, through the pipeline.

    .PARAMETER Node
    Without pipeline input: only the servers on this node (its name in the inventory).

    .PARAMETER Name
    Without pipeline input: only the servers whose name contains this text.

    .PARAMETER KeepLast
    Keep at most this many backups per server; 0 = no limit. Default: Backup.KeepLast.

    .PARAMETER KeepDays
    Keep no backup older than this many days; 0 = no limit. Default: Backup.KeepDays.

    .EXAMPLE
    Set-NexusBackupRetention -WhatIf

    Shows which servers would get the configured policy and how many backups each would lose; changes nothing.

    .EXAMPLE
    Set-NexusBackupRetention -KeepLast 7 -KeepDays 30 -Confirm:$false

    Gives every server "keep the last 7, at most 30 days" without asking.

    .INPUTS
    NexusFleet.Server
    The servers from Get-NexusServer.

    .OUTPUTS
    NexusFleet.RetentionResult
    Server, ServerId, Node, Success, Changed (the policy was sent), PlanOnly (a -WhatIf result), Policy (the policy
    in words), Removed (backups the platform removed, or with -WhatIf would remove) and Error.

    .NOTES
    Needs Connect-NexusInfra first (error NexusFleet.NotConnected otherwise), with a token that has the scope write.
    Logs: logs/<RunId>/run.log in your NexusFleet user folder, one line per server.
    The policy is the platform's (docs/connectors.md); a platform without it stops with
    NexusFleet.OperationNotSupported.

    .LINK
    https://github.com/Tombomeke-Studios/NexusFleet/blob/dev/docs/user-guide.md#set-nexusbackupretention

    .LINK
    about_NexusFleet

    .LINK
    Test-NexusBackupRetention
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High', DefaultParameterSetName = 'Filter')]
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

        # The policy: the parameters, else the config. Without any limit there is nothing to set.
        if (-not $PSBoundParameters.ContainsKey('KeepLast')) { $KeepLast = $config.Backup.KeepLast }
        if (-not $PSBoundParameters.ContainsKey('KeepDays')) { $KeepDays = $config.Backup.KeepDays }
        if ($KeepLast -eq 0 -and $KeepDays -eq 0) {
            $message = 'There is no retention policy to set: give -KeepLast or -KeepDays, or set Backup.KeepLast or Backup.KeepDays in the config.'
            $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                    [System.ArgumentException]::new($message), 'NexusFleet.BackupRetentionNotSet', 'InvalidArgument', $null))
        }
        $policy = Format-NexusRetention -KeepLast $KeepLast -KeepDays $KeepDays

        $run = Initialize-NexusRunContext -LogRoot $config.Log.Directory -KeepRuns $config.Log.KeepRuns -Secret ([System.Net.NetworkCredential]::new('', $session.Token).Password)
        try {
            $servers = @(Resolve-NexusServerList -Server $collected -FromPipeline:$MyInvocation.ExpectingInput -Session $session -Config $config -Node $Node -Name $Name)
        }
        catch {
            $caught = $_
            Write-NexusLog -Context $run -Level Error -Message "Listing servers failed: $($caught.Exception.Message)"
            $PSCmdlet.ThrowTerminatingError($caught)
        }
        Write-NexusLog -Context $run -Message "Retention '$policy' for $($servers.Count) server(s)"

        $now = [datetime]::UtcNow
        $changed = 0
        $failed = 0
        foreach ($item in $servers) {
            $label = "$($item.Name) ($($item.Id))"
            $result = [pscustomobject]@{
                PSTypeName = 'NexusFleet.RetentionResult'
                Server     = $item.Name
                ServerId   = $item.Id
                Node       = $item.Node
                Success    = $false
                Changed    = $false
                PlanOnly   = $false
                Policy     = $policy
                Removed    = 0
                Error      = $null
            }

            # First the same check as Test-NexusBackupRetention: a server that is in order is left alone.
            $status = Get-NexusServerRetention -Server $item -KeepLast $KeepLast -KeepDays $KeepDays -Session $session -Config $config -Now $now
            if ($status.Error) {
                $result.Error = $status.Error
                $failed++
                Write-NexusLog -Context $run -Level Warning -Message "$label could not be checked: $($status.Error)"
                $result
                continue
            }
            if ($status.Ok) {
                $result.Success = $true
                Write-NexusLog -Context $run -Message "$label already has '$policy'"
                $result
                continue
            }

            # Not inside a parallel block, so ShouldProcess can ask here, per server.
            if (-not $PSCmdlet.ShouldProcess("server $label on node $($item.Node)", "Set backup retention '$policy' (removes $($status.Expired) backup(s))")) {
                $result.PlanOnly = $true
                $result.Success = $true
                $result.Removed = $status.Expired
                Write-NexusLog -Context $run -Message "Would set '$policy' on $($label): $($status.Expired) backup(s) would be removed"
                $result
                continue
            }

            try {
                $answer = Invoke-NexusPlatformOperation -Name 'SetBackupRetention' -Config $config -Context @{
                    Session = $session; ServerId = $item.Id; KeepLast = $KeepLast; KeepDays = $KeepDays
                }
                $result.Success = $true
                $result.Changed = $true
                $result.Removed = $answer.Expired
                $changed++
                Write-NexusLog -Context $run -Message "Set '$policy' on $($label): $($answer.Expired) backup(s) removed"
            }
            catch {
                $result.Error = $_.Exception.Message
                $failed++
                Write-NexusLog -Context $run -Level Warning -Message "Setting '$policy' on $label failed: $($result.Error)"
            }
            $result
        }
        Write-NexusLog -Context $run -Message "Retention done: $changed changed, $failed failed, of $($servers.Count) server(s)"
    }
}
