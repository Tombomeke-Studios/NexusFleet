# Invoke-NexusBrokerCommand (K45): rabbitmqctl in the broker container, over ssh on the control plane. The transport is
# mocked: these tests check what is sent (where, the script, the password on stdin) and which error each answer gives.
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll are used in It blocks and mocks; the analyzer does not look across script blocks.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Test data: a fake password, never a real secret.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../../NexusFleet.psd1') -Force -PassThru
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../steps/TestStepContext.ps1')
    $config = & $module { Get-NexusConfig }
    $config.Broker.PerNodeUser = $true
    $config.ControlPlane.Host = 'cp.example.com'
    $config.ControlPlane.User = 'admin'
    $config.ControlPlane.Port = 2222
    $run = {
        param([string]$Script = 'rmq list_users', [securestring]$Secret)
        & $module {
            param($Config, $Script, $Secret)
            if ($Secret) {
                Invoke-NexusBrokerCommand -Config $Config -Purpose 'do something' -Script $Script -Secret $Secret
            }
            else {
                Invoke-NexusBrokerCommand -Config $Config -Purpose 'do something' -Script $Script
            }
        } $config $Script $Secret
    }
}

AfterAll {
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'Invoke-NexusBrokerCommand' {
    BeforeEach {
        $answer = @{ ExitCode = 0; StdErr = @() }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Get-TestCommandResult -ExitCode $answer.ExitCode -StdOut 'ok' -StdErr $answer.StdErr }
    }

    It 'logs in on the control plane with the ControlPlane settings' {
        $result = & $run

        $result.StdOut | Should -Be 'ok'
        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -Times 1 -Exactly -ParameterFilter {
            $HostName -eq 'cp.example.com' -and $Port -eq 2222 -and $UserName -eq 'admin'
        }
    }

    It 'runs rabbitmqctl in the broker container, with docker as this user or with sudo -n' {
        $null = & $run -Script 'rmq list_users --formatter json'

        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -ParameterFilter {
            $Command -match "c='nexusinfra-rabbitmq'" -and
            $Command -match "if docker ps >/dev/null 2>&1; then d='docker'" -and
            $Command -match "elif sudo -n docker ps >/dev/null 2>&1; then d='sudo -n docker'" -and
            $Command -match 'rmq\(\) \{ timeout 60 \$d exec "\$c" rabbitmqctl -q "\$@"; \}' -and
            $Command -match 'rmq list_users --formatter json$'
        }
    }

    It 'sends a password only on stdin, read into the shell variable password' {
        $secret = ConvertTo-SecureString -String 'n0t-on-the-command-line' -AsPlainText -Force

        $null = & $run -Script "printf '%s\n' `"`$password`" | rmq_in add_user 'nexusfleet-node1'" -Secret $secret

        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -ParameterFilter {
            $Secret.Count -eq 1 -and $Command -match 'IFS= read -r password' -and $Command -notmatch 'n0t-on-the-command-line'
        }
    }

    It 'passes one line of stdin into the container, and gives it to rabbitmqctl through a pipe that ends (rmq_in)' {
        $null = & $run

        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -ParameterFilter {
            $Command -match [regex]::Escape('rmq_in() { timeout 60 $d exec -i "$c" sh -c ''IFS= read -r p; printf "%s\n" "$p" | rabbitmqctl -q "$@"'' rmq_in "$@"; }')
        }
    }

    It 'reads no stdin without a password' {
        $null = & $run

        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -ParameterFilter {
            -not $Secret -and $Command -notmatch 'read -r password'
        }
    }

    It 'says how to reach the control plane when ssh fails (NexusFleet.ControlPlaneUnreachable)' {
        $answer.ExitCode = 255
        $answer.StdErr = @('ssh: connect to host cp.example.com port 2222: Connection refused')

        { & $run } | Should -Throw -ErrorId 'NexusFleet.ControlPlaneUnreachable,Invoke-NexusBrokerCommand' -ExpectedMessage '*Connection refused*Fix: check that this computer reaches cp.example.com over ssh as admin*'
    }

    It 'says how to let the user run docker (NexusFleet.ControlPlaneDockerDenied)' {
        $answer.ExitCode = 90

        { & $run } | Should -Throw -ErrorId 'NexusFleet.ControlPlaneDockerDenied,Invoke-NexusBrokerCommand' -ExpectedMessage '*Fix: add admin to the group docker there, or let it use sudo without a password*'
    }

    It 'says how to name the broker container (NexusFleet.BrokerContainerNotFound)' {
        $answer.ExitCode = 91

        { & $run } | Should -Throw -ErrorId 'NexusFleet.BrokerContainerNotFound,Invoke-NexusBrokerCommand' -ExpectedMessage '*no container nexusinfra-rabbitmq*Fix: set Broker.ContainerName*'
    }

    It 'passes on what rabbitmqctl said when it fails (NexusFleet.BrokerCommandFailed)' {
        $answer.ExitCode = 70
        $answer.StdErr = @('Error:', 'user_already_exists: nexusfleet-node1')

        { & $run } | Should -Throw -ErrorId 'NexusFleet.BrokerCommandFailed,Invoke-NexusBrokerCommand' -ExpectedMessage '*Could not do something*exit 70*user_already_exists*Fix:*'
    }
}
