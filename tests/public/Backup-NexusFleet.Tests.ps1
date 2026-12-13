# Backup-NexusFleet against the fake backup platform (FakeBackupPlatform.ps1): srv-1 and srv-2 run, srv-3 is stopped.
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

Describe 'Backup-NexusFleet' {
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

        { Backup-NexusFleet -Confirm:$false } | Should -Throw -ErrorId 'NexusFleet.NotConnected*'
    }

    It 'without input backs up every running server, one result per server' {
        $results = @(Backup-NexusFleet -Confirm:$false)

        $platform.Calls | Should -Be @('GetServers', 'InvokeBackup srv-1', 'InvokeBackup srv-2')
        $results | Should -HaveCount 2
        $results[0].PSObject.TypeNames | Should -Contain 'NexusFleet.BackupResult'
        $results.ServerId | Should -Be @('srv-1', 'srv-2')
        $results[0].Server | Should -Be 'web'
        $results[0].Node | Should -Be 'node-a'
        $results[0].Success | Should -BeTrue
        $results[0].PlanOnly | Should -BeFalse
        $results[0].Backup | Should -Be 'backup-new'
        $results[0].SizeBytes | Should -Be 512
        $results[0].Expired | Should -Be 0
        $results[0].Error | Should -BeNullOrEmpty
    }

    It 'backs up only the running servers of one node with -Node' {
        $results = @(Backup-NexusFleet -Node node-b -Confirm:$false)

        $results.ServerId | Should -Be @('srv-2')
    }

    It 'takes the servers of Get-NexusServer from the pipeline, also a stopped one, which the platform refuses' {
        $results = @($platform.Servers | Backup-NexusFleet -Confirm:$false)

        $results.ServerId | Should -Be @('srv-1', 'srv-2', 'srv-3')
        $results.Success | Should -Be @($true, $true, $false)
        $results[2].Error | Should -Match 'deployment is not running'
    }

    It 'backs up nothing for an empty pipeline' {
        $results = @(@() | Backup-NexusFleet -Confirm:$false)

        $results | Should -HaveCount 0
        $platform.Calls | Should -HaveCount 0
    }

    It 'gives a failing server its own result and still backs up the others' {
        $platform.Fail['srv-1'] = 'NexusInfra API POST failed 502: the node did not answer.'

        $results = @(Backup-NexusFleet -Confirm:$false)

        $results.Success | Should -Be @($false, $true)
        $results[0].Error | Should -Be 'NexusInfra API POST failed 502: the node did not answer.'
        $platform.Calls | Should -Contain 'InvokeBackup srv-2'
    }

    It 'adds a hint to a time-out: the node may still finish the backup' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusPlatformOperation -ParameterFilter { $Name -eq 'InvokeBackup' } -MockWith {
            $timeout = [System.InvalidOperationException]::new('NexusInfra API POST failed: cannot reach the panel: The request was canceled due to the configured HttpClient.Timeout.')
            throw [System.Management.Automation.ErrorRecord]::new($timeout, 'NexusApi.Unreachable', 'ConnectionError', $null)
        }

        $results = @(Backup-NexusFleet -Confirm:$false)

        $results[0].Success | Should -BeFalse
        $results[0].Error | Should -Match 'HttpClient.Timeout'
        $results[0].Error | Should -Match 'may still finish it: check with Get-NexusBackup, or raise Backup.TimeoutSeconds'
    }

    It 'warns about a backup whose off-site copy failed, and still counts it as made' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusPlatformOperation -ParameterFilter { $Name -eq 'InvokeBackup' } -MockWith {
            [pscustomobject]@{ Id = 'bk'; Name = 'backup-x'; Path = '/data'; SizeBytes = 1; CreatedAt = [datetime]::UtcNow; Offsite = 'failed'; Expired = 1 }
        }

        $results = @(Backup-NexusFleet -Node node-a -Confirm:$false -WarningVariable warnings -WarningAction SilentlyContinue)

        $results[0].Success | Should -BeTrue
        $results[0].Offsite | Should -Be 'failed'
        $results[0].Expired | Should -Be 1
        $warnings | Should -HaveCount 1
        "$($warnings[0])" | Should -Match 'web.*was not copied off-site'
    }

    It 'with -WhatIf backs up nothing and returns the plan' {
        $results = @(Backup-NexusFleet -WhatIf)

        $platform.Calls | Should -Be @('GetServers')
        $results | Should -HaveCount 2
        $results.PlanOnly | Should -Not -Contain $false
        $results.Success | Should -Not -Contain $false
    }

    It 'logs every server and the total' {
        $platform.Fail['srv-2'] = 'node gone'

        $null = Backup-NexusFleet -Confirm:$false

        $log = Get-Content -Path (Join-Path -Path $runContext.LogDirectory -ChildPath 'run.log') -Raw
        $log | Should -Match 'Backup of 2 server\(s\)'
        $log | Should -Match 'Backed up web \(srv-1\): backup-new, 512 bytes'
        $log | Should -Match 'Backup of game \(srv-2\) failed: node gone'
        $log | Should -Match 'Backup done: 1 of 2 server\(s\) succeeded'
    }
}
