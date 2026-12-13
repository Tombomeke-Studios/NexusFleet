[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll are used in It blocks; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/Get-NexusExpiredBackup.ps1')
    $now = [datetime]::new(2026, 12, 13, 12, 0, 0, [System.DateTimeKind]::Utc)

    # Five backups, one a day: b1 is today, b5 four days old. Given out of order on purpose.
    $backups = foreach ($day in 3, 1, 5, 2, 4) {
        [pscustomobject]@{ Id = "b$day"; CreatedAt = $now.AddDays(1 - $day) }
    }
}

Describe 'Get-NexusExpiredBackup' {
    It 'gives nothing without a policy' {
        @(Get-NexusExpiredBackup -Backup $backups -KeepLast 0 -KeepDays 0 -Now $now) | Should -HaveCount 0
    }

    It 'keeps the newest KeepLast and gives the rest, newest first' {
        $expired = @(Get-NexusExpiredBackup -Backup $backups -KeepLast 2 -KeepDays 0 -Now $now)

        $expired.Id | Should -Be @('b3', 'b4', 'b5')
    }

    It 'gives the backups older than KeepDays' {
        $expired = @(Get-NexusExpiredBackup -Backup $backups -KeepLast 0 -KeepDays 2 -Now $now)

        $expired.Id | Should -Be @('b4', 'b5')
    }

    It 'gives a backup that breaks either limit' {
        $expired = @(Get-NexusExpiredBackup -Backup $backups -KeepLast 4 -KeepDays 2 -Now $now)

        $expired.Id | Should -Be @('b4', 'b5')
    }

    It 'never gives the newest backup, however old (as NexusInfra)' {
        $old = @([pscustomobject]@{ Id = 'only'; CreatedAt = $now.AddDays(-400) })

        @(Get-NexusExpiredBackup -Backup $old -KeepLast 0 -KeepDays 30 -Now $now) | Should -HaveCount 0
    }

    It 'gives nothing for a server without backups' {
        @(Get-NexusExpiredBackup -Backup @() -KeepLast 1 -KeepDays 1 -Now $now) | Should -HaveCount 0
    }
}
