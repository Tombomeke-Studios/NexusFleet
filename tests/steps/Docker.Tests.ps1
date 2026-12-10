[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks and mocks; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force -PassThru
    . (Join-Path -Path $PSScriptRoot -ChildPath 'TestStepContext.ps1')
    $step = & $module { Get-NexusStep } | Where-Object Name -EQ 'Docker'
}

AfterAll {
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'Step Docker' {
    BeforeEach {
        $context = Get-TestStepContext -Module $module
    }

    It 'runs first (Order 10)' {
        $step.Order | Should -Be 10
    }

    Context 'Test' {
        It 'is in order when docker exists and the daemon answers with sudo' {
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Get-TestCommandResult -ExitCode 0 }

            & $step.Test $context | Should -BeTrue
            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -Times 1 -Exactly -ParameterFilter {
                $Command -match 'command -v docker' -and $Command -match 'sudo -n docker info'
            }
        }

        It 'is not in order when the check fails' {
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Get-TestCommandResult -ExitCode 1 }

            & $step.Test $context | Should -BeFalse
        }

        It 'throws when the host cannot be reached (nothing is known then)' {
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Get-TestCommandResult -ExitCode 255 -StdErr 'Connection timed out' }

            { & $step.Test $context } | Should -Throw '*ssh to node-web01 (10.0.0.5) failed*'
        }
    }

    Context 'Apply' {
        It 'remembers that this run installs Docker when the host has no docker command' {
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -ParameterFilter { $Command -eq 'command -v docker >/dev/null 2>&1' } -MockWith { Get-TestCommandResult -ExitCode 1 }
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Get-TestCommandResult -ExitCode 0 }

            & $step.Apply $context

            $context.State.DockerInstalledByRun | Should -BeTrue
        }

        It 'only starts Docker that is installed but stopped (Docker CE too), and remembers it was there before (#249)' {
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Get-TestCommandResult -ExitCode 0 }
            $context.RunContext = & $module { param($Root) Initialize-NexusRunContext -LogRoot $Root } $TestDrive

            & $step.Apply $context

            $context.State.DockerInstalledByRun | Should -BeFalse
            # The install script itself guards apt: it runs only without a docker command on the host.
            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -ParameterFilter {
                $Command -match '(?s)if ! command -v docker >/dev/null 2>&1; then\s+sudo -n env DEBIAN_FRONTEND=noninteractive apt-get.*install -y -q .*\nfi\n'
            }
            $log = (Get-Content -Path (Join-Path -Path $context.RunContext.LogDirectory -ChildPath 'node-web01.log')) -join "`n"
            $log | Should -Match 'step=Docker Docker is installed but its daemon does not answer: starting it, nothing is installed'
        }

        It 'installs the configured package without questions, waits for the apt lock, and starts the daemon' {
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Get-TestCommandResult -ExitCode 0 }

            & $step.Apply $context

            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -Times 1 -Exactly -ParameterFilter {
                $Command -match "install -y -q 'docker\.io'" -and $Command -match 'DEBIAN_FRONTEND=noninteractive' -and
                $Command -match 'DPkg::Lock::Timeout=300' -and $Command -match 'systemctl enable --now docker' -and $Command -match '^set -e'
            }
        }

        It 'logs before apt runs that it may wait for the apt lock' {
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -ParameterFilter { $Command -eq 'command -v docker >/dev/null 2>&1' } -MockWith { Get-TestCommandResult -ExitCode 1 }
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Get-TestCommandResult -ExitCode 0 }
            $context.RunContext = & $module { param($Root) Initialize-NexusRunContext -LogRoot $Root } $TestDrive

            & $step.Apply $context

            $log = (Get-Content -Path (Join-Path -Path $context.RunContext.LogDirectory -ChildPath 'node-web01.log')) -join "`n"
            $log | Should -Match "step=Docker installing docker\.io with apt; waits up to 300 s .*holds the lock"
        }

        It 'starts the daemon directly on a host without systemd (a container, WSL)' {
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Get-TestCommandResult -ExitCode 0 }

            & $step.Apply $context

            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -ParameterFilter {
                $Command -match 'if \[ -d /run/systemd/system \]' -and $Command -match "nohup dockerd"
            }
        }

        It 'fails with apt''s reason when the installation fails' {
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Get-TestCommandResult -ExitCode 100 -StdErr 'E: Unable to locate package docker.io' }

            { & $step.Apply $context } | Should -Throw '*Could not install Docker on node-web01 (10.0.0.5) (exit 100): E: Unable to locate package docker.io*'
        }
    }

    Context 'Rollback' {
        It 'removes the package this run installed' {
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Get-TestCommandResult -ExitCode 0 }
            $context.State.DockerInstalledByRun = $true

            & $step.Rollback $context

            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -Times 1 -Exactly -ParameterFilter { $Command -match "apt-get remove -y -q 'docker\.io'" }
        }

        It 'leaves Docker that was there before alone, with every container on it, and logs that (#249)' {
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Get-TestCommandResult -ExitCode 0 }
            $context.State.DockerInstalledByRun = $false
            $context.RunContext = & $module { param($Root) Initialize-NexusRunContext -LogRoot $Root } $TestDrive

            & $step.Rollback $context

            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -Times 0 -Exactly
            (Get-Content -Path (Join-Path -Path $context.RunContext.LogDirectory -ChildPath 'node-web01.log')) -join "`n" |
                Should -Match 'Docker was installed before this run: it is left as it is'
        }
    }
}
