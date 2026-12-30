[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It and AfterAll blocks; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    foreach ($file in 'Get-NexusUserFolder', 'ConvertTo-NexusPsd1', 'Save-NexusUserConfig') {
        . (Join-Path -Path $PSScriptRoot -ChildPath "../../src/utils/$file.ps1")
    }
    $savedUserFolder = $env:NEXUSFLEET_HOME
}

AfterAll {
    $env:NEXUSFLEET_HOME = $savedUserFolder
}

Describe 'ConvertTo-NexusPsd1' {
    It 'writes settings that Import-PowerShellDataFile reads back unchanged' {
        $settings = @{
            Api    = @{ BaseUrl = "https://panel.example.com/it's"; AllowUnencryptedHttp = $true; TimeoutSeconds = 45 }
            Broker = @{ Port = 5673 }
            List   = @('ubuntu', 'debian')
            Off    = $false
        }
        $path = Join-Path -Path $TestDrive -ChildPath 'round-trip.psd1'

        Set-Content -Path $path -Value (ConvertTo-NexusPsd1 -Value $settings)
        $read = Import-PowerShellDataFile -Path $path

        $read.Api.BaseUrl | Should -Be "https://panel.example.com/it's"
        $read.Api.AllowUnencryptedHttp | Should -BeTrue
        $read.Api.TimeoutSeconds | Should -Be 45
        $read.Api.TimeoutSeconds | Should -BeOfType [int]
        $read.Broker.Port | Should -Be 5673
        $read.List | Should -Be @('ubuntu', 'debian')
        $read.Off | Should -BeFalse
    }

    It 'sorts the keys and indents four spaces per level' {
        ConvertTo-NexusPsd1 -Value @{ B = @{ Y = 1 }; A = 'x' } | Should -Be "@{`n    A = 'x'`n    B = @{`n        Y = 1`n    }`n}"
    }
}

Describe 'Save-NexusUserConfig' {
    BeforeEach {
        $env:NEXUSFLEET_HOME = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString('N'))
        $configPath = Join-Path -Path $env:NEXUSFLEET_HOME -ChildPath 'config.psd1'
    }

    It 'creates config.psd1 in the user folder, and returns its path' {
        $path = Save-NexusUserConfig -Setting @{ 'Api.BaseUrl' = 'https://panel.example.com' }

        $path | Should -Be $configPath
        (Import-PowerShellDataFile -Path $configPath).Api.BaseUrl | Should -Be 'https://panel.example.com'
    }

    It 'writes a deeper setting and keeps what is next to it' {
        $null = New-Item -Path $env:NEXUSFLEET_HOME -ItemType Directory
        Set-Content -Path $configPath -Value "@{ Agent = @{ Port = 9100; Proxy = @{ Port = 9200 } } }"

        $null = Save-NexusUserConfig -Setting @{ 'Agent.Proxy.AllowFrom' = @('10.0.0.2'); 'Agent.Proxy.Tls.Enabled' = $true }

        $read = (Import-PowerShellDataFile -Path $configPath).Agent
        $read.Port | Should -Be 9100
        $read.Proxy.Port | Should -Be 9200
        $read.Proxy.AllowFrom -is [array] | Should -BeTrue
        $read.Proxy.AllowFrom | Should -Be @('10.0.0.2')
        $read.Proxy.Tls.Enabled | Should -BeTrue
    }

    It 'keeps the settings that are already there, and replaces the same key' {
        $null = New-Item -Path $env:NEXUSFLEET_HOME -ItemType Directory
        Set-Content -Path $configPath -Value "@{ Api = @{ BaseUrl = 'https://old.example.com'; TimeoutSeconds = 45 }; Broker = @{ Host = '10.0.0.2' } }"

        $null = Save-NexusUserConfig -Setting @{ 'Api.BaseUrl' = 'https://new.example.com'; 'Api.AllowUnencryptedHttp' = $true }
        $read = Import-PowerShellDataFile -Path $configPath

        $read.Api.BaseUrl | Should -Be 'https://new.example.com'
        $read.Api.AllowUnencryptedHttp | Should -BeTrue
        $read.Api.TimeoutSeconds | Should -Be 45
        $read.Broker.Host | Should -Be '10.0.0.2'
    }

    It 'starts the file with a comment that says what it is' {
        $null = Save-NexusUserConfig -Setting @{ 'Api.BaseUrl' = 'https://panel.example.com' }

        (Get-Content -Path $configPath -TotalCount 1) | Should -Match '^# Your NexusFleet settings'
    }
}
