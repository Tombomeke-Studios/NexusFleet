function Get-NexusBackup {
    <#
    .SYNOPSIS
    Lists the backups the platform keeps of each server, across the fleet.

    .DESCRIPTION
    Asks the platform for the backups of every server (NexusInfra: GET /deployments/<id>/backups) and returns one
    object per backup, with the server and the node it belongs to. NexusInfra keeps a backup as a tar of the
    server's data on the node itself, in the agent's backups volume, and sometimes also off-site (Offsite).

    The servers come from the pipeline (Get-NexusServer), or, without input, from the platform: every server, or
    only those of -Node or with -Name in their name. An empty pipeline lists nothing.

    One server whose backups cannot be read gets an error (NexusFleet.BackupListFailed); the others are still listed.

    Nothing is changed.

    .PARAMETER Server
    The servers whose backups to list: the objects of Get-NexusServer, through the pipeline.

    .PARAMETER Node
    Without pipeline input: only the servers on this node (its name in the inventory).

    .PARAMETER Name
    Without pipeline input: only the servers whose name contains this text.

    .EXAMPLE
    Get-NexusBackup | Format-Table Server, Node, Name, CreatedAt, SizeBytes, Offsite

    Shows every backup of every server.

    .EXAMPLE
    Get-NexusServer -Name minecraft | Get-NexusBackup | Sort-Object CreatedAt | Select-Object -Last 1

    The newest backup of the servers with minecraft in their name.

    .EXAMPLE
    Get-NexusBackup -Node node-home01 | Measure-Object -Property SizeBytes -Sum

    How much room the backups of one node take.

    .INPUTS
    NexusFleet.Server
    The servers from Get-NexusServer.

    .OUTPUTS
    NexusFleet.Backup
    Server, ServerId, Node, Id, Name, CreatedAt (UTC), SizeBytes, Offsite (stored, failed, or empty when the node
    copies nothing off-site) and Path (the directory in the server that was backed up).

    .NOTES
    Needs Connect-NexusInfra first (error NexusFleet.NotConnected otherwise). Logs: logs/<RunId>/run.log in your
    NexusFleet user folder, with how many backups were listed and every server that could not be read.
    The backups come from the platform's connector (docs/connectors.md); a platform without backups stops with
    NexusFleet.OperationNotSupported.

    .LINK
    https://github.com/Tombomeke-Studios/NexusFleet/blob/dev/docs/user-guide.md#get-nexusbackup

    .LINK
    about_NexusFleet

    .LINK
    Backup-NexusFleet

    .LINK
    Test-NexusBackupRetention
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

        try {
            $servers = @(Resolve-NexusServerList -Server $collected -FromPipeline:$MyInvocation.ExpectingInput -Session $session -Config $config -Node $Node -Name $Name)
        }
        catch {
            $caught = $_
            Write-NexusLog -Context $run -Level Error -Message "Listing servers failed: $($caught.Exception.Message)"
            $PSCmdlet.ThrowTerminatingError($caught)
        }

        $count = 0
        foreach ($item in $servers) {
            try {
                $backups = @(Invoke-NexusPlatformOperation -Name 'GetBackups' -Config $config -Context @{ Session = $session; ServerId = $item.Id })
            }
            catch {
                # One server that cannot be read is an error of its own; the next server is still listed.
                $message = "The backups of server $($item.Name) ($($item.Id)) could not be read: $($_.Exception.Message)"
                Write-NexusLog -Context $run -Level Warning -Message $message
                Write-Error -Message $message -ErrorId 'NexusFleet.BackupListFailed' -Category ReadError -TargetObject $item.Id
                continue
            }
            foreach ($backup in $backups) {
                $count++
                [pscustomobject]@{
                    PSTypeName = 'NexusFleet.Backup'
                    Server     = $item.Name
                    ServerId   = $item.Id
                    Node       = $item.Node
                    Id         = $backup.Id
                    Name       = $backup.Name
                    CreatedAt  = $backup.CreatedAt
                    SizeBytes  = $backup.SizeBytes
                    Offsite    = $backup.Offsite
                    Path       = $backup.Path
                }
            }
        }
        Write-NexusLog -Context $run -Message "Listed $count backup(s) of $($servers.Count) server(s)"
    }
}
