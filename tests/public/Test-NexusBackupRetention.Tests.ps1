# Test-NexusBackupRetention against the fake backup platform (FakeBackupPlatform.ps1): three servers, each with a
# backup of 1 and of 40 days old and no policy of its own. The per-server check is tested in
# tests/core/Get-NexusServerRetention.Tests.ps1.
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

Describe 'Test-NexusBackupRetention' {
    BeforeEach {
        & $connect
        $config = & $module { Get-NexusConfig }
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

        { Test-NexusBackupRetention } | Should -Throw -ErrorId 'NexusFleet.NotConnected*'
    }

    It 'checks every server, also a stopped one, against the configured policy' {
        $config.Backup.KeepDays = 30

        $results = @(Test-NexusBackupRetention)

        $results | Should -HaveCount 3
        $results[0].PSObject.TypeNames | Should -Contain 'NexusFleet.RetentionStatus'
        $results.ServerId | Should -Be @('srv-1', 'srv-2', 'srv-3')
        $results.Ok | Should -Not -Contain $true
        $results.Expired | Should -Be @(1, 1, 1)
        $results[0].Wanted | Should -Be 'keep 30 days'
    }

    It 'takes the policy from -KeepLast and -KeepDays over the config' {
        $config.Backup.KeepDays = 30

        $results = @(Test-NexusBackupRetention -KeepLast 5 -KeepDays 0)

        $results[0].Wanted | Should -Be 'keep the last 5'
        $results[0].Expired | Should -Be 0
    }

    It 'checks the servers of the pipeline, and changes nothing' {
        $results = @($platform.Servers[0] | Test-NexusBackupRetention -KeepLast 1)

        $results.ServerId | Should -Be @('srv-1')
        @($platform.Calls | Where-Object { $_ -notlike 'Get*' }) | Should -HaveCount 0
        $platform.Backups['srv-1'] | Should -HaveCount 2
    }

    It 'gives a server that cannot be read its own result, and checks the others' {
        $platform.Fail['srv-2'] = 'node gone'

        $results = @(Test-NexusBackupRetention)

        $results.Ok | Should -Be @($true, $false, $true)
        $results[1].Error | Should -Be 'node gone'
    }

    It 'logs the result' {
        $config.Backup.KeepLast = 1

        $null = Test-NexusBackupRetention

        $log = Get-Content -Path (Join-Path -Path $runContext.LogDirectory -ChildPath 'run.log') -Raw
        $log | Should -Match "Retention check of 3 server\(s\) against 'keep the last 1'"
        $log | Should -Match "web \(srv-1\): its policy is 'keep every backup'"
        $log | Should -Match 'Retention check done: 0 of 3 server\(s\) in order'
    }
}
