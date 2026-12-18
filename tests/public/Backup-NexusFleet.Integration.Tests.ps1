# Integration test: the backup cmdlets against the NexusInfra of the node lab (./lab/node-lab/Start-NodeLab.ps1).
# First without servers (the lab starts with none), so the routes, the token and the error handling are proven:
#   - without servers every cmdlet does nothing and fails nothing;
#   - a server NexusInfra does not know gets its own failed result (404) from each cmdlet.
# Then with one real server (K36): node-lab1 is installed, ./lab/node-lab/New-NexusLabServer.ps1 asks NexusInfra
# for a small server on it, and
#   - Backup-NexusFleet makes real backups (tars on the node), which Get-NexusBackup lists;
#   - Test-NexusBackupRetention reports that the server's policy differs from the config's (Backup.KeepLast = 1);
#   - Set-NexusBackupRetention sets it, NexusInfra removes the old backups, and a second run changes nothing.
# The server is deleted again afterwards, so the node can be removed by the tests that follow.
# Skipped when the lab is not running.
# Run: Invoke-Pester -Path ./tests/public/Backup-NexusFleet.Integration.Tests.ps1 -TagFilter Integration -Output Detailed
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll are used in It blocks and mocks; the analyzer does not look across script blocks.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Lab-only secrets, created by Start-NodeLab.ps1 in the git-ignored .keys folder.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force -PassThru
    $keys = Join-Path -Path $PSScriptRoot -ChildPath '../../lab/node-lab/.keys'
    $labAvailable = (Test-Path -Path "$keys/api-token") -and
    (Test-Connection -TargetName '127.0.0.1' -TcpPort 29400 -TimeoutSeconds 2 -Quiet)
    if (-not $labAvailable) {
        return
    }

    $config = & $module { param($Local) Get-NexusConfig -LocalPath $Local } "$keys/nexusinfra.lab.psd1"
    $token = ConvertTo-SecureString -String (Get-Content -Path "$keys/api-token" -Raw) -AsPlainText -Force
    $newServer = Join-Path -Path $PSScriptRoot -ChildPath '../../lab/node-lab/New-NexusLabServer.ps1'
    $unknown = [pscustomobject]@{ PSTypeName = 'NexusFleet.Server'; Id = 'no-such-server'; Name = 'ghost'; Status = 'running'; Node = 'node-lab1'; Type = 'app' }
}

