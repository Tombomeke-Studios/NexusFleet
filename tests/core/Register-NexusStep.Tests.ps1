Describe 'Register-NexusStep and Get-NexusStep' {
    BeforeEach {
        # Loading the file starts an empty registry, like loading the module does.
        . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/core/Register-NexusStep.ps1')
        . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/core/Get-NexusStep.ps1')
        . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/core/Register-NexusConnector.ps1')
        . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/core/Get-NexusConnector.ps1')
    }

    It 'returns the registered steps sorted by Order, whatever the registration order' {
        Register-NexusStep -Name 'Agent' -Order 20 -Test { $true } -Apply { }
        Register-NexusStep -Name 'Docker' -Order 10 -Test { $true } -Apply { }
        Register-NexusStep -Name 'Verify' -Order 40 -Test { $true } -Apply { }

        (Get-NexusStep).Name | Should -Be @('Docker', 'Agent', 'Verify')
    }

    It 'builds a NexusFleet.Step object' {
        Register-NexusStep -Name 'Docker' -Order 10 -Description 'Install Docker' -Test { $true } -Apply { } -Rollback { }

        $step = Get-NexusStep
        $step.PSObject.TypeNames | Should -Contain 'NexusFleet.Step'
        $step.Description | Should -Be 'Install Docker'
        $step.Test | Should -BeOfType [scriptblock]
    }

    It 'keeps Complete, and gives a step without it an empty one (nothing to tidy)' {
        Register-NexusStep -Name 'Agent' -Order 30 -Test { $true } -Apply { } -Complete { 'tidy' }
        Register-NexusStep -Name 'Verify' -Order 40 -Test { $true } -Apply { }

        $steps = Get-NexusStep
        (& $steps[0].Complete) | Should -Be 'tidy'
        $steps[1].Complete | Should -BeOfType [scriptblock]
    }

    It 'gives a step without Rollback an empty one (nothing to undo)' {
        Register-NexusStep -Name 'Verify' -Order 40 -Test { $true } -Apply { }

        (Get-NexusStep).Rollback | Should -BeOfType [scriptblock]
    }

    It 'refuses a second step with the same name' {
        Register-NexusStep -Name 'Docker' -Order 10 -Test { $true } -Apply { }

        { Register-NexusStep -Name 'Docker' -Order 11 -Test { $true } -Apply { } } | Should -Throw -ExpectedMessage "*'Docker'*already registered*"
    }

    It 'refuses a second step with the same Order, because the order would be ambiguous' {
        Register-NexusStep -Name 'Docker' -Order 10 -Test { $true } -Apply { }

        { Register-NexusStep -Name 'Other' -Order 10 -Test { $true } -Apply { } } | Should -Throw -ExpectedMessage "*Order 10*'Docker'*"
    }

    It 'refuses a step name with spaces or odd characters' {
        { Register-NexusStep -Name 'my step' -Order 10 -Test { $true } -Apply { } } | Should -Throw
    }

    Context 'steps of a platform (-Connector)' {
        BeforeEach {
            Register-NexusConnector -Name 'PlatformA'
            Register-NexusConnector -Name 'PlatformB'
            Register-NexusStep -Name 'Docker' -Order 10 -Test { $true } -Apply { }
            Register-NexusStep -Connector 'PlatformA' -Name 'Register' -Order 20 -Test { $true } -Apply { }
            Register-NexusStep -Connector 'PlatformA' -Name 'Agent' -Order 30 -Test { $true } -Apply { }
        }

        It 'lets two platforms each have a step with the same name and Order' {
            { Register-NexusStep -Connector 'PlatformB' -Name 'Register' -Order 20 -Test { $true } -Apply { } } | Should -Not -Throw
        }

        It 'returns the shared steps plus those of one platform, in Order' {
            Register-NexusStep -Connector 'PlatformB' -Name 'Agent' -Order 15 -Test { $true } -Apply { }

            (Get-NexusStep -Connector 'PlatformA').Name | Should -Be @('Docker', 'Register', 'Agent')
            (Get-NexusStep -Connector 'PlatformB').Name | Should -Be @('Docker', 'Agent')
        }

        It 'remembers the platform on the step' {
            (Get-NexusStep -Connector 'PlatformA' | Where-Object Name -EQ 'Agent').Connector | Should -Be 'PlatformA'
            (Get-NexusStep -Connector 'PlatformA' | Where-Object Name -EQ 'Docker').Connector | Should -Be ''
        }

        It 'refuses a platform step with the name or Order of a shared step, because they would run together' {
            { Register-NexusStep -Connector 'PlatformB' -Name 'Docker' -Order 11 -Test { $true } -Apply { } } | Should -Throw -ExpectedMessage "*'Docker'*already registered*"
            { Register-NexusStep -Connector 'PlatformB' -Name 'Other' -Order 10 -Test { $true } -Apply { } } | Should -Throw -ExpectedMessage "*Order 10*'Docker'*"
        }

        It 'refuses a shared step with the Order of any platform step' {
            { Register-NexusStep -Name 'Shared' -Order 30 -Test { $true } -Apply { } } | Should -Throw -ExpectedMessage "*Order 30*'Agent'*"
        }

        It 'stops with NexusFleet.UnknownPlatform for a platform no connector has' {
            { Get-NexusStep -Connector 'Nope' } | Should -Throw -ErrorId 'NexusFleet.UnknownPlatform*' -ExpectedMessage "*'Nope'*PlatformA, PlatformB*"
        }
    }
}
