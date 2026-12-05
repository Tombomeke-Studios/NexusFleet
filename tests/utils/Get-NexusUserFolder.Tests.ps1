[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeEach are used in AfterEach; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/Get-NexusUserFolder.ps1')
}

Describe 'Get-NexusUserFolder' {
    BeforeEach {
        $savedHome = $env:NEXUSFLEET_HOME
        $savedXdg = $env:XDG_CONFIG_HOME
    }
    AfterEach {
        $env:NEXUSFLEET_HOME = $savedHome
        $env:XDG_CONFIG_HOME = $savedXdg
    }

    It 'uses the folder NEXUSFLEET_HOME names' {
        $env:NEXUSFLEET_HOME = Join-Path -Path $TestDrive -ChildPath 'fleet-home'

        Get-NexusUserFolder | Should -Be (Join-Path -Path $TestDrive -ChildPath 'fleet-home')
    }

    It 'uses %APPDATA%\NexusFleet on Windows and the XDG config folder elsewhere' {
        $env:NEXUSFLEET_HOME = $null
        $env:XDG_CONFIG_HOME = Join-Path -Path $TestDrive -ChildPath 'xdg'

        $expected = if ($IsWindows) { Join-Path -Path $env:APPDATA -ChildPath 'NexusFleet' } else { Join-Path -Path $TestDrive -ChildPath 'xdg/nexusfleet' }
        Get-NexusUserFolder | Should -Be $expected
    }

    It 'uses ~/.config/nexusfleet on Linux and macOS when XDG_CONFIG_HOME is not set (Windows: still %APPDATA%)' {
        $env:NEXUSFLEET_HOME = $null
        $env:XDG_CONFIG_HOME = $null

        $expected = if ($IsWindows) { Join-Path -Path $env:APPDATA -ChildPath 'NexusFleet' } else { Join-Path -Path $HOME -ChildPath '.config/nexusfleet' }
        Get-NexusUserFolder | Should -Be $expected
    }

    It 'does not create the folder' {
        $env:NEXUSFLEET_HOME = Join-Path -Path $TestDrive -ChildPath 'not-made'

        $null = Get-NexusUserFolder

        Test-Path -Path (Join-Path -Path $TestDrive -ChildPath 'not-made') | Should -BeFalse
    }
}
