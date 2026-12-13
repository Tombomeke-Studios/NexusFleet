# Integration test: the backup cmdlets against the NexusInfra of the node lab (./lab/node-lab/Start-NodeLab.ps1).
# The lab runs no servers, so this proves the routes, the token and the error handling against a real NexusInfra:
#   - without servers every cmdlet does nothing and fails nothing;
#   - a server NexusInfra does not know gets its own failed result (404) from each cmdlet.
# A real backup of a running server is checked on the lab VMs (TODO.md, feature/backups).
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
