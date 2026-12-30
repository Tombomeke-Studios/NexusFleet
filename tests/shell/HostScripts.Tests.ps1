# The scripts for a host, run for real in bash against a fake docker (LocalShell.ps1): what is left on the host after
# an installation, after a failure halfway, and after preparing a fresh machine.
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks and mocks; the analyzer does not look across script blocks.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Test data: fake passwords, never real ones.')]
param()

BeforeDiscovery {
    $steps = @(
        @{ Step = 'AgentContainer'; Connector = 'NexusInfra'; File = 'agent.env'; Container = 'nexusinfra-node-agent' }
        @{ Step = 'PortainerAgent'; Connector = 'Portainer'; File = 'portainer.env'; Container = 'portainer_agent' }
        @{ Step = 'AgentProxy'; Connector = 'NexusInfra'; File = 'Caddyfile'; Container = 'nexusfleet-agent-proxy' }
    )
}

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force -PassThru
    . (Join-Path -Path $PSScriptRoot -ChildPath '../steps/TestStepContext.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath 'LocalShell.ps1')
}

AfterAll {
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'Scripts for a host, run in bash' -Tag 'LocalShell' -Skip:(-not $IsLinux) {
    BeforeEach {
        $folder = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid())
        Initialize-LocalShell -Path $folder
        $config = Get-LocalConfig -Module $module -Path $folder
        $target = [pscustomobject]@{ PSTypeName = 'NexusFleet.Host'; Name = 'node-a'; Address = '10.0.0.5'; Port = 22; User = 'tom'; KeyFile = $null }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith {
            Invoke-LocalShellCommand -Path $folder -Command $Command -Secret $PesterBoundParameters.Secret
        }
    }

    Context 'the step <Step>' -ForEach $steps {
        BeforeEach {
            $item = & $module { param($Connector) Get-NexusStep -Connector $Connector } $Connector | Where-Object Name -EQ $Step
            $context = Get-TestStepContext -Module $module
            $context.Config = $config
            $config.Agent.Proxy.Enabled = $true
            $config.Agent.Proxy.AllowFrom = @('10.0.0.2')
            $context.Secrets.AgentSecret = ConvertTo-SecureString -String 'agent-fake' -AsPlainText -Force

            # What runs before the test: a container and its file.
            Add-LocalContainer -Path $folder -Name $Container
            $null = New-Item -Path "$folder/etc" -ItemType Directory
            $path = "$folder/etc/$File"
            Set-Content -LiteralPath $path -Value 'the old file'
        }

        It 'starts the new container and keeps the old one until Complete' {
            $null = & $item.Apply $context

            Get-LocalContainer -Path $folder -Name $Container | Should -Not -Contain 'image=old'
            Get-LocalContainer -Path $folder -Name "$Container-previous" | Should -Contain 'image=old'
            Get-Content -LiteralPath $path | Should -Not -Contain 'the old file'

            $null = & $item.Complete $context
            Get-LocalContainer -Path $folder -Name $Container | Should -Contain 'running=yes'
            Get-LocalContainer -Path $folder -Name "$Container-previous" | Should -BeNullOrEmpty
            "$path.previous" | Should -Not -Exist
        }

        It 'Rollback brings the old container and its file back when a later step fails' {
            $null = & $item.Apply $context
            $null = & $item.Rollback $context

            Get-LocalContainer -Path $folder -Name $Container | Should -Be @('running=yes', 'image=old')
            Get-LocalContainer -Path $folder -Name "$Container-previous" | Should -BeNullOrEmpty
            Get-Content -LiteralPath $path | Should -Be 'the old file'
        }

        It 'Rollback never removes the old container when docker <Refused> was refused (#322)' -ForEach @(
            @{ Refused = 'stop' }
            @{ Refused = 'rename' }
            @{ Refused = 'run' }
        ) {
            Set-Content -LiteralPath "$folder/fail" -Value $Refused
            { & $item.Apply $context } | Should -Throw
            Remove-Item -LiteralPath "$folder/fail"

            $null = & $item.Rollback $context

            Get-LocalContainer -Path $folder -Name $Container | Should -Be @('running=yes', 'image=old')
            Get-Content -LiteralPath $path | Should -Be 'the old file'
        }

        It 'Rollback leaves nothing behind on a host that had none' {
            Remove-Item -LiteralPath (Join-Path -Path $folder -ChildPath "containers/$Container"), $path
            $null = & $item.Apply $context
            $null = & $item.Rollback $context

            Get-LocalContainer -Path $folder -Name $Container | Should -BeNullOrEmpty
            $path | Should -Not -Exist
        }
    }

    Context 'the token in the agent''s env file (K50)' {
        BeforeEach {
            $item = & $module { Get-NexusStep -Connector 'NexusInfra' } | Where-Object Name -EQ 'AgentContainer'
            $context = Get-TestStepContext -Module $module
            $context.Config = $config
            $null = New-Item -Path "$folder/etc" -ItemType Directory
        }

        It 'writes the node''s own token under both names, and not the shared one' {
            $context.State.AgentToken = ConvertTo-SecureString -String 'nxa_own' -AsPlainText -Force

            $null = & $item.Apply $context

            $lines = Get-Content -LiteralPath "$folder/etc/agent.env"
            $lines | Should -Contain 'AGENT_TOKEN=nxa_own'
            $lines | Should -Contain 'INTERNAL_API_TOKEN=nxa_own'
            $lines -join ' ' | Should -Not -Match 'internal-T0ken'
        }

        It 'writes only the shared token when the node has none of its own' {
            $null = & $item.Apply $context

            $lines = Get-Content -LiteralPath "$folder/etc/agent.env"
            $lines | Should -Contain 'INTERNAL_API_TOKEN=internal-T0ken'
            $lines -like 'AGENT_TOKEN*' | Should -BeNullOrEmpty
        }

        It 'writes the CA certificate whole, and names it, with Broker.Tls (K53)' {
            $savedUserFolder = $env:NEXUSFLEET_HOME
            $env:NEXUSFLEET_HOME = "$folder/home"
            try {
                $null = Export-NexusFleetCertificate -Path "$folder/exported.pem"
                $config.Broker.Tls = $true

                $null = & $item.Apply $context
            }
            finally {
                $env:NEXUSFLEET_HOME = $savedUserFolder
            }

            Get-Content -LiteralPath $config.Agent.CaFile -Raw | Should -BeExactly (Get-Content -LiteralPath "$folder/exported.pem" -Raw)
            Get-Content -LiteralPath "$folder/etc/agent.env" | Should -Contain "NODE_EXTRA_CA_CERTS=$($config.Agent.CaFile)"
        }
    }

    Context 'preparing a fresh machine (Invoke-NexusHostBootstrap)' {
        BeforeEach {
            $prepare = {
                $password = ConvertTo-SecureString -String 'login-fake' -AsPlainText -Force
                & $module {
                    param($Target, $Config, [securestring]$Password)
                    Invoke-NexusHostBootstrap -HostInfo $Target -Config $Config -Password $Password -PublicKey 'ssh-ed25519 NEWKEY nexusfleet'
                } $target $config $password
            }
            $keys = "$folder/.ssh/authorized_keys"
        }

        It 'keeps a key that is already there whole, also without a line break at the end of the file (#323)' {
            $null = New-Item -Path "$folder/.ssh" -ItemType Directory
            [System.IO.File]::WriteAllText($keys, 'ssh-ed25519 OLDKEY someone')

            (& $prepare).Success | Should -BeTrue
            Get-Content -LiteralPath $keys | Should -Be @('ssh-ed25519 OLDKEY someone', 'ssh-ed25519 NEWKEY nexusfleet')
        }

        It 'adds the key once, in a file only the user can read' {
            (& $prepare).Changed | Should -BeTrue
            (& $prepare).Changed | Should -BeFalse

            Get-Content -LiteralPath $keys | Should -Be 'ssh-ed25519 NEWKEY nexusfleet'
            [System.IO.File]::GetUnixFileMode($keys) | Should -Be ([System.IO.UnixFileMode]'UserRead, UserWrite')
        }
    }

    Context 'broker users of several nodes at once' {
        It 'gives every import its own file (#319)' {
            # A fake rabbitmqctl -q import_definitions <file>: waits a moment, then keeps what is in the file by then.
            Add-LocalProgram -Path $folder -Name 'rabbitmqctl' -Text "#!/bin/bash`nsleep 0.5`necho `"`$(cat `"`$3`")`" >> '$folder/imported'`n"
            Add-LocalContainer -Path $folder -Name $config.Broker.ContainerName

            # Three imports at the same time, as for three hosts installed in parallel.
            $null = & $module {
                param($Config)
                Invoke-NexusBrokerCommand -Config $Config -Purpose 'test' -Script "for user in one two three; do rmq_import `"`$user`" & done; wait"
            } $config

            Get-Content -LiteralPath "$folder/imported" | Sort-Object | Should -Be @('one', 'three', 'two')
        }
    }

    Context 'removing a node (Invoke-NexusHostRemoval)' {
        BeforeEach {
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusPlatformOperation -MockWith {
                if ($Name -eq 'GetNodes') { [pscustomobject]@{ Id = 'node-a'; Name = 'node-a' } }
            }
            $remove = {
                & $module {
                    param($Target, $Config)
                    Invoke-NexusHostRemoval -HostInfo $Target -Config $Config -Session ([pscustomobject]@{ PSTypeName = 'NexusFleet.Session' })
                } $target $config
            }
            Add-LocalContainer -Path $folder -Name 'nexusinfra-node-agent'
        }

        It 'removes the agent' {
            (& $remove).Agent | Should -Be 'Removed'
            Get-LocalContainer -Path $folder -Name 'nexusinfra-node-agent' | Should -BeNullOrEmpty
        }

        It 'stops before anything changes when the user may not use sudo, instead of calling the agent absent (#324)' {
            Set-Content -LiteralPath "$folder/nosudo" -Value ''

            $result = & $remove

            $result.Success | Should -BeFalse
            $result.Changed | Should -BeFalse
            $result.Error | Should -Match 'sudo without a password.*nothing was changed.*Fix:'
            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusPlatformOperation -Times 0 -Exactly -ParameterFilter { $Name -eq 'RemoveNode' }
        }
    }
}
