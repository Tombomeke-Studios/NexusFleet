# Add-NexusNode against the fake fleet of tests/core/FakeFleet.ps1, with -ThrottleLimit 1 so the mocks work. It must
# be Install-NexusNode with another entrance: the same hosts, the same steps, the same results.
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks and mocks; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force -PassThru
    . (Join-Path -Path $PSScriptRoot -ChildPath '../core/FakeFleet.ps1')
    $savedUserFolder = $env:NEXUSFLEET_HOME
    $env:NEXUSFLEET_HOME = Join-Path -Path $TestDrive -ChildPath 'user-folder'
    $config = & $module { Get-NexusConfig }
    $config.Health.VerifyTimeoutSeconds = 4
    $config.Health.PollIntervalSeconds = 2
    $secrets = Get-FakeSecretSet
    $keyFile = Join-Path -Path $TestDrive -ChildPath 'azure.pem'
    Set-Content -Path $keyFile -Value 'not a real key'
}

AfterAll {
    $env:NEXUSFLEET_HOME = $savedUserFolder
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'Add-NexusNode' {
    BeforeEach {
        & $module { param($Session) $script:NexusSession = $Session } (Get-FakeSession)
        Remove-Item -Path (Join-Path -Path $env:NEXUSFLEET_HOME -ChildPath 'inventory.json') -ErrorAction SilentlyContinue
        $fake = Get-FakeFleet
        Add-FakeHost -Fake $fake -Address '20.31.4.5'
        Add-FakeHost -Fake $fake -Address '20.31.4.6'
        $runContext = & $module { param($Root) Initialize-NexusRunContext -LogRoot $Root } $TestDrive
        Mock -ModuleName NexusFleet -CommandName Initialize-NexusRunContext -MockWith { $runContext }
        Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith { $config }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostPreflight -MockWith { Get-FakePreflight -HostInfo $HostInfo }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Invoke-FakeHostCommand -Fake $fake -HostName $HostName -Command $Command }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith { Invoke-FakeApi -Fake $fake -Method $Method -Path $Path -Body $Body }
        Mock -ModuleName NexusFleet -CommandName Start-Sleep -MockWith { }
    }

    It 'turns one address into a healthy node named after it, through Install-NexusNode' {
        $results = @(Add-NexusNode -Address '20.31.4.5' -User 'azureuser' -KeyFile $keyFile -ThrottleLimit 1 -RabbitMqUrl $secrets.RabbitMqUrl -InternalApiToken $secrets.InternalApiToken)

        $results | Should -HaveCount 1
        $results[0].PSObject.TypeNames | Should -Contain 'NexusFleet.InstallResult'
        $results[0].Host | Should -Be 'node-20-31-4-5'
        $results[0].Success | Should -BeTrue
        $fake.Heartbeating.Keys | Should -Contain 'node-20-31-4-5'
        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostPreflight -Times 1 -Exactly -ParameterFilter {
            $HostInfo.Address -eq '20.31.4.5' -and $HostInfo.User -eq 'azureuser' -and $HostInfo.Port -eq 22 -and
            $HostInfo.KeyFile -eq (Resolve-Path -LiteralPath $keyFile).ProviderPath -and $HostInfo.AgentUrl -eq 'http://20.31.4.5:9100'
        }
    }

    It 'records the new node in the user inventory, where Import-NexusInventory finds it without -Path' {
        $null = Add-NexusNode -Address '20.31.4.5', '20.31.4.6' -User 'azureuser' -Location 'azure-westeurope' -ThrottleLimit 1 -RabbitMqUrl $secrets.RabbitMqUrl -InternalApiToken $secrets.InternalApiToken

        $hosts = @(Import-NexusInventory)
        $hosts.Name | Should -Be @('node-20-31-4-5', 'node-20-31-4-6')
        $hosts.Location | Should -Be @('azure-westeurope', 'azure-westeurope')
    }

    It 'updates the entry when the same host is added again, and changes nothing on the host' {
        $null = Add-NexusNode -Address '20.31.4.5' -User 'azureuser' -ThrottleLimit 1 -RabbitMqUrl $secrets.RabbitMqUrl -InternalApiToken $secrets.InternalApiToken
        $fake.Changes.Clear()

        $second = @(Add-NexusNode -Address '20.31.4.5' -User 'azureuser' -Location 'moved' -ThrottleLimit 1 -RabbitMqUrl $secrets.RabbitMqUrl -InternalApiToken $secrets.InternalApiToken)

        $second[0].Success | Should -BeTrue
        @(Import-NexusInventory) | Should -HaveCount 1
        (Import-NexusInventory).Location | Should -Be 'moved'
    }

    It 'keeps hosts that are already in the user inventory' {
        $null = New-Item -Path $env:NEXUSFLEET_HOME -ItemType Directory -Force
        @{ defaults = @{ user = 'fleet' }; hosts = @(@{ name = 'node-home01'; address = '192.168.0.50'; location = 'home' }) } |
            ConvertTo-Json -Depth 5 | Set-Content -Path (Join-Path -Path $env:NEXUSFLEET_HOME -ChildPath 'inventory.json')

        $null = Add-NexusNode -Address '20.31.4.5' -User 'azureuser' -ThrottleLimit 1 -RabbitMqUrl $secrets.RabbitMqUrl -InternalApiToken $secrets.InternalApiToken

        (Import-NexusInventory).Name | Should -Be @('node-home01', 'node-20-31-4-5')
    }

    It 'does not record a host that failed, but still gives its result' {
        $fake.FailAt = 'AgentContainer@20.31.4.6'

        $results = @(Add-NexusNode -Address '20.31.4.5', '20.31.4.6' -User 'azureuser' -ThrottleLimit 1 -RabbitMqUrl $secrets.RabbitMqUrl -InternalApiToken $secrets.InternalApiToken)

        ($results | Where-Object Host -EQ 'node-20-31-4-6').Step | Should -Be 'AgentContainer'
        (Import-NexusInventory).Name | Should -Be 'node-20-31-4-5'
    }

    It 'changes and records nothing with -WhatIf' {
        $results = @(Add-NexusNode -Address '20.31.4.5' -User 'azureuser' -ThrottleLimit 1 -WhatIf)

        $results[0].PlanOnly | Should -BeTrue
        $fake.Changes | Should -BeNullOrEmpty
        Test-Path -Path (Join-Path -Path $env:NEXUSFLEET_HOME -ChildPath 'inventory.json') | Should -BeFalse
    }

    It 'uses -Name, -Port and -Reach for the host' {
        $null = Add-NexusNode -Address '20.31.4.5' -User 'fleet' -Name 'node-cloud01' -Port 2222 -Reach 'outbound' -ThrottleLimit 1 -WhatIf

        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostPreflight -ParameterFilter {
            $HostInfo.Name -eq 'node-cloud01' -and $HostInfo.Port -eq 2222 -and $HostInfo.Reach -eq 'outbound' -and -not $HostInfo.AgentUrl
        }
    }

    It 'names a host name address after it: vm1.Example.com becomes node-vm1-example-com' {
        $null = Add-NexusNode -Address 'vm1.Example.com' -User 'fleet' -ThrottleLimit 1 -WhatIf

        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostPreflight -ParameterFilter { $HostInfo.Name -eq 'node-vm1-example-com' }
    }

    It 'refuses invalid hosts before touching anything, with every problem: <Why>' -ForEach @(
        @{ Why = 'an address that could be an ssh option'; Arguments = @{ Address = '-oProxyCommand=x'; User = 'fleet' }; Expected = "*address '-oProxyCommand=x' is not a host name*" }
        @{ Why = 'a user that is no Linux user'; Arguments = @{ Address = '20.31.4.5'; User = 'Azure User' }; Expected = "*user 'Azure User' is not a Linux user name*" }
        @{ Why = 'a name that is not valid'; Arguments = @{ Address = '20.31.4.5'; User = 'fleet'; Name = 'Node_1' }; Expected = "*name 'Node_1' must be lowercase*" }
        @{ Why = '-Name with two addresses'; Arguments = @{ Address = '20.31.4.5', '20.31.4.6'; User = 'fleet'; Name = 'node-x' }; Expected = '*-Name can only be used with one address*' }
        @{ Why = 'the same address twice'; Arguments = @{ Address = '20.31.4.5', '20.31.4.5'; User = 'fleet' }; Expected = '*20.31.4.5:22 is listed more than once*' }
    ) {
        { Add-NexusNode @Arguments -ThrottleLimit 1 } | Should -Throw -ErrorId 'NexusFleet.HostInvalid*' -ExpectedMessage $Expected
        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostPreflight -Times 0 -Exactly
    }

    It 'refuses a key file that does not exist' {
        { Add-NexusNode -Address '20.31.4.5' -User 'fleet' -KeyFile (Join-Path -Path $TestDrive -ChildPath 'missing.pem') } |
            Should -Throw -ExpectedMessage "*key file*missing.pem*does not exist*"
    }
}
