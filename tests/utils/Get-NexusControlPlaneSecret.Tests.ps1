# Reading the agent's secrets from NexusInfra's own .env (K23): a file on this computer, and one on the control plane
# over ssh (Invoke-NexusHostCommand mocked: unit tests never use ssh).
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll are used in It blocks and mocks; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force -PassThru
    $envText = "JWT_SECRET=jwt`nRABBITMQ_USER=nexusinfra`nRABBITMQ_PASS=p@ss:w0rd`nINTERNAL_API_TOKEN=internal-123`n"
    $config = @{
        Broker       = @{ Host = 'panel.test'; Port = 5672 }
        Ssh          = @{ ConnectTimeoutSeconds = 5; KnownHostsFile = ''; ServerAliveIntervalSeconds = 0; ServerAliveCountMax = 4 }
        ControlPlane = @{ EnvFile = ''; Host = ''; User = ''; Port = 22; KeyFile = '' }
    }

    function Read-Plain {
        param([securestring]$Value)
        [System.Net.NetworkCredential]::new('', $Value).Password
    }
}

AfterAll {
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'Get-NexusControlPlaneSecret' {
    It 'reads a .env on this computer and builds the broker URL as the nodes reach the broker' {
        $file = Join-Path -Path $TestDrive -ChildPath '.env'
        Set-Content -Path $file -Value $envText
        $place = @{ EnvFile = $file; Host = ''; User = ''; Port = 22; KeyFile = '' }

        $secrets = & $module { param($Config, $Place) Get-NexusControlPlaneSecret -Config $Config -ControlPlane $Place } $config $place

        Read-Plain $secrets.RabbitMqUrl | Should -Be 'amqp://nexusinfra:p%40ss%3Aw0rd@panel.test:5672'
        Read-Plain $secrets.InternalApiToken | Should -Be 'internal-123'
    }

    It 'takes BROKER_PORT from the .env when it is there' {
        $file = Join-Path -Path $TestDrive -ChildPath 'port.env'
        Set-Content -Path $file -Value ($envText + "BROKER_PORT=5673`n")
        $place = @{ EnvFile = $file; Host = ''; User = ''; Port = 22; KeyFile = '' }

        $secrets = & $module { param($Config, $Place) Get-NexusControlPlaneSecret -Config $Config -ControlPlane $Place } $config $place

        Read-Plain $secrets.RabbitMqUrl | Should -BeLike '*@panel.test:5673'
    }

    It 'with Broker.Tls builds amqps:// on the config''s port: BROKER_PORT is the plain port (K35)' {
        $file = Join-Path -Path $TestDrive -ChildPath 'tls.env'
        Set-Content -Path $file -Value ($envText + "BROKER_PORT=5673`n")
        $place = @{ EnvFile = $file; Host = ''; User = ''; Port = 22; KeyFile = '' }
        $tlsConfig = @{ Broker = @{ Host = 'panel.test'; Port = 5671; Tls = $true }; Ssh = $config.Ssh; ControlPlane = $config.ControlPlane }

        $secrets = & $module { param($Config, $Place) Get-NexusControlPlaneSecret -Config $Config -ControlPlane $Place } $tlsConfig $place

        Read-Plain $secrets.RabbitMqUrl | Should -Be 'amqps://nexusinfra:p%40ss%3Aw0rd@panel.test:5671'
    }

    It 'reads a .env on the control plane over ssh, with cat and else sudo -n cat, the path quoted' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith {
            [pscustomobject]@{ PSTypeName = 'NexusFleet.CommandResult'; HostName = $HostName; ExitCode = 0; StdOut = $envText; StdErr = ''; Succeeded = $true; TransportFailed = $false }
        }
        $place = @{ EnvFile = '/home/admin/nexus infra/.env'; Host = 'panel.test'; User = 'admin'; Port = 2222; KeyFile = '' }

        $secrets = & $module { param($Config, $Place) Get-NexusControlPlaneSecret -Config $Config -ControlPlane $Place } $config $place

        Read-Plain $secrets.InternalApiToken | Should -Be 'internal-123'
        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -Times 1 -Exactly -ParameterFilter {
            $HostName -eq 'panel.test' -and $UserName -eq 'admin' -and $Port -eq 2222 -and
            $Command -eq "cat -- '/home/admin/nexus infra/.env' 2>/dev/null || sudo -n cat -- '/home/admin/nexus infra/.env'"
        }
    }

    It 'says what to check when the control plane cannot be reached over ssh' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith {
            [pscustomobject]@{ PSTypeName = 'NexusFleet.CommandResult'; HostName = $HostName; ExitCode = 255; StdOut = ''; StdErr = 'refused'; Succeeded = $false; TransportFailed = $true }
        }
        $place = @{ EnvFile = '/srv/.env'; Host = 'panel.test'; User = 'admin'; Port = 22; KeyFile = '' }

        { & $module { param($Config, $Place) Get-NexusControlPlaneSecret -Config $Config -ControlPlane $Place } $config $place } |
            Should -Throw -ErrorId 'NexusFleet.EnvFileUnreadable*' -ExpectedMessage '*Fix: check that this computer reaches panel.test over ssh as admin*'
    }

    It 'says to check the path when a file on this computer is not there' {
        $place = @{ EnvFile = (Join-Path -Path $TestDrive -ChildPath 'missing.env'); Host = ''; User = ''; Port = 22; KeyFile = '' }

        { & $module { param($Config, $Place) Get-NexusControlPlaneSecret -Config $Config -ControlPlane $Place } $config $place } |
            Should -Throw -ErrorId 'NexusFleet.EnvFileUnreadable*' -ExpectedMessage '*Fix: check the path*'
    }

    It 'names every value the .env is missing' {
        $file = Join-Path -Path $TestDrive -ChildPath 'old.env'
        Set-Content -Path $file -Value "JWT_SECRET=jwt`nINTERNAL_API_TOKEN=internal-123`n"
        $place = @{ EnvFile = $file; Host = ''; User = ''; Port = 22; KeyFile = '' }

        { & $module { param($Config, $Place) Get-NexusControlPlaneSecret -Config $Config -ControlPlane $Place } $config $place } |
            Should -Throw -ErrorId 'NexusFleet.EnvFileIncomplete*' -ExpectedMessage '*RABBITMQ_USER, RABBITMQ_PASS*Fix:*'
    }

    It 'says where to set the place when none is set' {
        { & $module { param($Config) Get-NexusControlPlaneSecret -Config $Config } $config } |
            Should -Throw -ErrorId 'NexusFleet.EnvFileNotSet*' -ExpectedMessage '*ControlPlane.EnvFile*'
    }
}
