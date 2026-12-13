# Get-NexusBackup against the fake backup platform (FakeBackupPlatform.ps1): three servers, two backups each.
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks and mocks; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force -PassThru
    . (Join-Path -Path $PSScriptRoot -ChildPath '../core/FakeFleet.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath 'FakeBackupPlatform.ps1')
    $config = & $module { Get-NexusConfig }

    $connect = { & $module { param($Session) $script:NexusSession = $Session } (Get-FakeSession) }
    $disconnect = { & $module { $script:NexusSession = $null } }
}

AfterAll {
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'Get-NexusBackup' {
    BeforeEach {
        & $connect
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

        { Get-NexusBackup } | Should -Throw -ErrorId 'NexusFleet.NotConnected*'
    }

    It 'lists the backups of every server, each with its server and node' {
        $backups = @(Get-NexusBackup)

        $backups | Should -HaveCount 6
        $backups[0].PSObject.TypeNames | Should -Contain 'NexusFleet.Backup'
        $backups[0].Server | Should -Be 'web'
        $backups[0].ServerId | Should -Be 'srv-1'
        $backups[0].Node | Should -Be 'node-a'
        $backups[0].Name | Should -Be 'backup-1'
        $backups[0].SizeBytes | Should -Be 1024
        $backups[0].CreatedAt | Should -BeOfType [datetime]
        $platform.Calls | Should -Be @('GetServers', 'GetBackups srv-1', 'GetBackups srv-2', 'GetBackups srv-3')
    }

    It 'lists only the servers of one node with -Node' {
        $backups = @(Get-NexusBackup -Node node-a)

        @($backups.ServerId | Select-Object -Unique) | Should -Be @('srv-1')
    }

    It 'takes the servers of Get-NexusServer from the pipeline' {
        $backups = @($platform.Servers[1] | Get-NexusBackup)

        @($backups.ServerId | Select-Object -Unique) | Should -Be @('srv-2')
        $platform.Calls | Should -Not -Contain 'GetServers'
    }

    It 'lists nothing for an empty pipeline' {
        $backups = @(@() | Get-NexusBackup)

        $backups | Should -HaveCount 0
        $platform.Calls | Should -HaveCount 0
    }

    It 'reports a server whose backups cannot be read as an error, and still lists the others' {
        $platform.Fail['srv-2'] = 'NexusInfra API GET failed 403: forbidden.'

        $backups = @(Get-NexusBackup -ErrorVariable problems -ErrorAction SilentlyContinue)

        $backups | Should -HaveCount 4
        # The error variable also holds the errors the cmdlet caught; only its own error id counts here.
        $reported = @($problems | Where-Object { $_.FullyQualifiedErrorId -like 'NexusFleet.BackupListFailed*' })
        $reported | Should -HaveCount 1
        $reported[0].Exception.Message | Should -Be "The backups of server game (srv-2) could not be read: NexusInfra API GET failed 403: forbidden."
    }

    It 'stops when the servers cannot be listed' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusPlatformOperation -MockWith { throw 'NexusInfra is not reachable' }

        { Get-NexusBackup } | Should -Throw -ExpectedMessage 'NexusInfra is not reachable'
    }

    It 'logs how many backups were listed' {
        $null = Get-NexusBackup

        $log = Get-Content -Path (Join-Path -Path $runContext.LogDirectory -ChildPath 'run.log') -Raw
        $log | Should -Match 'Listed 6 backup\(s\) of 3 server\(s\)'
    }
}
