<#
.SYNOPSIS
The backup part of the demo: backups of one real server, then its retention policy checked and set, timed.

.DESCRIPTION
An extra of the demo (K37), separate from the three "Klaar als" criteria. Needs a connection (Connect-NexusInfra) and
one running server: on the lab VMs one made in the panel, in the node lab one made by New-NexusLabServer.ps1.
  1. Get-NexusServer -Name           the server to back up
  2. Backup-NexusFleet               -KeepLast + 2 backups, one after the other
  3. Get-NexusBackup                 the backups NexusInfra lists for the server
  4. Test-NexusBackupRetention       the server's policy against -KeepLast: it differs, and backups are beyond it
  5. Set-NexusBackupRetention        sets the policy; NexusInfra removes the backups beyond it
  6. Set-NexusBackupRetention        the second run: changes nothing
Then it checks the results (Checks: Check, Holds, Detail) and writes backup.json to the folder. With -Folder (the
folder of an Invoke-NexusDemo.ps1 run) it adds a section "Backups (extra)" to that run's summary.md; otherwise it
makes a new folder under -OutputPath with a summary.md of its own.

.PARAMETER ServerName
The name of the running server to back up. Default: backup-demo, the name New-NexusLabServer.ps1 gives.

.PARAMETER KeepLast
The policy to set. The server gets two backups more than this, so the policy has something to remove. Default: 1.

.PARAMETER Folder
The results folder of an Invoke-NexusDemo.ps1 run: the section goes into its summary.md.

.PARAMETER OutputPath
Where a new results folder goes when -Folder is not given. Default: lab/demo/results/ (git-ignored).

.EXAMPLE
Connect-NexusInfra
./lab/demo/Invoke-NexusBackupDemo.ps1 -ServerName backup-demo

Backs up the server backup-demo three times, then checks and sets "keep the last 1".
#>
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '',
    Justification = 'A demo script: the person watching sees each phase; the results are returned as objects and files.')]
[CmdletBinding()]
param(
    [ValidatePattern('^[A-Za-z0-9._-]+$')]
    [string]$ServerName = 'backup-demo',

    [ValidateRange(1, 10)]
    [int]$KeepLast = 1,

    [ValidateScript({ Test-Path -Path $_ -PathType Container })]
    [string]$Folder,

    [string]$OutputPath = (Join-Path -Path $PSScriptRoot -ChildPath 'results')
)

$ErrorActionPreference = 'Stop'
if (-not (Get-Module -Name NexusFleet)) {
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1')
}
$ownSummary = -not $Folder
if ($ownSummary) {
    $Folder = (New-Item -Path (Join-Path -Path $OutputPath -ChildPath ([datetime]::UtcNow.ToString('yyyyMMddTHHmmssZ'))) -ItemType Directory).FullName
}

# Runs one phase, times it, and tells the person watching what happened (as in Invoke-NexusDemo.ps1).
$phases = [System.Collections.Generic.List[object]]::new()
$timed = {
    param([string]$Name, [scriptblock]$Work)
    Write-Host "`n== $Name" -ForegroundColor Cyan
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    $output = @(& $Work)
    $clock.Stop()
    $phases.Add([pscustomobject]@{ Phase = $Name; Seconds = [math]::Round($clock.Elapsed.TotalSeconds, 1) })
    Write-Host ("   {0:n1} s" -f $clock.Elapsed.TotalSeconds)
    $output
}

$count = $KeepLast + 2
$server = & $timed 'Server (Get-NexusServer)' { Get-NexusServer -Name $ServerName | Where-Object Name -EQ $ServerName }
$server | Format-Table Name, Node, Status, Id -AutoSize | Out-Host
if ($server.Count -ne 1 -or $server[0].Status -ne 'running') {
    throw "Expected one running server named '$ServerName', found $($server.Count) ($(@($server.Status) -join ', ')). Create it first (lab/demo/README.md, 'Backups')."
}

$made = & $timed "Backups (Backup-NexusFleet, $count times)" { 1..$count | ForEach-Object { $server | Backup-NexusFleet -Confirm:$false } }
$made | Format-Table Server, Node, Success, Backup, SizeBytes, Expired, Error -AutoSize | Out-Host

$listed = & $timed 'List (Get-NexusBackup)' { $server | Get-NexusBackup }
$listed | Format-Table Server, Name, CreatedAt, SizeBytes, Path -AutoSize | Out-Host

