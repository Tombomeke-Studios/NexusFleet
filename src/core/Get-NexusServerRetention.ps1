function Get-NexusServerRetention {
    <#
    .SYNOPSIS
    Checks the backup retention of one server: its policy, its backups, and the backups beyond the policy.

    .DESCRIPTION
    The per-server work of Test-NexusBackupRetention and Set-NexusBackupRetention (K31). It asks the platform for the
    server's own retention policy (the connector's GetBackupRetention) and its backups (GetBackups), and compares:

    - with a configured policy (KeepLast or KeepDays above 0): does the server have exactly that policy, and which
      backups would that policy no longer keep (Set-NexusBackupRetention lets the platform remove them);
    - without one: which backups the server's own policy no longer keeps. The platform removes those itself, so
      any that are left were not removed yet (for example because the node did not answer).

    It never throws: a server that cannot be read gets Ok $false and its Error, so one server never stops the others.

    .PARAMETER Server
    The server (a NexusFleet.Server from Get-NexusServer).

    .PARAMETER KeepLast
    The configured policy: keep at most this many backups; 0 = no limit.

    .PARAMETER KeepDays
    The configured policy: keep no backup older than this many days; 0 = no limit.

    .PARAMETER Session
    The connection (Get-NexusSession).

    .PARAMETER Config
    The configuration (Get-NexusConfig); its Platform chooses the connector.

    .PARAMETER Now
    The time the age of a backup is measured from (UTC).

    .EXAMPLE
    Get-NexusServerRetention -Server $server -KeepLast 7 -KeepDays 30 -Session $session -Config $config -Now ([datetime]::UtcNow)
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [pscustomobject]$Server,

        [ValidateRange(0, 1000)]
        [int]$KeepLast,

        [ValidateRange(0, 3650)]
        [int]$KeepDays,

        [Parameter(Mandatory)]
        [pscustomobject]$Session,

        [Parameter(Mandatory)]
        [hashtable]$Config,

        [Parameter(Mandatory)]
        [datetime]$Now
    )

    $wantSet = $KeepLast -gt 0 -or $KeepDays -gt 0
    $status = [pscustomobject]@{
        PSTypeName    = 'NexusFleet.RetentionStatus'
        Server        = $Server.Name
        ServerId      = $Server.Id
        Node          = $Server.Node
        Ok            = $false
        Policy        = $null
        KeepLast      = $null
        KeepDays      = $null
        Wanted        = $null
        Backups       = $null
        Newest        = $null
        Expired       = 0
        ExpiredBackup = @()
        Problem       = @()
        Error         = $null
    }
    if ($wantSet) {
        $status.Wanted = Format-NexusRetention -KeepLast $KeepLast -KeepDays $KeepDays
    }

    $context = @{ Session = $Session; ServerId = $Server.Id }
    try {
        $policy = Invoke-NexusPlatformOperation -Name 'GetBackupRetention' -Config $Config -Context $context
        $backups = @(Invoke-NexusPlatformOperation -Name 'GetBackups' -Config $Config -Context $context)
    }
    catch {
        $status.Error = $_.Exception.Message
        return $status
    }

    $status.KeepLast = $policy.KeepLast
    $status.KeepDays = $policy.KeepDays
    $status.Policy = Format-NexusRetention -KeepLast $policy.KeepLast -KeepDays $policy.KeepDays
    $status.Backups = $backups.Count
    if ($backups.Count -gt 0) {
        $status.Newest = ($backups | Sort-Object -Property CreatedAt -Descending | Select-Object -First 1).CreatedAt
    }

    # The policy the backups are measured against: the configured one when there is one, else the server's own.
    $differs = $wantSet -and ($policy.KeepLast -ne $KeepLast -or $policy.KeepDays -ne $KeepDays)
    if ($wantSet) {
        $expired = @(Get-NexusExpiredBackup -Backup $backups -KeepLast $KeepLast -KeepDays $KeepDays -Now $Now)
    }
    else {
        $expired = @(Get-NexusExpiredBackup -Backup $backups -KeepLast $policy.KeepLast -KeepDays $policy.KeepDays -Now $Now)
    }
    $status.Expired = $expired.Count
    $status.ExpiredBackup = $expired

    $problems = @()
    if ($differs) {
        $problems += "its policy is '$($status.Policy)', the configured one is '$($status.Wanted)'"
    }
    if ($expired.Count -gt 0 -and $differs) {
        $problems += "$($expired.Count) backup(s) beyond the configured policy: Set-NexusBackupRetention lets $($Config.Platform) remove them"
    }
    elseif ($expired.Count -gt 0) {
        $problems += "$($expired.Count) backup(s) beyond its policy that $($Config.Platform) has not removed yet (it tries again later; Set-NexusBackupRetention asks it now)"
    }
    $status.Problem = $problems
    $status.Ok = $problems.Count -eq 0
    $status
}
