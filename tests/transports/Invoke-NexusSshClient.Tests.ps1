[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks and mocks; the analyzer does not look across script blocks.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Test data: a fake password, never a real one.')]
param()

BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/transports/New-NexusAskPassFile.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/transports/Invoke-NexusSshClient.ps1')
}

# The plain call to ssh is covered by the integration test against the lab container; here only what -AskPass does
# around it. A mock of ssh can read the environment it runs in.
Describe 'Invoke-NexusSshClient -AskPass' {
    BeforeEach {
        $seen = @{}
        $password = ConvertTo-SecureString -String 'hunter2-fake' -AsPlainText -Force
        $env:SSH_ASKPASS = $null
        $env:SSH_ASKPASS_REQUIRE = $null
        $env:NEXUSFLEET_SSH_PASSWORD = $null
    }

    It 'sets the askpass variables only while ssh runs, with a program that exists' {
        Mock -CommandName ssh -MockWith {
            $seen.AskPass = $env:SSH_ASKPASS
            $seen.Require = $env:SSH_ASKPASS_REQUIRE
            $seen.Password = $env:NEXUSFLEET_SSH_PASSWORD
            $seen.Exists = Test-Path -LiteralPath $env:SSH_ASKPASS
        }

        $null = Invoke-NexusSshClient -ArgumentList 'fleet@10.0.0.5', 'true' -AskPass $password

        $seen.Require | Should -Be 'force'
        $seen.Password | Should -Be 'hunter2-fake'
        $seen.Exists | Should -BeTrue
        $env:SSH_ASKPASS | Should -BeNullOrEmpty
        $env:NEXUSFLEET_SSH_PASSWORD | Should -BeNullOrEmpty
        Test-Path -LiteralPath $seen.AskPass | Should -BeFalse
    }

    It 'puts back an SSH_ASKPASS that was set before' {
        $env:SSH_ASKPASS = '/usr/bin/ssh-askpass'
        try {
            Mock -CommandName ssh -MockWith { }

            $null = Invoke-NexusSshClient -ArgumentList 'fleet@10.0.0.5', 'true' -AskPass $password

            $env:SSH_ASKPASS | Should -Be '/usr/bin/ssh-askpass'
        }
        finally {
            $env:SSH_ASKPASS = $null
        }
    }

    It 'cleans up also when ssh fails' {
        Mock -CommandName ssh -MockWith { $seen.AskPass = $env:SSH_ASKPASS; throw 'ssh broke' }

        { Invoke-NexusSshClient -ArgumentList 'fleet@10.0.0.5', 'true' -AskPass $password } | Should -Throw
        $env:NEXUSFLEET_SSH_PASSWORD | Should -BeNullOrEmpty
        Test-Path -LiteralPath $seen.AskPass | Should -BeFalse
    }

    It 'sets nothing without -AskPass' {
        Mock -CommandName ssh -MockWith { $seen.AskPass = $env:SSH_ASKPASS }

        $null = Invoke-NexusSshClient -ArgumentList 'fleet@10.0.0.5', 'true'

        $seen.AskPass | Should -BeNullOrEmpty
    }
}
