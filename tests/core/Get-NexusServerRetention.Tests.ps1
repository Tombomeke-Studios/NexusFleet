# The retention check of one server, against the fake backup platform: srv-1 has two backups, 1 and 40 days old,
# and no policy of its own.
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks and mocks; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force -PassThru
    . (Join-Path -Path $PSScriptRoot -ChildPath 'FakeFleet.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath '../public/FakeBackupPlatform.ps1')
    $config = & $module { Get-NexusConfig }
    $session = Get-FakeSession

    $check = {
        param([int]$KeepLast, [int]$KeepDays)
        & $module {
            param($Server, $KeepLast, $KeepDays, $Session, $Config)
            Get-NexusServerRetention -Server $Server -KeepLast $KeepLast -KeepDays $KeepDays -Session $Session -Config $Config -Now ([datetime]::UtcNow)
        } $platform.Servers[0] $KeepLast $KeepDays $session $config
    }
}

AfterAll {
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'Get-NexusServerRetention' {
    BeforeEach {
        $platform = Get-FakeBackupPlatform
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusPlatformOperation -MockWith {
            Invoke-FakeBackupOperation -Platform $platform -Name $Name -Context $Context
        }
    }

    It 'describes the server, its policy and its backups' {
        $status = & $check -KeepLast 0 -KeepDays 0

        $status.PSObject.TypeNames | Should -Contain 'NexusFleet.RetentionStatus'
        $status.Server | Should -Be 'web'
        $status.ServerId | Should -Be 'srv-1'
        $status.Node | Should -Be 'node-a'
        $status.Policy | Should -Be 'keep every backup'
        $status.KeepLast | Should -Be 0
        $status.KeepDays | Should -Be 0
        $status.Backups | Should -Be 2
        $status.Newest | Should -BeGreaterThan ([datetime]::UtcNow.AddDays(-2))
        $platform.Calls | Should -Be @('GetBackupRetention srv-1', 'GetBackups srv-1')
    }

    It 'is Ok without a configured policy when nothing is beyond the server''s own' {
        $status = & $check -KeepLast 0 -KeepDays 0

        $status.Ok | Should -BeTrue
        $status.Wanted | Should -BeNullOrEmpty
        $status.Expired | Should -Be 0
        $status.Problem | Should -BeNullOrEmpty
    }

    It 'reports a policy that differs from the configured one, and the backups it would remove' {
        $status = & $check -KeepLast 0 -KeepDays 30

        $status.Ok | Should -BeFalse
        $status.Wanted | Should -Be 'keep 30 days'
        $status.Expired | Should -Be 1
        $status.ExpiredBackup.Id | Should -Be 'srv-1-bk40'
        $status.Problem | Should -Contain "its policy is 'keep every backup', the configured one is 'keep 30 days'"
        $status.Problem | Should -Contain '1 backup(s) beyond the configured policy: Set-NexusBackupRetention lets NexusInfra remove them'
    }

    It 'is Ok when the server has the configured policy and nothing is beyond it' {
        $platform.Retention['srv-1'] = @{ KeepLast = 5; KeepDays = 0 }

        $status = & $check -KeepLast 5 -KeepDays 0

        $status.Ok | Should -BeTrue
        $status.Problem | Should -BeNullOrEmpty
    }

    It 'reports backups beyond the server''s own policy that the platform has not removed yet' {
        $platform.Retention['srv-1'] = @{ KeepLast = 1; KeepDays = 0 }

        $status = & $check -KeepLast 0 -KeepDays 0

        $status.Ok | Should -BeFalse
        $status.Expired | Should -Be 1
        $status.Problem | Should -Match '^1 backup\(s\) beyond its policy that NexusInfra has not removed yet'
    }

    It 'never throws: a server that cannot be read gets its error' {
        $platform.Fail['srv-1'] = 'NexusInfra API GET failed 404: not found.'

        $status = & $check -KeepLast 7 -KeepDays 0

        $status.Ok | Should -BeFalse
        $status.Error | Should -Be 'NexusInfra API GET failed 404: not found.'
        $status.Backups | Should -BeNullOrEmpty
    }
}
