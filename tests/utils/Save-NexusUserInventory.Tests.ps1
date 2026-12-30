[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force -PassThru
    function Save-NexusUserInventory {
        # The internal function, in the module.
        param([object[]]$HostInfo)
        & $module { param($HostInfo) Save-NexusUserInventory -HostInfo $HostInfo } $HostInfo
    }
    $savedUserFolder = $env:NEXUSFLEET_HOME

    function Get-TestHost {
        param([string]$Name, [string]$Address, [string]$JumpHost, [string]$JumpKeyFile)
        [pscustomobject]@{
            PSTypeName = 'NexusFleet.Host'; Name = $Name; Address = $Address; Port = 22; User = 'azureuser'; Location = 'azure'
            Role = $null; KeyFile = $null; Reach = 'direct'; AgentUrl = $null; JumpHost = $JumpHost; JumpKeyFile = $JumpKeyFile
        }
    }
}

AfterAll {
    $env:NEXUSFLEET_HOME = $savedUserFolder
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'Save-NexusUserInventory' {
    BeforeEach {
        $env:NEXUSFLEET_HOME = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid())
    }

    It 'records a host with its jump host and jump key, and leaves them out for a direct host' {
        $path = Save-NexusUserInventory -HostInfo @(
            (Get-TestHost -Name 'node-az01' -Address '10.1.0.4' -JumpHost 'azureuser@bastion.example.com:22' -JumpKeyFile '/keys/jump')
            (Get-TestHost -Name 'node-lan01' -Address '192.168.0.50')
        )

        $saved = (Get-Content -LiteralPath $path -Raw | ConvertFrom-Json).hosts
        $saved[0].jumpHost | Should -Be 'azureuser@bastion.example.com:22'
        $saved[0].jumpKeyFile | Should -Be '/keys/jump'
        $saved[1].PSObject.Properties.Name | Should -Not -Contain 'jumpHost'
        $saved[1].PSObject.Properties.Name | Should -Not -Contain 'jumpKeyFile'
    }

    It 'gives back exactly the same hosts when they are imported again (#320)' {
        $file = Join-Path -Path $TestDrive -ChildPath 'all-fields.json'
        @{ defaults = @{ user = 'fleet' }; hosts = @(
                @{ name = 'node-plain'; address = '10.0.0.1' }
                @{ name = 'node-forward'; address = 'home.example.com'; port = 2222; agentUrl = 'http://192.168.0.7:9100'; role = 'web' }
                @{ name = 'node-out'; address = '10.0.0.3'; reach = 'outbound'; location = 'school' }
                @{ name = 'node-jump'; address = '10.0.0.4'; keyFile = '/keys/a'; jumpHost = 'ops@jump.example.com:2200'; jumpKeyFile = '/keys/jump' }
            )
        } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $file
        $hosts = @(Import-NexusInventory -Path $file)
        $null = Save-NexusUserInventory -HostInfo $hosts

        $again = @(Import-NexusInventory)

        $again | Should -HaveCount 4
        for ($i = 0; $i -lt 4; $i++) {
            foreach ($property in $hosts[$i].PSObject.Properties.Name) {
                $again[$i].$property | Should -Be $hosts[$i].$property -Because "$property of $($hosts[$i].Name) must survive saving"
            }
        }
    }

    It 'does not record the default agentUrl, so a later change of Agent.Port or TLS still counts (#320)' {
        $default = Get-TestHost -Name 'node-a' -Address '10.0.0.5'
        $default.AgentUrl = 'http://10.0.0.5:9100'
        $path = Save-NexusUserInventory -HostInfo $default

        Get-Content -LiteralPath $path -Raw | Should -Not -Match 'agentUrl'
    }

    It 'keeps a host direct and without a jump host when the file has other defaults' {
        $null = New-Item -Path $env:NEXUSFLEET_HOME -ItemType Directory
        Set-Content -LiteralPath (Join-Path -Path $env:NEXUSFLEET_HOME -ChildPath 'inventory.json') `
            -Value '{ "defaults": { "reach": "outbound", "jumpHost": "ops@jump.example.com", "keyFile": "/keys/other" }, "hosts": [] }'
        $null = Save-NexusUserInventory -HostInfo (Get-TestHost -Name 'node-a' -Address '10.0.0.5')

        $saved = Import-NexusInventory
        $saved.Reach | Should -Be 'direct'
        $saved.JumpHost | Should -BeNullOrEmpty
        $saved.KeyFile | Should -BeNullOrEmpty
    }

    It 'replaces an entry you wrote by hand with other upper and lower case (#321)' {
        $null = New-Item -Path $env:NEXUSFLEET_HOME -ItemType Directory
        Set-Content -LiteralPath (Join-Path -Path $env:NEXUSFLEET_HOME -ChildPath 'inventory.json') -Value '{ "Hosts": [ { "Name": "node-a", "Address": "10.0.0.9", "User": "tom" } ] }'
        $null = Save-NexusUserInventory -HostInfo (Get-TestHost -Name 'node-a' -Address '10.0.0.5')

        (Import-NexusInventory).Address | Should -Be '10.0.0.5'
    }

    It 'keeps the same private address behind another jump host, and replaces it behind the same one' {
        $null = Save-NexusUserInventory -HostInfo (Get-TestHost -Name 'node-ams' -Address '10.0.0.4' -JumpHost 'ops@jump.ams.example.com:22')
        $null = Save-NexusUserInventory -HostInfo (Get-TestHost -Name 'node-fra' -Address '10.0.0.4' -JumpHost 'ops@jump.fra.example.com:22')
        $path = Save-NexusUserInventory -HostInfo (Get-TestHost -Name 'node-ams2' -Address '10.0.0.4' -JumpHost 'ops@jump.ams.example.com:22')

        $saved = (Get-Content -LiteralPath $path -Raw | ConvertFrom-Json).hosts
        $saved.name | Should -Be @('node-fra', 'node-ams2')
    }
}
