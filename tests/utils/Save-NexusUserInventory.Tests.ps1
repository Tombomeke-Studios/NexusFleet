[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/Get-NexusUserFolder.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/Save-NexusUserInventory.ps1')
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

    It 'keeps the same private address behind another jump host, and replaces it behind the same one' {
        $null = Save-NexusUserInventory -HostInfo (Get-TestHost -Name 'node-ams' -Address '10.0.0.4' -JumpHost 'ops@jump.ams.example.com:22')
        $null = Save-NexusUserInventory -HostInfo (Get-TestHost -Name 'node-fra' -Address '10.0.0.4' -JumpHost 'ops@jump.fra.example.com:22')
        $path = Save-NexusUserInventory -HostInfo (Get-TestHost -Name 'node-ams2' -Address '10.0.0.4' -JumpHost 'ops@jump.ams.example.com:22')

        $saved = (Get-Content -LiteralPath $path -Raw | ConvertFrom-Json).hosts
        $saved.name | Should -Be @('node-fra', 'node-ams2')
    }
}
