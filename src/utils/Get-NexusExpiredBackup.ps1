function Get-NexusExpiredBackup {
    <#
    .SYNOPSIS
    The backups a retention policy no longer keeps: keep at most KeepLast, none older than KeepDays days.

    .DESCRIPTION
    The same rule NexusInfra applies when it removes backups (its retention.ts, K31): both numbers are limits, so a
    backup that breaks either one goes; 0 means no limit of that kind. The newest backup is always kept, however
    old: a server that has not been backed up for months should not lose its only copy.

    NexusFleet uses this only to report: how many backups Set-NexusBackupRetention would let NexusInfra remove, and
    which backups NexusInfra has not removed yet. NexusFleet never deletes a backup itself.

    .PARAMETER Backup
    The backups of one server; each needs a CreatedAt [datetime] in UTC.

    .PARAMETER KeepLast
    Keep at most this many backups; 0 = no limit.

    .PARAMETER KeepDays
    Keep no backup older than this many days; 0 = no limit.

    .PARAMETER Now
    The time to measure the age from (UTC).

    .EXAMPLE
    Get-NexusExpiredBackup -Backup $backups -KeepLast 7 -KeepDays 30 -Now ([datetime]::UtcNow)
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [AllowEmptyCollection()]
        [object[]]$Backup = @(),

        [ValidateRange(0, 1000)]
        [int]$KeepLast,

        [ValidateRange(0, 3650)]
        [int]$KeepDays,

        [Parameter(Mandatory)]
        [datetime]$Now
    )

    if ($KeepLast -eq 0 -and $KeepDays -eq 0) {
        return
    }

    $newestFirst = @($Backup | Sort-Object -Property CreatedAt -Descending)
    $cutoff = $Now.AddDays(-$KeepDays)
    # Index 0 is the newest backup: always kept.
    for ($index = 1; $index -lt $newestFirst.Count; $index++) {
        $item = $newestFirst[$index]
        $beyondCount = $KeepLast -gt 0 -and $index -ge $KeepLast
        $tooOld = $KeepDays -gt 0 -and $item.CreatedAt -lt $cutoff
        if ($beyondCount -or $tooOld) {
            $item
        }
    }
}