AfterAll {
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'The backup cmdlets against the node lab' -Tag 'Integration' {
    BeforeAll {
        if (-not $labAvailable) {
            return
        }
        Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith { $config }
        $null = Connect-NexusInfra -Token $token
    }

    BeforeEach {
        if (-not $labAvailable) {
            Set-ItResult -Skipped -Because 'the node lab is not running (./lab/node-lab/Start-NodeLab.ps1)'
        }
    }

    It 'does nothing and fails nothing when NexusInfra runs no servers' {
        @(Get-NexusBackup) | Should -HaveCount 0
        @(Backup-NexusFleet -Confirm:$false) | Should -HaveCount 0
        @(Test-NexusBackupRetention) | Should -HaveCount 0
        @(Set-NexusBackupRetention -KeepLast 3 -Confirm:$false) | Should -HaveCount 0
    }

    It 'Get-NexusBackup reports a server NexusInfra does not know as an error of its own' {
        $backups = @($unknown | Get-NexusBackup -ErrorVariable problems -ErrorAction SilentlyContinue)

        $backups | Should -HaveCount 0
        $reported = @($problems | Where-Object { $_.FullyQualifiedErrorId -like 'NexusFleet.BackupListFailed*' })
        $reported | Should -HaveCount 1
        $reported[0].Exception.Message | Should -Match '404'
    }

    It 'Backup-NexusFleet gives a server NexusInfra does not know a failed result' {
        $results = @($unknown | Backup-NexusFleet -Confirm:$false)

        $results | Should -HaveCount 1
        $results[0].Success | Should -BeFalse
        $results[0].Error | Should -Match '404'
    }

    It 'Test- and Set-NexusBackupRetention give a server NexusInfra does not know its error' {
        $status = @($unknown | Test-NexusBackupRetention -KeepLast 3)
        $set = @($unknown | Set-NexusBackupRetention -KeepLast 3 -Confirm:$false)

        $status[0].Ok | Should -BeFalse
        $status[0].Error | Should -Match '404'
        $set[0].Success | Should -BeFalse
        $set[0].Error | Should -Match '404'
    }
}

Describe 'The backup cmdlets on a real server in the node lab' -Tag 'Integration' {
    BeforeAll {
        if (-not $labAvailable) {
            return
        }
        $settings = @{}
        foreach ($line in Get-Content -Path "$keys/.env") {
            $key, $value = $line -split '=', 2
            $settings[$key] = $value
        }
        $secrets = @{
            RabbitMqUrl      = ConvertTo-SecureString -String "amqp://$($settings.RABBITMQ_USER):$($settings.RABBITMQ_PASS)@172.29.50.10:5672" -AsPlainText -Force
            InternalApiToken = ConvertTo-SecureString -String $settings.INTERNAL_API_TOKEN -AsPlainText -Force
        }
        # The policy every server should have, as the config says it: keep only the last backup.
        $backupConfig = $config.Clone()
        $backupConfig.Backup = $config.Backup.Clone()
        $backupConfig.Backup.KeepLast = 1
        $backupConfig.Backup.KeepDays = 0
        Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith { $backupConfig }
        $null = Connect-NexusInfra -Token $token

        # A healthy node for the server (another test file may have removed it), then the server on it.
        $labHost = @(Import-NexusInventory -Path "$keys/inventory.lab.json")[0]
        $installed = $labHost | Install-NexusNode -Confirm:$false @secrets
        $created = & $newServer -Node $labHost.Name -Name 'backup-it' -Token $token
        $server = @(Get-NexusServer -Name 'backup-it')

        # Three backups, one after the other: two more than the configured policy keeps.
        $made = @(1..3 | ForEach-Object { $server | Backup-NexusFleet -Confirm:$false })
        $listed = @($server | Get-NexusBackup)
        $before = @($server | Test-NexusBackupRetention)
        $set = @($server | Set-NexusBackupRetention -Confirm:$false)
        $afterSet = @($server | Get-NexusBackup)
        $secondSet = @($server | Set-NexusBackupRetention -Confirm:$false)
        $after = @($server | Test-NexusBackupRetention)
    }

    AfterAll {
        if ($labAvailable) {
            & $newServer -Node 'node-lab1' -Name 'backup-it' -Token $token -Remove
        }
    }

    BeforeEach {
        if (-not $labAvailable) {
            Set-ItResult -Skipped -Because 'the node lab is not running (./lab/node-lab/Start-NodeLab.ps1)'
        }
    }

    It 'has a running server on a healthy node to back up' {
        $installed.Success | Should -BeTrue -Because $installed.Error
        $created.Status | Should -Be 'running'
        $server | Should -HaveCount 1
        $server[0].Node | Should -Be $labHost.Name
    }

    It 'Backup-NexusFleet makes a real backup each time, with a size, and nothing expires yet' {
        $made | Should -HaveCount 3
        foreach ($result in $made) {
            $result.Success | Should -BeTrue -Because $result.Error
            $result.Backup | Should -Match '^backup-'
            $result.SizeBytes | Should -BeGreaterThan 0
            $result.Expired | Should -Be 0
        }
    }

    It 'Get-NexusBackup lists the backups that were made, on the server and node they belong to' {
        $listed | Should -HaveCount 3
        @($listed.Name | Sort-Object) | Should -Be @($made.Backup | Sort-Object)
        $listed[0].Server | Should -Be 'backup-it'
        $listed[0].Node | Should -Be $labHost.Name
        $listed[0].Path | Should -Be '/var/lib/registry'
    }

    It 'Test-NexusBackupRetention reports that the server keeps everything while the config says the last 1' {
        $before | Should -HaveCount 1
        $before[0].Error | Should -BeNullOrEmpty
        $before[0].Ok | Should -BeFalse
        $before[0].Policy | Should -Be 'keep every backup'
        $before[0].Expired | Should -Be 2
        ($before[0].Problem -join ' ') | Should -Match 'configured one is'
    }

    It 'Set-NexusBackupRetention sets the policy, and NexusInfra removes the two old backups' {
        $set | Should -HaveCount 1
        $set[0].Success | Should -BeTrue -Because $set[0].Error
        $set[0].Changed | Should -BeTrue
        $set[0].Removed | Should -Be 2
        $afterSet | Should -HaveCount 1
        $newest = $listed | Sort-Object -Property CreatedAt -Descending | Select-Object -First 1
        $afterSet[0].Name | Should -Be $newest.Name
    }

    It 'a second Set-NexusBackupRetention changes nothing, and the server is in order' {
        $secondSet[0].Success | Should -BeTrue
        $secondSet[0].Changed | Should -BeFalse
        $secondSet[0].Removed | Should -Be 0
        $after[0].Ok | Should -BeTrue -Because ($after[0].Problem -join '; ')
    }
}
