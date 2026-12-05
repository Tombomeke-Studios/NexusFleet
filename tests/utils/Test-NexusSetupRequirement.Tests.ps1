BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/Test-NexusSetupRequirement.ps1')
}

Describe 'Test-NexusSetupRequirement' {
    It 'passes PowerShell 7.6 and an ssh client that exists' {
        # pwsh itself is an application that exists everywhere the tests run.
        $requirements = @(Test-NexusSetupRequirement -PowerShellVersion '7.6' -SshCommand 'pwsh')

        $requirements.Name | Should -Be @('PowerShell', 'ssh client')
        $requirements.Passed | Should -Be @($true, $true)
        $requirements[1].Detail | Should -Match '^ssh found: '
    }

    It 'fails an older PowerShell, with how to install a newer one' {
        $requirement = Test-NexusSetupRequirement -PowerShellVersion '7.4' -SshCommand 'pwsh' | Where-Object Name -EQ 'PowerShell'

        $requirement.Passed | Should -BeFalse
        $requirement.Detail | Should -Be 'PowerShell 7.4 (needed: 7.6 or later)'
        $requirement.Fix | Should -Match '^Fix: install PowerShell 7\.6 or later'
    }

    It 'fails a missing ssh client, with the way to install it on <System>' -ForEach @(
        @{ System = 'Windows'; OnWindows = $true; Expected = '*Add-WindowsCapability -Online -Name OpenSSH.Client*' }
        @{ System = 'Linux'; OnWindows = $false; Expected = '*sudo apt install openssh-client*' }
    ) {
        $requirement = Test-NexusSetupRequirement -SshCommand 'nexusfleet-no-such-ssh' -OnWindows $OnWindows | Where-Object Name -EQ 'ssh client'

        $requirement.Passed | Should -BeFalse
        $requirement.Detail | Should -Match 'no ssh client found'
        $requirement.Fix | Should -BeLike $Expected
    }

    It 'checks this session by default' {
        $requirement = Test-NexusSetupRequirement | Where-Object Name -EQ 'PowerShell'

        $requirement.Passed | Should -Be ([version]::new($PSVersionTable.PSVersion.Major, $PSVersionTable.PSVersion.Minor) -ge [version]'7.6')
    }
}
