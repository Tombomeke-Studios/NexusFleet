function Backup-NexusFleet {
    <#
    .SYNOPSIS
    Backs up servers across the fleet now: one backup per server, with a result per server.

    .DESCRIPTION
    Asks the platform to back up each server (NexusInfra: POST /deployments/<id>/backups). NexusInfra has the
    server's node write a tar of the server's data directory into the agent's backups volume, copies it off-site
    when that node has an off-site bucket, and then applies the server's own retention policy, which can remove old
    backups (Expired says how many). Backup-NexusFleet does not make backups itself; it starts them across the fleet.

    The servers come from the pipeline (Get-NexusServer), or, without input, from the platform: every running server,
    or only those of -Node or with -Name in their name. An empty pipeline backs up nothing. A server that is not
    running is refused by NexusInfra and gets a failed result.

    The servers are backed up one after the other: each backup is a tar written on a node, and NexusInfra answers only
    when it is written (time-out Backup.TimeoutSeconds). A server that fails gets its own result; the next server is
    still backed up.

    -WhatIf is the dry run: nothing is backed up, and every server gets a result with PlanOnly = $true. -Confirm asks
    per server.

    .PARAMETER Server
    The servers to back up: the objects of Get-NexusServer, through the pipeline.

    .PARAMETER Node
    Without pipeline input: only the running servers on this node (its name in the inventory).

    .PARAMETER Name
    Without pipeline input: only the running servers whose name contains this text.

    .EXAMPLE
    Backup-NexusFleet -WhatIf

    Shows which servers would be backed up, and backs up nothing.

    .EXAMPLE
    Backup-NexusFleet -Node node-home01 -Confirm:$false

    Backs up every running server on one node, for example before Update-NexusNode.

    .EXAMPLE
    Backup-NexusFleet -Confirm:$false | Where-Object { -not $_.Success } | Format-Table Server, Node, Error

    Backs up every running server and shows only the ones that failed, with the reason.

    .INPUTS
    NexusFleet.Server
    The servers from Get-NexusServer.

    .OUTPUTS
    NexusFleet.BackupResult
    Server, ServerId, Node, Success, PlanOnly (a -WhatIf result), Backup (the new backup's name), SizeBytes, Offsite
    (stored, failed, or empty when the node copies nothing off-site), Expired (old backups the retention policy
    removed) and Error.

    .NOTES
    Needs Connect-NexusInfra first (error NexusFleet.NotConnected otherwise), with a token that has the scope write.
    Logs: logs/<RunId>/run.log in your NexusFleet user folder, one line per server.
    The backups are the platform's (docs/connectors.md); a platform without backups stops with
    NexusFleet.OperationNotSupported. Retention: Test-NexusBackupRetention and Set-NexusBackupRetention.

    .LINK
    https://github.com/Tombomeke-Studios/NexusFleet/blob/dev/docs/user-guide.md#backup-nexusfleet

    .LINK
    about_NexusFleet

    .LINK
    Get-NexusBackup

    .LINK
    Get-NexusServer
    #>
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Filter')]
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
        [string]$Name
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

        # Without input only the running servers: a stopped server cannot be backed up.
        try {
            $servers = @(Resolve-NexusServerList -Server $collected -FromPipeline:$MyInvocation.ExpectingInput -Session $session -Config $config -Node $Node -Name $Name -Status 'running')
        }
        catch {
            $caught = $_
            Write-NexusLog -Context $run -Level Error -Message "Listing servers failed: $($caught.Exception.Message)"
            $PSCmdlet.ThrowTerminatingError($caught)
        }
        Write-NexusLog -Context $run -Message "Backup of $($servers.Count) server(s)"

        $failed = 0
        foreach ($item in $servers) {
            $label = "$($item.Name) ($($item.Id))"
            $result = [pscustomobject]@{
                PSTypeName = 'NexusFleet.BackupResult'
                Server     = $item.Name
                ServerId   = $item.Id
                Node       = $item.Node
                Success    = $false
                PlanOnly   = $false
                Backup     = $null
                SizeBytes  = $null
                Offsite    = $null
                Expired    = 0
                Error      = $null
            }

            # Not inside a parallel block, so ShouldProcess can ask here, per server.
            if (-not $PSCmdlet.ShouldProcess("server $label on node $($item.Node)", 'Back up')) {
                $result.PlanOnly = $true
                $result.Success = $true
                Write-NexusLog -Context $run -Message "Would back up $label"
                $result
                continue
            }

            try {
                $backup = Invoke-NexusPlatformOperation -Name 'InvokeBackup' -Config $config -Context @{ Session = $session; ServerId = $item.Id }
                $result.Success = $true
                $result.Backup = $backup.Name
                $result.SizeBytes = $backup.SizeBytes
                $result.Offsite = $backup.Offsite
                $result.Expired = $backup.Expired
                Write-NexusLog -Context $run -Message "Backed up $($label): $($backup.Name), $($backup.SizeBytes) bytes, $($backup.Expired) old backup(s) removed by the retention policy"
            }
            catch {
                $caught = $_
                $result.Error = $caught.Exception.Message
                # A time-out only means no answer came: the node may still be writing the tar.
                if ($caught.FullyQualifiedErrorId -like 'NexusApi.Unreachable*') {
                    $result.Error += ' The node may still finish it: check with Get-NexusBackup, or raise Backup.TimeoutSeconds.'
                }
                $failed++
                Write-NexusLog -Context $run -Level Warning -Message "Backup of $label failed: $($result.Error)"
            }

            if ($result.Offsite -eq 'failed') {
                $warning = "The backup of $label was made on its node, but was not copied off-site."
                Write-Warning $warning
                Write-NexusLog -Context $run -Level Warning -Message $warning
            }
            $result
        }
        Write-NexusLog -Context $run -Message "Backup done: $($servers.Count - $failed) of $($servers.Count) server(s) succeeded"
    }
}
