[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks and mocks; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force -PassThru
    . (Join-Path -Path $PSScriptRoot -ChildPath '../core/FakeFleet.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath '../public/FakeBackupPlatform.ps1')
    $config = & $module { Get-NexusConfig }
    $session = Get-FakeSession

    $resolve = {
        param([hashtable]$Arguments)
        & $module { param($Arguments) Resolve-NexusServerList @Arguments } $Arguments
    }
}

AfterAll {
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'Resolve-NexusServerList' {
    BeforeEach {
        $platform = Get-FakeBackupPlatform
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusPlatformOperation -MockWith {
            Invoke-FakeBackupOperation -Platform $platform -Name $Name -Context $Context
        }
    }

    It 'gives the servers it was handed, and asks the platform nothing' {
        $given = @($platform.Servers[1])

        $servers = @(& $resolve @{ Server = $given; FromPipeline = $true; Session = $session; Config = $config })

        $servers.Id | Should -Be @('srv-2')
        $platform.Calls | Should -HaveCount 0
    }

    It 'gives nothing for an empty pipeline, instead of every server' {
        $servers = @(& $resolve @{ Server = @(); FromPipeline = $true; Session = $session; Config = $config })

        $servers | Should -HaveCount 0
        $platform.Calls | Should -HaveCount 0
    }

    It 'asks the platform for its servers when none were handed, with the filters' {
        $servers = @(& $resolve @{ Session = $session; Config = $config; Node = 'node-b'; Status = 'running' })

        $servers.Id | Should -Be @('srv-2')
        $platform.Calls | Should -Be @('GetServers')
    }

    It 'gives every server without filters' {
        $servers = @(& $resolve @{ Session = $session; Config = $config })

        $servers.Id | Should -Be @('srv-1', 'srv-2', 'srv-3')
    }
}
