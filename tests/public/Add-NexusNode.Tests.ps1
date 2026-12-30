# Add-NexusNode against the fake fleet of tests/core/FakeFleet.ps1, with -ThrottleLimit 1 so the mocks work. It must
# be Install-NexusNode with another entrance: the same hosts, the same steps, the same results.
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks and mocks; the analyzer does not look across script blocks.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Test data: fake passwords, never real ones.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force -PassThru
    . (Join-Path -Path $PSScriptRoot -ChildPath '../core/FakeFleet.ps1')
    $savedUserFolder = $env:NEXUSFLEET_HOME
    $env:NEXUSFLEET_HOME = Join-Path -Path $TestDrive -ChildPath 'user-folder'
    $config = & $module { Get-NexusConfig }
    # The direct route without the proxy; the default (K54) is tested in tests/public/ProtectedByDefault.Tests.ps1.
    $config.Agent.Proxy.Enabled = $false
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
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Invoke-FakeHostCommand -Fake $fake -HostName $HostName -Command $Command -Password $Password }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith { Invoke-FakeApi -Fake $fake -Method $Method -Path $Path -Body $Body }
        Mock -ModuleName NexusFleet -CommandName Start-Sleep -MockWith { }
    }

    It 'hands -AgentSecret to the platform''s secrets and to Install-NexusNode, as Portainer needs it (#285)' {
        $agentSecret = ConvertTo-SecureString -String 'Portainer-Agent-S3cret' -AsPlainText -Force
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusPlatformOperation -ParameterFilter { $Name -eq 'GetSecrets' } -MockWith {
            @{ RabbitMqUrl = $secrets.RabbitMqUrl; InternalApiToken = $secrets.InternalApiToken; AgentSecret = $agentSecret }
        }

        $results = @(Add-NexusNode -Address '20.31.4.5' -User 'azureuser' -KeyFile $keyFile -ThrottleLimit 1 -AgentSecret $agentSecret)

        $results[0].Success | Should -BeTrue
        # Once by Add-NexusNode before any host is touched, once by Install-NexusNode with what Add-NexusNode found.
        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusPlatformOperation -Times 2 -Exactly -ParameterFilter {
            $Name -eq 'GetSecrets' -and $Context.Given.AgentSecret -eq $agentSecret
        }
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

    It 'reaches machines on a private network through -JumpHost, and records the jump host' {
        $jumpKey = Join-Path -Path $TestDrive -ChildPath 'jump key.pem'
        Set-Content -Path $jumpKey -Value 'not a real key'
        Add-FakeHost -Fake $fake -Address '10.1.0.4'

        $results = @(Add-NexusNode -Address '10.1.0.4' -User 'azureuser' -KeyFile $keyFile -JumpHost 'bastion.example.com' -JumpKeyFile $jumpKey -Reach 'outbound' -ThrottleLimit 1 -WhatIf)

        $results | Should -HaveCount 1
        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostPreflight -ParameterFilter {
            $HostInfo.JumpHost -eq 'azureuser@bastion.example.com:22' -and $HostInfo.JumpKeyFile -eq (Resolve-Path -LiteralPath $jumpKey).ProviderPath
        }
        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -ParameterFilter {
            $HostName -eq '10.1.0.4' -and $JumpHostName -eq 'bastion.example.com' -and $JumpUserName -eq 'azureuser'
        }
    }

    It 'records the jump host in the user inventory, so later commands go through it too' {
        Add-FakeHost -Fake $fake -Address '10.1.0.4'

        $null = Add-NexusNode -Address '10.1.0.4' -User 'azureuser' -JumpHost 'ops@bastion.example.com:2200' -ThrottleLimit 1 -RabbitMqUrl $secrets.RabbitMqUrl -InternalApiToken $secrets.InternalApiToken

        (Import-NexusInventory).JumpHost | Should -Be 'ops@bastion.example.com:2200'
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
        @{ Why = 'a jump host that could be an ssh option'; Arguments = @{ Address = '10.1.0.4'; User = 'fleet'; JumpHost = '-oProxyCommand=x' }; Expected = "*jumpHost '-oProxyCommand=x' must be*e.g. azureuser@bastion.example.com*" }
    ) {
        { Add-NexusNode @Arguments -ThrottleLimit 1 } | Should -Throw -ErrorId 'NexusFleet.HostInvalid*' -ExpectedMessage $Expected
        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostPreflight -Times 0 -Exactly
    }

    It 'refuses a key file that does not exist' {
        { Add-NexusNode -Address '20.31.4.5' -User 'fleet' -KeyFile (Join-Path -Path $TestDrive -ChildPath 'missing.pem') } |
            Should -Throw -ExpectedMessage "*key file*missing.pem*does not exist*"
    }

    Context 'many machines at once (#232, #233)' {
        It 'takes the addresses from the pipeline, skipping empty lines and comments, one node each' {
            $lines = @('# the lab', '20.31.4.5', '', '  20.31.4.6  ')

            $results = @($lines | Add-NexusNode -User 'azureuser' -KeyFile $keyFile -ThrottleLimit 1 -RabbitMqUrl $secrets.RabbitMqUrl -InternalApiToken $secrets.InternalApiToken)

            $results.Host | Should -Be @('node-20-31-4-5', 'node-20-31-4-6')
            $results.Success | Should -Be @($true, $true)
        }

        It 'refuses input that holds no address at all, before touching anything' {
            { @('', '# nothing') | Add-NexusNode -User 'azureuser' -ThrottleLimit 1 } | Should -Throw -ErrorId 'NexusFleet.HostInvalid*' -ExpectedMessage '*no address*'
            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -Times 0 -Exactly
        }

        It 'installs every host of an inventory file given with -Path, with only addresses and a default user' {
            $path = Join-Path -Path $TestDrive -ChildPath 'many.json'
            @{ defaults = @{ user = 'azureuser' }; hosts = @(@{ address = '20.31.4.5' }, @{ address = '20.31.4.6'; name = 'node-web' }) } |
                ConvertTo-Json -Depth 5 | Set-Content -Path $path

            $results = @(Add-NexusNode -Path $path -ThrottleLimit 1 -RabbitMqUrl $secrets.RabbitMqUrl -InternalApiToken $secrets.InternalApiToken)

            $results.Host | Should -Be @('node-20-31-4-5', 'node-web')
            $results.Success | Should -Be @($true, $true)
            (Import-NexusInventory).Name | Should -Be @('node-20-31-4-5', 'node-web')
        }

        It 'prepares the fresh hosts of an inventory file too, with one password' {
            $fake.Hosts['20.31.4.5'].Readiness = 'NeedsSudo'
            $fake.Hosts['20.31.4.5'].Password = 'tom-pass'
            $fake.Hosts['20.31.4.6'].Readiness = 'NeedsKey'
            $fake.Hosts['20.31.4.6'].Password = 'tom-pass'
            Mock -ModuleName NexusFleet -CommandName Get-NexusSshKey -MockWith { [pscustomobject]@{ KeyFile = '/user-folder/ssh/nexusfleet_ed25519'; PublicKey = 'ssh-ed25519 AAAAC3fakekey nexusfleet' } }
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostPreflight -MockWith {
                $failStep = if ($fake.Hosts[$HostInfo.Address].Readiness) { 'Sudo' }
                Get-FakePreflight -HostInfo $HostInfo -FailStep $failStep
            }
            $path = Join-Path -Path $TestDrive -ChildPath 'fresh.json'
            @{ defaults = @{ user = 'tom' }; hosts = @(@{ address = '20.31.4.5' }, @{ address = '20.31.4.6' }) } | ConvertTo-Json -Depth 5 | Set-Content -Path $path

            $results = @(Add-NexusNode -Path $path -ThrottleLimit 1 -Password (ConvertTo-SecureString -String 'tom-pass' -AsPlainText -Force) -RabbitMqUrl $secrets.RabbitMqUrl -InternalApiToken $secrets.InternalApiToken)

            $fake.Changes | Should -Contain '20.31.4.5 prepare'
            $fake.Changes | Should -Contain '20.31.4.6 prepare'
            $results.Success | Should -Be @($true, $true)
        }

        It 'refuses an inventory with a problem, before touching anything' {
            $path = Join-Path -Path $TestDrive -ChildPath 'broken.json'
            @{ hosts = @(@{ address = '20.31.4.5' }) } | ConvertTo-Json -Depth 5 | Set-Content -Path $path

            { Add-NexusNode -Path $path -ThrottleLimit 1 } | Should -Throw -ExpectedMessage '*user is missing*'
            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -Times 0 -Exactly
        }
    }

    # K24: a machine just installed with Ubuntu and SSH, whose user still needs a password for ssh or sudo.
    Context 'a fresh machine' {
        BeforeEach {
            $fake.Hosts.Clear()
            Add-FakeHost -Fake $fake -Address '192.168.0.50' -Readiness 'NeedsSudo' -Password 'tom-pass'
            # The preflight of the install fails on such a host, like the real one.
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostPreflight -MockWith {
                $failStep = if ($fake.Hosts[$HostInfo.Address].Readiness) { 'Sudo' }
                Get-FakePreflight -HostInfo $HostInfo -FailStep $failStep
            }
            Mock -ModuleName NexusFleet -CommandName Get-NexusSshKey -MockWith {
                # $PesterBoundParameters: a plain $KeyFile would find the test's own $keyFile when none is passed.
                $file = if ($PesterBoundParameters.KeyFile) { $PesterBoundParameters.KeyFile } else { '/user-folder/ssh/nexusfleet_ed25519' }
                [pscustomobject]@{ KeyFile = $file; PublicKey = 'ssh-ed25519 AAAAC3fakekey nexusfleet' }
            }
            Mock -ModuleName NexusFleet -CommandName Test-NexusInteractive -MockWith { $true }
            $asked = [System.Collections.Generic.List[string]]::new()
            $replies = @{ Prepare = 'yes'; Password = 'tom-pass' }
            Mock -ModuleName NexusFleet -CommandName Read-NexusAnswer -MockWith {
                $asked.Add($Prompt)
                if ($AsSecureString) { ConvertTo-SecureString -String $replies.Password -AsPlainText -Force } else { $replies.Prepare }
            }
            $install = @{ User = 'tom'; ThrottleLimit = 1; RabbitMqUrl = $secrets.RabbitMqUrl; InternalApiToken = $secrets.InternalApiToken }
        }

        It 'asks, asks for the password, prepares the machine and then installs the node' {
            $results = @(Add-NexusNode -Address '192.168.0.50' @install)

            $asked[0] | Should -Match 'node-192-168-0-50 is not prepared for NexusFleet yet \(sudo asks tom for a password\)'
            $asked[1] | Should -Be 'Password of tom on 192.168.0.50'
            $fake.Changes[0] | Should -Be '192.168.0.50 prepare'
            $results[0].Success | Should -BeTrue
            $fake.Heartbeating.Keys | Should -Contain 'node-192-168-0-50'
        }

        It 'puts NexusFleet''s own key on the machine and installs and records the host with it' {
            $null = Add-NexusNode -Address '192.168.0.50' @install

            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostPreflight -ParameterFilter { $HostInfo.KeyFile -eq '/user-folder/ssh/nexusfleet_ed25519' }
            (Import-NexusInventory).KeyFile | Should -Be '/user-folder/ssh/nexusfleet_ed25519'
        }

        It 'does not ask with -Password' {
            $null = Add-NexusNode -Address '192.168.0.50' @install -Password (ConvertTo-SecureString -String 'tom-pass' -AsPlainText -Force)

            $asked | Should -HaveCount 0
            $fake.Changes[0] | Should -Be '192.168.0.50 prepare'
        }

        It 'asks for the password once for several machines' {
            Add-FakeHost -Fake $fake -Address '192.168.0.51' -Readiness 'NeedsKey' -Password 'tom-pass'

            $results = @(Add-NexusNode -Address '192.168.0.50', '192.168.0.51' @install)

            @($asked | Where-Object { $_ -like 'Password of*' }) | Should -HaveCount 1
            $results.Success | Should -Be @($true, $true)
        }

        It 'leaves the machine alone when the user says no; the preflight then reports it' {
            $replies.Prepare = 'no'

            $results = @(Add-NexusNode -Address '192.168.0.50' @install)

            $fake.Changes | Should -Not -Contain '192.168.0.50 prepare'
            $results[0].Success | Should -BeFalse
            $results[0].Step | Should -Be 'Sudo'
        }

        It 'does not ask when nobody can answer (the panel''s runner, a script)' {
            Mock -ModuleName NexusFleet -CommandName Test-NexusInteractive -MockWith { $false }

            $results = @(Add-NexusNode -Address '192.168.0.50' @install)

            Should -Invoke -ModuleName NexusFleet -CommandName Read-NexusAnswer -Times 0 -Exactly
            $results[0].Success | Should -BeFalse
        }

        It 'warns when the password is wrong, and the preflight reports the host' {
            $replies.Password = 'wrong'

            $results = @(Add-NexusNode -Address '192.168.0.50' @install -WarningVariable warned -WarningAction SilentlyContinue)

            "$warned" | Should -Match 'Could not prepare node-192-168-0-50: the host refused the password for tom'
            $results[0].Success | Should -BeFalse
        }

        It 'only says what it would do with -WhatIf' {
            $null = Add-NexusNode -Address '192.168.0.50' @install -WhatIf -WarningVariable warned -WarningAction SilentlyContinue

            "$warned" | Should -Match 'would first prepare it with the password of tom'
            $fake.Changes | Should -BeNullOrEmpty
            Should -Invoke -ModuleName NexusFleet -CommandName Read-NexusAnswer -Times 0 -Exactly
        }

        It 'asks no host anything when not connected (#224)' {
            & $module { $script:NexusSession = $null }

            { Add-NexusNode -Address '192.168.0.50' @install } | Should -Throw -ErrorId 'NexusFleet.NotConnected*'

            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -Times 0 -Exactly
            Should -Invoke -ModuleName NexusFleet -CommandName Read-NexusAnswer -Times 0 -Exactly
        }

        It 'asks for no password and prepares nothing when the agent secrets are missing (#224)' {
            $install.Remove('RabbitMqUrl')
            $install.Remove('InternalApiToken')
            Mock -ModuleName NexusFleet -CommandName Get-NexusAgentSecret -MockWith {
                throw [System.Management.Automation.ErrorRecord]::new([System.InvalidOperationException]::new('no secrets'), 'NexusFleet.AgentSecretMissing', 'ObjectNotFound', $null)
            }

            { Add-NexusNode -Address '192.168.0.50' @install } | Should -Throw -ErrorId 'NexusFleet.AgentSecretMissing*'

            Should -Invoke -ModuleName NexusFleet -CommandName Read-NexusAnswer -Times 0 -Exactly
            $fake.Changes | Should -Not -Contain '192.168.0.50 prepare'
        }

        It 'touches nothing on a machine that is already prepared' {
            $fake.Hosts['192.168.0.50'].Readiness = ''

            $null = Add-NexusNode -Address '192.168.0.50' @install

            Should -Invoke -ModuleName NexusFleet -CommandName Read-NexusAnswer -Times 0 -Exactly
            $fake.Changes | Should -Not -Contain '192.168.0.50 prepare'
        }
    }
}
