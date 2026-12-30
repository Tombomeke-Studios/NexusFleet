[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeEach are used in AfterEach; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/Merge-NexusHashtable.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/Get-NexusUserFolder.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/Get-NexusConfig.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/Test-NexusAddressRange.ps1')
    $repoConfig = Join-Path -Path $PSScriptRoot -ChildPath '../../config/nexusinfra.psd1'
    # Your own user folder (and its config.psd1) must never change what these tests see.
    $savedUserFolder = $env:NEXUSFLEET_HOME
    $env:NEXUSFLEET_HOME = Join-Path -Path $TestDrive -ChildPath 'user-folder'

    # Writes the repository config to TestDrive with one value replaced, and returns its path.
    function Write-TestConfig {
        param([string]$Find, [string]$Replace)
        $path = Join-Path -Path $TestDrive -ChildPath 'nexusinfra.psd1'
        $text = Get-Content -Path $repoConfig -Raw
        if ($Find) { $text = $text.Replace($Find, $Replace) }
        Set-Content -Path $path -Value $text
        $path
    }
}

AfterAll {
    $env:NEXUSFLEET_HOME = $savedUserFolder
}

Describe 'Get-NexusConfig' {
    AfterEach {
        Remove-Item -Path (Join-Path -Path $TestDrive -ChildPath '*.psd1') -ErrorAction SilentlyContinue
    }

    It 'loads the repository config and finds it valid' {
        $config = Get-NexusConfig -Path $repoConfig -LocalPath (Join-Path -Path $TestDrive -ChildPath 'none.psd1')

        $config.Agent.Port | Should -Be 9100
        $config.Agent.RestartPolicy | Should -Be 'unless-stopped'
        $config.Agent.EnvNames.NodeId | Should -Be 'NODE_ID'
        $config.Health.OfflineAfterSeconds | Should -Be 10
    }

    It 'keeps secrets with Auto by default: a DPAPI file on Windows, SecretManagement elsewhere (K20)' {
        $config = Get-NexusConfig -Path $repoConfig -LocalPath (Join-Path -Path $TestDrive -ChildPath 'none.psd1')

        $config.Secrets.Store | Should -Be 'Auto'
    }

    It 'uses values from the local file and keeps the rest' {
        $path = Write-TestConfig
        $localPath = Join-Path -Path $TestDrive -ChildPath 'nexusinfra.local.psd1'
        Set-Content -Path $localPath -Value "@{ Api = @{ BaseUrl = 'https://panel.example.com' } }"

        $config = Get-NexusConfig -Path $path -LocalPath $localPath

        $config.Api.BaseUrl | Should -Be 'https://panel.example.com'
        $config.Api.TimeoutSeconds | Should -Be 30
    }

    Context 'the broker host defaults to the panel''s host (F2)' {
        It 'uses the host of Api.BaseUrl (<BaseUrl>) when Broker.Host is empty' -ForEach @(
            @{ BaseUrl = 'https://panel.example.com'; Expected = 'panel.example.com' }
            @{ BaseUrl = 'http://192.168.0.117:9400'; Expected = '192.168.0.117' }
            @{ BaseUrl = 'http://[fd00::5]:9400'; Expected = 'fd00::5' }
        ) {
            $path = Write-TestConfig
            $localPath = Join-Path -Path $TestDrive -ChildPath 'nexusinfra.local.psd1'
            Set-Content -Path $localPath -Value "@{ Api = @{ BaseUrl = '$BaseUrl' } }"

            (Get-NexusConfig -Path $path -LocalPath $localPath).Broker.Host | Should -Be $Expected
        }

        It 'keeps a Broker.Host that is set' {
            $path = Write-TestConfig
            $localPath = Join-Path -Path $TestDrive -ChildPath 'nexusinfra.local.psd1'
            Set-Content -Path $localPath -Value "@{ Api = @{ BaseUrl = 'https://panel.example.com' }; Broker = @{ Host = '10.0.0.2' } }"

            (Get-NexusConfig -Path $path -LocalPath $localPath).Broker.Host | Should -Be '10.0.0.2'
        }

        It 'uses the public address of the connection when NexusFleet talks to the panel on localhost (K25)' {
            $path = Write-TestConfig
            $localPath = Join-Path -Path $TestDrive -ChildPath 'nexusinfra.local.psd1'
            Set-Content -Path $localPath -Value "@{ Api = @{ BaseUrl = 'http://localhost:9400' } }"
            # Get-NexusConfig looks for the session in its script scope: in the module that is the connection,
            # here (dot-sourced) this test file's.
            $script:NexusSession = [pscustomobject]@{ BaseUrl = 'http://localhost:9400'; PublicUrl = 'https://panel.example.com' }
            try {
                (Get-NexusConfig -Path $path -LocalPath $localPath).Broker.Host | Should -Be 'panel.example.com'
            }
            finally {
                $script:NexusSession = $null
            }
        }
    }

    Context 'your user settings (config.psd1 in the user folder, K19)' {
        BeforeEach {
            $userFolder = (New-Item -Path (Join-Path -Path $TestDrive -ChildPath 'user-folder') -ItemType Directory -Force).FullName
            $userConfig = Join-Path -Path $userFolder -ChildPath 'config.psd1'
        }
        AfterEach {
            Remove-Item -Path $userConfig -ErrorAction SilentlyContinue
        }

        It 'reads config.psd1 in the user folder on top of the defaults' {
            $path = Write-TestConfig
            Set-Content -Path $userConfig -Value "@{ Api = @{ BaseUrl = 'https://remembered.example.com' } }"

            $config = Get-NexusConfig -Path $path -LocalPath (Join-Path -Path $TestDrive -ChildPath 'none.psd1')

            $config.Api.BaseUrl | Should -Be 'https://remembered.example.com'
            $config.Api.TimeoutSeconds | Should -Be 30
        }

        It 'lets the local override win over the user settings (the most specific wins)' {
            $path = Write-TestConfig
            Set-Content -Path $userConfig -Value "@{ Api = @{ BaseUrl = 'https://remembered.example.com'; TimeoutSeconds = 45 } }"
            $localPath = Join-Path -Path $TestDrive -ChildPath 'nexusinfra.local.psd1'
            Set-Content -Path $localPath -Value "@{ Api = @{ BaseUrl = 'https://local.example.com' } }"

            $config = Get-NexusConfig -Path $path -LocalPath $localPath

            $config.Api.BaseUrl | Should -Be 'https://local.example.com'
            $config.Api.TimeoutSeconds | Should -Be 45
        }

        It 'reads the user settings from -UserPath when given' {
            $path = Write-TestConfig
            $otherUser = Join-Path -Path $TestDrive -ChildPath 'other-user.psd1'
            Set-Content -Path $otherUser -Value "@{ Broker = @{ Port = 5673 } }"

            $config = Get-NexusConfig -Path $path -UserPath $otherUser -LocalPath (Join-Path -Path $TestDrive -ChildPath 'none.psd1')

            $config.Broker.Port | Should -Be 5673
        }

        It 'names the user settings file when a value in it is wrong' {
            $path = Write-TestConfig
            Set-Content -Path $userConfig -Value "@{ Api = @{ BaseUrl = 'panel.example.com' } }"

            { Get-NexusConfig -Path $path -LocalPath (Join-Path -Path $TestDrive -ChildPath 'none.psd1') } |
                Should -Throw -ExpectedMessage "*config.psd1*Api.BaseUrl must be*"
        }
    }

    Context 'NEXUSFLEET_CONFIG names the local override (#120)' {
        BeforeEach {
            $saved = $env:NEXUSFLEET_CONFIG
        }
        AfterEach {
            $env:NEXUSFLEET_CONFIG = $saved
        }

        It 'reads the file it names instead of nexusinfra.local.psd1' {
            $path = Write-TestConfig
            Set-Content -Path (Join-Path -Path $TestDrive -ChildPath 'nexusinfra.local.psd1') -Value "@{ Api = @{ BaseUrl = 'https://local.example.com' } }"
            $labPath = Join-Path -Path $TestDrive -ChildPath 'lab.psd1'
            Set-Content -Path $labPath -Value "@{ Api = @{ BaseUrl = 'http://127.0.0.1:29400' } }"
            $env:NEXUSFLEET_CONFIG = $labPath

            (Get-NexusConfig -Path $path).Api.BaseUrl | Should -Be 'http://127.0.0.1:29400'
        }

        It 'lets an explicit -LocalPath win' {
            $path = Write-TestConfig
            $localPath = Join-Path -Path $TestDrive -ChildPath 'explicit.psd1'
            Set-Content -Path $localPath -Value "@{ Api = @{ BaseUrl = 'https://explicit.example.com' } }"
            $env:NEXUSFLEET_CONFIG = Join-Path -Path $TestDrive -ChildPath 'lab.psd1'

            (Get-NexusConfig -Path $path -LocalPath $localPath).Api.BaseUrl | Should -Be 'https://explicit.example.com'
        }

        It 'fails clearly when the file it names does not exist (a typo must not silently fall back)' {
            $path = Write-TestConfig
            $env:NEXUSFLEET_CONFIG = Join-Path -Path $TestDrive -ChildPath 'typo.psd1'

            { Get-NexusConfig -Path $path } | Should -Throw -ExpectedMessage '*NEXUSFLEET_CONFIG*typo.psd1*does not exist*'
        }
    }

    Context 'a local file with almost the right name' {
        BeforeEach {
            # The warning is about the default local file; an override from the environment would bypass it.
            $savedOverride = $env:NEXUSFLEET_CONFIG
            $env:NEXUSFLEET_CONFIG = $null
        }
        AfterEach {
            $env:NEXUSFLEET_CONFIG = $savedOverride
        }

        It 'warns that <Name> is not read, and names the file that is' -ForEach @(
            @{ Name = 'nexusinfra.local.psd' }
            @{ Name = 'nexusinfra.local.psd1.txt' }
        ) {
            $configPath = Write-TestConfig
            Set-Content -Path (Join-Path -Path $TestDrive -ChildPath $Name) -Value "@{ Broker = @{ Host = '10.0.0.2' } }"

            $config = Get-NexusConfig -Path $configPath -WarningVariable warnings -WarningAction SilentlyContinue

            $warnings | Should -HaveCount 1
            "$($warnings[0])" | Should -Match ([regex]::Escape("'$Name'"))
            "$($warnings[0])" | Should -Match "exactly 'nexusinfra\.local\.psd1'"
            $config.Broker.Host | Should -Not -Be '10.0.0.2'
            Remove-Item -Path (Join-Path -Path $TestDrive -ChildPath $Name)
        }

        It 'stays quiet when nexusinfra.local.psd1 itself is there' {
            $configPath = Write-TestConfig
            Set-Content -Path (Join-Path -Path $TestDrive -ChildPath 'nexusinfra.local.psd1') -Value "@{ Broker = @{ Host = '10.0.0.2' } }"
            Set-Content -Path (Join-Path -Path $TestDrive -ChildPath 'nexusinfra.local.psd1.bak') -Value '@{}'

            $config = Get-NexusConfig -Path $configPath -WarningVariable warnings -WarningAction SilentlyContinue

            $warnings | Should -HaveCount 0
            $config.Broker.Host | Should -Be '10.0.0.2'
            Remove-Item -Path (Join-Path -Path $TestDrive -ChildPath 'nexusinfra.local.psd1.bak')
        }
    }

    It 'fails clearly when the config file is missing' {
        { Get-NexusConfig -Path (Join-Path -Path $TestDrive -ChildPath 'missing.psd1') } |
            Should -Throw -ExpectedMessage '*config file*not found*missing.psd1*'
    }

    It 'fails clearly when the config file is not valid PowerShell data' {
        $path = Join-Path -Path $TestDrive -ChildPath 'nexusinfra.psd1'
        Set-Content -Path $path -Value '@{ Api = @{ BaseUrl = '

        { Get-NexusConfig -Path $path } | Should -Throw -ExpectedMessage '*cannot read*nexusinfra.psd1*'
    }

    It 'names a missing key' {
        $path = Write-TestConfig -Find "        ContainerName   = 'nexusinfra-node-agent'" -Replace ''

        { Get-NexusConfig -Path $path } | Should -Throw -ExpectedMessage '*Agent.ContainerName is missing*'
    }

    It 'names a value of the wrong type or out of range' {
        $path = Write-TestConfig -Find 'Port            = 9100' -Replace 'Port            = 70000'

        { Get-NexusConfig -Path $path } | Should -Throw -ExpectedMessage '*Agent.Port must be*1-65535*70000*'
    }

    It 'refuses an env file path that is not an absolute Linux path (it goes into a shell command on the host)' {
        $path = Write-TestConfig -Find "EnvFile         = '/etc/nexusinfra/agent.env'" -Replace "EnvFile         = 'agent.env; rm -rf /'"

        { Get-NexusConfig -Path $path } | Should -Throw -ExpectedMessage '*Agent.EnvFile must be an absolute Linux path*'
    }

    It 'refuses a Docker package name that is not a package name' {
        $path = Write-TestConfig -Find "Package               = 'docker.io'" -Replace "Package               = 'docker.io && curl x'"

        { Get-NexusConfig -Path $path } | Should -Throw -ExpectedMessage '*Docker.Package must be a Debian package name*'
    }

    It 'refuses a restart policy that does not survive a reboot' {
        $path = Write-TestConfig -Find "RestartPolicy   = 'unless-stopped'" -Replace "RestartPolicy   = 'no'"

        { Get-NexusConfig -Path $path } | Should -Throw -ExpectedMessage '*Agent.RestartPolicy*unless-stopped*always*'
    }

    It 'checks that offline comes after degraded' {
        $path = Write-TestConfig -Find 'OfflineAfterSeconds  = 10' -Replace 'OfflineAfterSeconds  = 2'

        { Get-NexusConfig -Path $path } | Should -Throw -ExpectedMessage '*Health.OfflineAfterSeconds*greater than*DegradedAfterSeconds*'
    }

    It 'needs at least one supported OS' {
        $path = Write-TestConfig -Find "SupportedOs   = @('ubuntu')" -Replace 'SupportedOs   = @()'

        { Get-NexusConfig -Path $path } | Should -Throw -ExpectedMessage '*Preflight.SupportedOs*'
    }

    Context 'the agent proxy (K33)' {
        BeforeAll {
            $localPath = Join-Path -Path $TestDrive -ChildPath 'proxy.local.psd1'
        }

        It 'is on by default (K54), with an allowlist that is still to be worked out' {
            $config = Get-NexusConfig -Path $repoConfig -LocalPath (Join-Path -Path $TestDrive -ChildPath 'none.psd1')

            $config.Agent.Proxy.Enabled | Should -BeTrue
            @($config.Agent.Proxy.AllowFrom).Count | Should -Be 0
        }

        It 'accepts it on with an allowlist of addresses and ranges, also a single text' {
            Set-Content -Path $localPath -Value "@{ Agent = @{ Proxy = @{ Enabled = `$true; AllowFrom = @('10.0.0.2', '192.168.1.0/24') } } }"
            (Get-NexusConfig -Path $repoConfig -LocalPath $localPath).Agent.Proxy.AllowFrom | Should -Be @('10.0.0.2', '192.168.1.0/24')

            Set-Content -Path $localPath -Value "@{ Agent = @{ Proxy = @{ Enabled = `$true; AllowFrom = '10.0.0.2' } } }"
            (Get-NexusConfig -Path $repoConfig -LocalPath $localPath).Agent.Proxy.AllowFrom | Should -Be '10.0.0.2'
        }

        It 'turns TLS on by itself only when the connected NexusInfra takes a CA per node (<Features>, set to <Set>)' -ForEach @(
            @{ Features = @('agent-link', 'agent-ca'); Set = "'Auto'"; Expected = $true }
            @{ Features = @('agent-link'); Set = "'Auto'"; Expected = $false }
            @{ Features = @('agent-link'); Set = '$true'; Expected = $true }
            @{ Features = @('agent-ca'); Set = '$false'; Expected = $false }
        ) {
            Set-Content -Path $localPath -Value "@{ Agent = @{ Proxy = @{ Tls = @{ Enabled = $Set } } } }"
            $script:NexusSession = [pscustomobject]@{ PublicUrl = 'https://panel.test'; Features = $Features }
            try {
                (Get-NexusConfig -Path $repoConfig -LocalPath $localPath).Agent.Proxy.Tls.Enabled | Should -Be $Expected
            }
            finally {
                $script:NexusSession = $null
            }
        }

        It 'refuses a broker user per node without a control plane to make it on (K45)' {
            Set-Content -Path $localPath -Value "@{ Broker = @{ PerNodeUser = `$true } }"

            { Get-NexusConfig -Path $repoConfig -LocalPath $localPath } | Should -Throw -ExpectedMessage '*Broker.PerNodeUser needs ControlPlane.Host and ControlPlane.User*'
        }

        It 'accepts a broker user per node with a control plane' {
            Set-Content -Path $localPath -Value "@{ Broker = @{ PerNodeUser = `$true }; ControlPlane = @{ Host = 'cp.example.com'; User = 'admin' } }"

            (Get-NexusConfig -Path $repoConfig -LocalPath $localPath).Broker.PerNodeUser | Should -BeTrue
        }

        It 'refuses <Entry> in the allowlist: every entry goes into the Caddyfile on the hosts' -ForEach @(
            @{ Entry = 'orchestrator.example.com' }, @{ Entry = '10.0.0.2 10.0.0.3' }, @{ Entry = '10.0.0.0/40' }
        ) {
            Set-Content -Path $localPath -Value "@{ Agent = @{ Proxy = @{ AllowFrom = @('$Entry') } } }"

            { Get-NexusConfig -Path $repoConfig -LocalPath $localPath } | Should -Throw -ExpectedMessage '*Agent.Proxy.AllowFrom must be a list of IP addresses or CIDR ranges*'
        }

        It 'refuses the proxy on the agent''s own port' {
            Set-Content -Path $localPath -Value '@{ Agent = @{ Proxy = @{ Port = 9100 } } }'

            { Get-NexusConfig -Path $repoConfig -LocalPath $localPath } | Should -Throw -ExpectedMessage '*Agent.Proxy.Port must differ from Agent.Port*'
        }

        It 'has TLS off by default, with a certificate of a year renewed 30 days before its end (K34)' {
            $tls = (Get-NexusConfig -Path $repoConfig -LocalPath $localPath).Agent.Proxy.Tls

            $tls.Enabled | Should -BeFalse
            $tls.ValidDays | Should -Be 365
            $tls.RenewDays | Should -Be 30
        }

        It 'accepts TLS on together with the proxy' {
            Set-Content -Path $localPath -Value "@{ Agent = @{ Proxy = @{ Enabled = `$true; AllowFrom = '10.0.0.2'; Tls = @{ Enabled = `$true } } } }"

            (Get-NexusConfig -Path $repoConfig -LocalPath $localPath).Agent.Proxy.Tls.Enabled | Should -BeTrue
        }

        It 'refuses TLS without the proxy: the proxy serves the certificate' {
            Set-Content -Path $localPath -Value "@{ Agent = @{ Proxy = @{ Enabled = `$false; Tls = @{ Enabled = `$true } } } }"

            { Get-NexusConfig -Path $repoConfig -LocalPath $localPath } | Should -Throw -ExpectedMessage '*Agent.Proxy.Tls.Enabled needs Agent.Proxy.Enabled*'
        }

        It 'refuses a RenewDays that is not less than ValidDays' {
            Set-Content -Path $localPath -Value '@{ Agent = @{ Proxy = @{ Tls = @{ ValidDays = 30; RenewDays = 30 } } } }'

            { Get-NexusConfig -Path $repoConfig -LocalPath $localPath } | Should -Throw -ExpectedMessage '*Agent.Proxy.Tls.RenewDays must be less than*'
        }
    }

    It 'lists every problem at once, not only the first' {
        $path = Write-TestConfig -Find 'Port            = 9100' -Replace "Port            = 'abc'"
        $text = (Get-Content -Path $path -Raw).Replace("BaseUrl              = 'http://localhost:9400'", "BaseUrl        = 'localhost'")
        Set-Content -Path $path -Value $text

        $message = try { Get-NexusConfig -Path $path; '' } catch { $_.Exception.Message }

        $message | Should -Match 'Api\.BaseUrl'
        $message | Should -Match 'Agent\.Port'
    }
}
