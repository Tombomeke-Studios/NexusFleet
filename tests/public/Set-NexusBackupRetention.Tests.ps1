# Set-NexusBackupRetention against the fake backup platform (FakeBackupPlatform.ps1): three servers, each with a
# backup of 1 and of 40 days old and no policy of its own. The fake removes what the new policy no longer keeps, as
# NexusInfra does.
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks and mocks; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force -PassThru
    . (Join-Path -Path $PSScriptRoot -ChildPath '../core/FakeFleet.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath 'FakeBackupPlatform.ps1')

    $connect = { & $module { param($Session) $script:NexusSession = $Session } (Get-FakeSession) }
    $disconnect = { & $module { $script:NexusSession = $null } }
}

AfterAll {
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'Set-NexusBackupRetention' {
    BeforeEach {
        & $connect
        $config = & $module { Get-NexusConfig }
        $config.Backup.KeepDays = 30
        $platform = Get-FakeBackupPlatform
        $runContext = & $module { param($Root) Initialize-NexusRunContext -LogRoot $Root } $TestDrive
        Mock -ModuleName NexusFleet -CommandName Initialize-NexusRunContext -MockWith { $runContext }
        Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith { $config }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusPlatformOperation -MockWith {
            Invoke-FakeBackupOperation -Platform $platform -Name $Name -Context $Context
        }
    }

    It 'needs Connect-NexusInfra first' {
        & $disconnect

        { Set-NexusBackupRetention -Confirm:$false } | Should -Throw -ErrorId 'NexusFleet.NotConnected*'
    }

    It 'refuses to run without a policy, before anything is asked' {
        $config.Backup.KeepDays = 0

        { Set-NexusBackupRetention -Confirm:$false } | Should -Throw -ErrorId 'NexusFleet.BackupRetentionNotSet*'
        $platform.Calls | Should -HaveCount 0
    }

    It 'sets the configured policy on every server and reports what the platform removed' {
        $results = @(Set-NexusBackupRetention -Confirm:$false)

        $results | Should -HaveCount 3
        $results[0].PSObject.TypeNames | Should -Contain 'NexusFleet.RetentionResult'
        $results.Success | Should -Not -Contain $false
        $results.Changed | Should -Not -Contain $false
        $results.Removed | Should -Be @(1, 1, 1)
        $results[0].Policy | Should -Be 'keep 30 days'
        $platform.Retention['srv-1'].KeepDays | Should -Be 30
        $platform.Backups['srv-1'] | Should -HaveCount 1
    }

    It 'changes nothing on a second run' {
        $null = Set-NexusBackupRetention -Confirm:$false
        $platform.Calls.Clear()

        $results = @(Set-NexusBackupRetention -Confirm:$false)

        $results.Changed | Should -Not -Contain $true
        $results.Success | Should -Not -Contain $false
        @($platform.Calls | Where-Object { $_ -like 'SetBackupRetention*' }) | Should -HaveCount 0
    }

    It 'takes -KeepLast and -KeepDays over the config' {
        $results = @(Set-NexusBackupRetention -KeepLast 5 -KeepDays 0 -Node node-a -Confirm:$false)

        $results.ServerId | Should -Be @('srv-1')
        $results[0].Policy | Should -Be 'keep the last 5'
        $platform.Retention['srv-1'].KeepLast | Should -Be 5
        $platform.Retention['srv-1'].KeepDays | Should -Be 0
    }

    It 'asks the platform again for a server that has the policy but kept backups beyond it' {
        $platform.Retention['srv-1'] = @{ KeepLast = 0; KeepDays = 30 }

        $results = @($platform.Servers[0] | Set-NexusBackupRetention -Confirm:$false)

        $results[0].Changed | Should -BeTrue
        $results[0].Removed | Should -Be 1
    }

    It 'with -WhatIf changes nothing and says how many backups would go' {
        $results = @(Set-NexusBackupRetention -WhatIf)

        $results.PlanOnly | Should -Not -Contain $false
        $results.Removed | Should -Be @(1, 1, 1)
        @($platform.Calls | Where-Object { $_ -like 'SetBackupRetention*' }) | Should -HaveCount 0
        $platform.Backups['srv-1'] | Should -HaveCount 2
    }

    It 'gives a failing server its own result and still sets the others' {
        $platform.Fail['srv-2'] = 'node gone'

        $results = @(Set-NexusBackupRetention -Confirm:$false)

        $results.Success | Should -Be @($true, $false, $true)
        $results[1].Error | Should -Be 'node gone'
        $platform.Retention['srv-3'].KeepDays | Should -Be 30
    }

    It 'gives a server whose policy cannot be set its own result' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusPlatformOperation -ParameterFilter { $Name -eq 'SetBackupRetention' } -MockWith { throw 'refused' }

        $results = @(Set-NexusBackupRetention -Node node-a -Confirm:$false)

        $results[0].Success | Should -BeFalse
        $results[0].Changed | Should -BeFalse
        $results[0].Error | Should -Be 'refused'
    }

    It 'logs every change and the total' {
        $null = Set-NexusBackupRetention -Confirm:$false

        $log = Get-Content -Path (Join-Path -Path $runContext.LogDirectory -ChildPath 'run.log') -Raw
        $log | Should -Match "Retention 'keep 30 days' for 3 server\(s\)"
        $log | Should -Match "Set 'keep 30 days' on web \(srv-1\): 1 backup\(s\) removed"
        $log | Should -Match 'Retention done: 3 changed, 0 failed, of 3 server\(s\)'
    }
}
