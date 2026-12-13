# The fake backup platform the backup cmdlet tests share (not a *.Tests.ps1 file). It stands in for the connector's
# operations (Invoke-NexusPlatformOperation), so the cmdlets are tested without NexusInfra's API; the operations
# themselves are tested in tests/connectors/NexusInfra/Connector.Tests.ps1.
#
#   $platform = Get-FakeBackupPlatform
#   Mock -ModuleName NexusFleet -CommandName Invoke-NexusPlatformOperation -MockWith {
#       Invoke-FakeBackupOperation -Platform $platform -Name $Name -Context $Context
#   }

function Get-FakeBackupPlatform {
    # A new fake platform on every call.
    # Three servers on two nodes; srv-3 is stopped. Every server has two backups, one 1 day and one 40 days old.
    $now = [datetime]::UtcNow
    $platform = @{
        Servers   = [System.Collections.Generic.List[object]]::new()
        Backups   = @{}
        Retention = @{}
        # ServerId -> error message: every operation on that server fails with it.
        Fail      = @{}
        # Every operation asked, as "<Name> <ServerId>".
        Calls     = [System.Collections.Generic.List[string]]::new()
    }
    foreach ($server in @(
            @{ Id = 'srv-1'; Name = 'web'; Status = 'running'; Node = 'node-a' }
            @{ Id = 'srv-2'; Name = 'game'; Status = 'running'; Node = 'node-b' }
            @{ Id = 'srv-3'; Name = 'old'; Status = 'stopped'; Node = 'node-b' }
        )) {
        $platform.Servers.Add([pscustomobject]@{
                PSTypeName = 'NexusFleet.Server'; Id = $server.Id; Name = $server.Name; Status = $server.Status; Node = $server.Node; Type = 'app'
            })
        $platform.Backups[$server.Id] = [System.Collections.Generic.List[object]]::new()
        foreach ($age in 1, 40) {
            $platform.Backups[$server.Id].Add([pscustomobject]@{
                    Id = "$($server.Id)-bk$age"; Name = "backup-$age"; Path = '/data'; SizeBytes = 1024 * $age
                    CreatedAt = $now.AddDays(-$age); Offsite = $null
                })
        }
        $platform.Retention[$server.Id] = @{ KeepLast = 0; KeepDays = 0 }
    }
    $platform
}

function Invoke-FakeBackupOperation {
    param([hashtable]$Platform, [string]$Name, [hashtable]$Context)

    $Platform.Calls.Add("$Name $($Context.ServerId)".Trim())
    if ($Context.ServerId -and $Platform.Fail.ContainsKey($Context.ServerId)) {
        throw $Platform.Fail[$Context.ServerId]
    }
    switch ($Name) {
        'GetServers' {
            $Platform.Servers | Where-Object {
                (-not $Context.Node -or $_.Node -eq $Context.Node) -and
                (-not $Context.Status -or $_.Status -eq $Context.Status) -and
                (-not $Context.Name -or $_.Name -like "*$($Context.Name)*")
            }
        }
        'GetBackups' {
            $Platform.Backups[$Context.ServerId] | Sort-Object -Property CreatedAt -Descending
        }
        'InvokeBackup' {
            $server = $Platform.Servers | Where-Object Id -EQ $Context.ServerId
            if ($server.Status -ne 'running') {
                throw 'NexusInfra API POST failed 409: conflict. NexusInfra says: deployment is not running'
            }
            $backup = [pscustomobject]@{
                Id = "$($Context.ServerId)-new"; Name = 'backup-new'; Path = '/data'; SizeBytes = 512
                CreatedAt = [datetime]::UtcNow; Offsite = $null
            }
            $Platform.Backups[$Context.ServerId].Add($backup)
            $backup | Select-Object -Property *, @{ Name = 'Expired'; Expression = { 0 } }
        }
        'GetBackupRetention' {
            $policy = $Platform.Retention[$Context.ServerId]
            [pscustomobject]@{ KeepLast = $policy.KeepLast; KeepDays = $policy.KeepDays }
        }
        'SetBackupRetention' {
            $Platform.Retention[$Context.ServerId] = @{ KeepLast = $Context.KeepLast; KeepDays = $Context.KeepDays }
            # NexusInfra applies the policy at once; the module's own rule stands in for NexusInfra's here.
            $expired = @(& (Get-Module -Name NexusFleet) {
                    param($Backup, $KeepLast, $KeepDays)
                    Get-NexusExpiredBackup -Backup $Backup -KeepLast $KeepLast -KeepDays $KeepDays -Now ([datetime]::UtcNow)
                } $Platform.Backups[$Context.ServerId] $Context.KeepLast $Context.KeepDays)
            foreach ($gone in $expired) {
                $null = $Platform.Backups[$Context.ServerId].Remove($gone)
            }
            [pscustomobject]@{ KeepLast = $Context.KeepLast; KeepDays = $Context.KeepDays; Expired = $expired.Count }
        }
        default { throw "The fake backup platform has no operation $Name" }
    }
}
