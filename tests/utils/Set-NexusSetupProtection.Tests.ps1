[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks and mocks; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force -PassThru
    $savedUserFolder = $env:NEXUSFLEET_HOME
    $savedConfig = $env:NEXUSFLEET_CONFIG
    $env:NEXUSFLEET_CONFIG = $null
    $protect = {
        param([switch]$WhatIf)
        & $module { param($Config, $WhatIf) Set-NexusSetupProtection -Config $Config -WhatIf:$WhatIf } $config $WhatIf
    }
}

AfterAll {
    $env:NEXUSFLEET_HOME = $savedUserFolder
    $env:NEXUSFLEET_CONFIG = $savedConfig
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'Set-NexusSetupProtection (K52)' {
    BeforeEach {
        $env:NEXUSFLEET_HOME = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString('N'))
        $config = & $module { Get-NexusConfig }
        $config.ControlPlane = @{ Host = '192.168.1.10'; User = 'admin'; Port = 2222; KeyFile = '~/.ssh/panel'; EnvFile = '/opt/nexusinfra/community/.env' }
        $configPath = Join-Path -Path $env:NEXUSFLEET_HOME -ChildPath 'config.psd1'
        $files = Join-Path -Path $env:NEXUSFLEET_HOME -ChildPath 'for-nexusinfra'

        # Presses Enter (the default) unless the test gives another answer.
        $answers = @{}
        $asked = [System.Collections.Generic.List[string]]::new()
        $messages = [System.Collections.Generic.List[string]]::new()
        Mock -ModuleName NexusFleet -CommandName Read-NexusAnswer -MockWith {
            $asked.Add($Prompt)
            foreach ($key in @($answers.Keys)) {
                if ($Prompt -like "$key*" -and $answers[$key].Count -gt 0) {
                    $answer, $answers[$key] = $answers[$key]
                    return $answer
                }
            }
            $Default
        }
        Mock -ModuleName NexusFleet -CommandName Write-NexusSetupMessage -MockWith { $messages.Add($Message) }
    }

    It 'turns on Caddy and TLS for someone who only presses Enter, with the address of the NexusInfra server' {
        $new = & $protect

        $new.Agent.Proxy.Enabled | Should -BeTrue
        $new.Agent.Proxy.AllowFrom | Should -Be @('192.168.1.10')
        $new.Agent.Proxy.Tls.Enabled | Should -BeTrue
        $new.Agent.Proxy.Port | Should -Be 9101 -Because 'the other values stay the defaults'
        Test-Path -Path $configPath | Should -BeTrue
    }

    It 'writes the two files for the NexusInfra server, and shows a command that is ready to paste' {
        $null = & $protect

        Get-Content -Path (Join-Path -Path $files -ChildPath 'nexusfleet-ca.pem') -Raw | Should -Match '^-----BEGIN CERTIFICATE-----'
        Get-Content -Path (Join-Path -Path $files -ChildPath 'nexusfleet-ca.pem') -Raw | Should -Not -Match 'PRIVATE KEY'
        $override = Get-Content -Path (Join-Path -Path $files -ChildPath 'docker-compose.override.yml') -Raw
        $override | Should -Match 'NODE_EXTRA_CA_CERTS=/etc/nexusfleet/nexusfleet-ca.pem'
        $override | Should -Not -Match "`r"
        ($messages -join "`n") | Should -Match "scp -P 2222 -i '~/.ssh/panel' .*'admin@192.168.1.10:/opt/nexusinfra/community/'"
    }

    It 'turns on only Caddy when the step on the server is for later' {
        $answers['Done on the NexusInfra server'] = @('later')

        $new = & $protect

        $new.Agent.Proxy.Enabled | Should -BeTrue
        $new.Agent.Proxy.Tls.Enabled | Should -BeFalse
    }

    It 'asks only about TLS when Caddy is on already, and keeps its addresses' {
        $config.Agent.Proxy.Enabled = $true
        $null = & $module { Save-NexusUserConfig -Setting @{ 'Agent.Proxy.Enabled' = $true; 'Agent.Proxy.AllowFrom' = @('10.1.1.1') } }

        $new = & $protect

        $asked | Should -Not -Contain 'IP address of the NexusInfra server'
        $new.Agent.Proxy.AllowFrom | Should -Be @('10.1.1.1')
        $new.Agent.Proxy.Tls.Enabled | Should -BeTrue
    }

    It 'asks the address again when it is not an IP address' {
        $answers['IP address'] = @('panel.example.com', '10.9.9.9')

        (& $protect).Agent.Proxy.AllowFrom | Should -Be @('10.9.9.9')
        ($messages -join "`n") | Should -Match 'not an IP address'
    }

    It 'changes nothing after "no"' {
        $answers['Let only the NexusInfra server'] = @('no')

        $new = & $protect

        $new.Agent.Proxy.Enabled | Should -BeFalse
        Test-Path -Path $configPath | Should -BeFalse
        Test-Path -Path $files | Should -BeFalse
    }

    It 'asks nothing when both are on' {
        $config.Agent.Proxy.Enabled = $true
        $config.Agent.Proxy.Tls.Enabled = $true

        $null = & $protect

        $asked | Should -BeNullOrEmpty
    }

    It 'writes nothing with -WhatIf' {
        $new = & $protect -WhatIf

        $new.Agent.Proxy.Enabled | Should -BeFalse
        Test-Path -Path $configPath | Should -BeFalse
        Test-Path -Path $files | Should -BeFalse
        Test-Path -Path (Join-Path -Path $env:NEXUSFLEET_HOME -ChildPath 'tls') | Should -BeFalse
    }
}

Describe 'Get-NexusTrustCopyCommand' {
    It 'copies on this computer when NexusInfra runs here' {
        $command = & $module { Get-NexusTrustCopyCommand -Folder '/f' -Config @{ ControlPlane = @{ Host = ''; EnvFile = '/opt/nexusinfra/.env' } } }

        $command | Should -Match "^Copy-Item '/f/\*' '.opt.nexusinfra'$"
    }

    It 'gives an example to fill in when the place of the .env is not known' {
        & $module { Get-NexusTrustCopyCommand -Folder '/f' -Config @{ ControlPlane = @{ Host = ''; EnvFile = '' } } } | Should -Match '<user>@<NexusInfra server>'
    }
}

Describe 'Resolve-NexusAddress' {
    It 'returns an IP address as it is' {
        & $module { Resolve-NexusAddress -Name '192.168.1.10' } | Should -Be '192.168.1.10'
    }

    It 'returns nothing for no name, or for a name that does not exist' {
        & $module { Resolve-NexusAddress -Name '' } | Should -BeNullOrEmpty
        & $module { Resolve-NexusAddress -Name 'does-not-exist.invalid' } | Should -BeNullOrEmpty
    }
}
