function Format-NexusRetention {
    <#
    .SYNOPSIS
    A retention policy in words, for messages and logs: keep the last 7, at most 30 days.

    .DESCRIPTION
    The same words NexusInfra writes in a server's event list when its policy changes, so the two read alike.

    .PARAMETER KeepLast
    Keep at most this many backups; 0 = no limit.

    .PARAMETER KeepDays
    Keep no backup older than this many days; 0 = no limit.

    .EXAMPLE
    Format-NexusRetention -KeepLast 7 -KeepDays 30
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [int]$KeepLast,

        [int]$KeepDays
    )

    if ($KeepLast -eq 0 -and $KeepDays -eq 0) {
        return 'keep every backup'
    }
    $parts = @()
    if ($KeepLast -gt 0) { $parts += "the last $KeepLast" }
    if ($KeepDays -gt 0) { $parts += "$KeepDays days" }
    'keep ' + ($parts -join ', at most ')
}