$check = & $timed "Check (Test-NexusBackupRetention -KeepLast $KeepLast)" { $server | Test-NexusBackupRetention -KeepLast $KeepLast }
$check | Format-Table Server, Ok, Policy, Wanted, Backups, Expired, Problem -AutoSize -Wrap | Out-Host

$set = & $timed "Set (Set-NexusBackupRetention -KeepLast $KeepLast)" { $server | Set-NexusBackupRetention -KeepLast $KeepLast -Confirm:$false }
$set | Format-Table Server, Success, Changed, Policy, Removed, Error -AutoSize | Out-Host
$left = @($server | Get-NexusBackup)

$again = & $timed 'Second run (Set-NexusBackupRetention)' { $server | Set-NexusBackupRetention -KeepLast $KeepLast -Confirm:$false }
$again | Format-Table Server, Success, Changed, Removed, Error -AutoSize | Out-Host

# What the demo should show, checked on the results. No "Klaar als": these are the extra's own checks.
$madeOk = @($made | Where-Object { $_.Success -and $_.SizeBytes -gt 0 })
$madeNames = @($made.Backup)
$checks = @(
    [pscustomobject]@{
        Check  = "Backup-NexusFleet makes $count real backups"
        Holds  = $madeOk.Count -eq $count
        Detail = "$($madeOk.Count) made; sizes in bytes: $(@($made.SizeBytes) -join ', ')$(if ($made.Error) { "; errors: $(@($made.Error) -join '; ')" })"
    }
    [pscustomobject]@{
        Check  = 'Get-NexusBackup lists them'
        Holds  = @($madeNames | Where-Object { $_ -notin $listed.Name }).Count -eq 0
        Detail = "$($listed.Count) listed for $ServerName"
    }
    [pscustomobject]@{
        Check  = 'Test-NexusBackupRetention reports the different policy'
        Holds  = $check.Count -eq 1 -and -not $check[0].Ok -and $check[0].Expired -ge 2
        Detail = (@($check.Problem) + @($check.Error) | Where-Object { $_ }) -join '; '
    }
    [pscustomobject]@{
        Check  = 'Set-NexusBackupRetention sets it, NexusInfra removes the old backups'
        Holds  = $set.Count -eq 1 -and $set[0].Changed -and $set[0].Removed -ge 2 -and $left.Count -eq $KeepLast
        Detail = "removed: $(@($set.Removed) -join ', '); backups left: $($left.Count)$(if ($set.Error) { "; error: $($set.Error)" })"
    }
    [pscustomobject]@{
        Check  = 'a second run changes nothing'
        Holds  = $again.Count -eq 1 -and $again[0].Success -and -not $again[0].Changed
        Detail = "changed: $(@($again.Changed) -join ', ')"
    }
)
Write-Host "`n== Backups (extra)" -ForegroundColor Cyan
$checks | Format-Table -AutoSize -Wrap | Out-Host

[ordered]@{
    generatedAt = [datetime]::UtcNow.ToString('o')
    server      = $ServerName
    keepLast    = $KeepLast
    phases      = @($phases)
    checks      = @($checks)
    made        = @($made)
    listed      = @($listed)
} | ConvertTo-Json -Depth 4 | Set-Content -Path (Join-Path -Path $Folder -ChildPath 'backup.json')

$section = @(
    ''
    '## Backups (extra)'
    ''
    "Server ``$ServerName`` on ``$($server[0].Node)``, policy: keep the last $KeepLast. Not one of the Klaar als criteria."
    ''
    '| Phase | Seconds |'
    '|---|---|'
    ($phases | ForEach-Object { "| $($_.Phase) | $($_.Seconds) |" })
    ''
    '| Check | Holds | Detail |'
    '|---|---|---|'
    ($checks | ForEach-Object { "| $($_.Check) | $($_.Holds) | $($_.Detail) |" })
)
$summary = Join-Path -Path $Folder -ChildPath 'summary.md'
if ($ownSummary) {
    Set-Content -Path $summary -Value (@("# NexusFleet backup demo, $([datetime]::UtcNow.ToString('o'))") + $section)
}
else {
    Add-Content -Path $summary -Value $section
}
Write-Host "Results: $Folder"

[pscustomobject]@{
    Folder = $Folder
    Phases = @($phases)
    Checks = $checks
}
