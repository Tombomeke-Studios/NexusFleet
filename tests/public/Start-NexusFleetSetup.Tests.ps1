# Start-NexusFleetSetup only calls other cmdlets, so every one of them is mocked here, and the person at the keyboard
# is Read-NexusAnswer, mocked with a list of answers per question. A question without an answer fails the test, so
# every test also proves which questions are asked.
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach/It are used in It blocks and mocks; the analyzer does not look across script blocks.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Test data: fake secrets, never real ones.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force -PassThru

    $token = ConvertTo-SecureString -String 'nxi_SetupTestToken' -AsPlainText -Force
    $secret = ConvertTo-SecureString -String 'setup-secret' -AsPlainText -Force
    $config = @{
        Api    = @{ BaseUrl = 'https://panel.test'; AllowUnencryptedHttp = $false }
        Broker = @{ Host = 'panel.test'; Port = 5672 }
        Agent  = @{ Port = 9100 }
    }

    # The answers of a happy run; a test changes the ones it needs. Each value is the list of answers to that
    # question, given in order.
    function Get-HappyAnswer {
        @{
            'Address of the panel'   = @('https://panel.test')
            'API token'              = @($token)
            'Store the token'        = @('yes')
            "Where is NexusInfra's"  = @('type', 'type')
            'Broker user'            = @('nexusinfra')
            'Broker password'        = @($secret)
            'INTERNAL_API_TOKEN'     = @($secret)
            'Store these secrets'    = @('yes')
            'Address of the machine' = @('20.31.4.5')
            'SSH user'               = @('azureuser')
            'SSH port'               = @('22')
            'SSH private key'        = @('')
            'Node name'              = @('node-20-31-4-5')
            'Location'               = @('azure')
            'How does the panel'     = @('direct')
            'Add another machine'    = @('no')
            'Install now'            = @('yes')
            'Save these machines'    = @('yes')
        }
    }

    # Turns the answers into one queue per question, for the mock of Read-NexusAnswer.
    function Initialize-Answer {
        param([hashtable]$Answer)
        $queues.Clear()
        foreach ($key in $Answer.Keys) {
            $queues[$key] = [System.Collections.Generic.Queue[object]]::new()
            foreach ($value in $Answer[$key]) {
                $queues[$key].Enqueue($value)
            }
        }
    }

    $queues = @{}
    $messages = [System.Collections.Generic.List[string]]::new()
}

AfterAll {
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'Start-NexusFleetSetup' {
    BeforeEach {
        Initialize-Answer -Answer (Get-HappyAnswer)
        $messages.Clear()
        $checkCount = @{ Value = 0 }

        Mock -ModuleName NexusFleet -CommandName Read-NexusAnswer -MockWith {
            foreach ($key in $queues.Keys) {
                if ($Prompt -like "$key*") {
                    if ($queues[$key].Count -eq 0) {
                        throw "no answer left for the question: $Prompt"
                    }
                    return $queues[$key].Dequeue()
                }
            }
            throw "unexpected question: $Prompt"
        }
        Mock -ModuleName NexusFleet -CommandName Write-NexusSetupMessage -MockWith { $messages.Add($Message) }
        Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith { $config }
        Mock -ModuleName NexusFleet -CommandName Test-NexusSetupRequirement -MockWith {
            [pscustomobject]@{ Name = 'PowerShell'; Passed = $true; Detail = 'PowerShell 7.6'; Fix = 'Fix: install PowerShell' }
            [pscustomobject]@{ Name = 'ssh client'; Passed = $true; Detail = 'ssh found'; Fix = 'Fix: install ssh' }
        }
        Mock -ModuleName NexusFleet -CommandName Test-NexusSecretStorage -MockWith { $true }
        # Its own questions are tested in tests/utils/Set-NexusSetupProtection.Tests.ps1.
        Mock -ModuleName NexusFleet -CommandName Set-NexusSetupProtection -MockWith { $Config }
        Mock -ModuleName NexusFleet -CommandName Connect-NexusFleet -MockWith {
            [pscustomobject]@{ PSTypeName = 'NexusFleet.Connection'; BaseUrl = $BaseUrl; User = 'admin@example.com' }
        }
        Mock -ModuleName NexusFleet -CommandName Set-NexusAgentSecret -MockWith { }
        Mock -ModuleName NexusFleet -CommandName Test-NexusHost -MockWith {
            [pscustomobject]@{ PSTypeName = 'NexusFleet.PreflightResult'; Host = $InputObject[0].Name; Success = $true; Checks = @() }
        }
        Mock -ModuleName NexusFleet -CommandName Install-NexusNode -MockWith {
            $plan = [bool]$PesterBoundParameters['WhatIf']
            foreach ($item in $InputObject) {
                $outcome = if ($plan) { 'WouldApply' } else { 'Applied' }
                [pscustomobject]@{
                    PSTypeName = 'NexusFleet.InstallResult'
                    Host       = $item.Name
                    Success    = $true
                    PlanOnly   = $plan
                    Step       = $null
                    Error      = $null
                    Steps      = @([pscustomobject]@{ Step = 'Docker'; Outcome = $outcome })
                }
            }
        }
        Mock -ModuleName NexusFleet -CommandName Get-NexusFleetStatus -MockWith {
            [pscustomobject]@{ PSTypeName = 'NexusFleet.NodeStatus'; Name = 'node-20-31-4-5'; Ok = $true; Health = 'healthy' }
        }
        Mock -ModuleName NexusFleet -CommandName Get-NexusUserFolder -MockWith { $TestDrive }
        Mock -ModuleName NexusFleet -CommandName Save-NexusUserInventory -MockWith { Join-Path -Path $TestDrive -ChildPath 'inventory.json' }
        Mock -ModuleName NexusFleet -CommandName Get-NexusHostReadiness -MockWith { [pscustomobject]@{ Host = $HostInfo.Name; State = 'Ready'; KeyFile = $null } }
        Mock -ModuleName NexusFleet -CommandName Get-NexusSshKey -MockWith {
            $file = if ($PesterBoundParameters.KeyFile) { $PesterBoundParameters.KeyFile } else { '/user-folder/ssh/nexusfleet_ed25519' }
            [pscustomobject]@{ KeyFile = $file; PublicKey = 'ssh-ed25519 AAAAC3fakekey nexusfleet' }
        }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostBootstrap -MockWith {
            [pscustomobject]@{ PSTypeName = 'NexusFleet.BootstrapResult'; Host = $HostInfo.Name; Success = $true; Changed = $true; Detail = 'key added; sudo without a password set up'; Error = $null }
        }
    }

    It 'goes from nothing to a healthy node, only through the existing cmdlets (the happy path)' {
        $status = @(Start-NexusFleetSetup)

        $status | Should -HaveCount 1
        $status[0].Health | Should -Be 'healthy'
        Should -Invoke -ModuleName NexusFleet -CommandName Connect-NexusFleet -Times 1 -Exactly -ParameterFilter {
            $BaseUrl -eq 'https://panel.test' -and $Token -is [securestring] -and $Save -and -not $AllowUnencryptedHttp
        }
        Should -Invoke -ModuleName NexusFleet -CommandName Set-NexusAgentSecret -Times 1 -Exactly -ParameterFilter { $BrokerUser -eq 'nexusinfra' }
        Should -Invoke -ModuleName NexusFleet -CommandName Test-NexusHost -Times 1 -Exactly -ParameterFilter {
            $InputObject[0].Address -eq '20.31.4.5' -and $InputObject[0].User -eq 'azureuser' -and $InputObject[0].Location -eq 'azure' -and $InputObject[0].AgentUrl -eq 'http://20.31.4.5:9100'
        }
        Should -Invoke -ModuleName NexusFleet -CommandName Install-NexusNode -Times 1 -Exactly -ParameterFilter { $PesterBoundParameters['WhatIf'] }
        Should -Invoke -ModuleName NexusFleet -CommandName Install-NexusNode -Times 1 -Exactly -ParameterFilter {
            -not $PesterBoundParameters['WhatIf'] -and $InputObject[0].Name -eq 'node-20-31-4-5' -and
            [System.Net.NetworkCredential]::new('', $RabbitMqUrl).Password -eq 'amqp://nexusinfra:setup-secret@panel.test:5672'
        }
        Should -Invoke -ModuleName NexusFleet -CommandName Save-NexusUserInventory -Times 1 -Exactly -ParameterFilter { $HostInfo[0].Name -eq 'node-20-31-4-5' }
        $messages | Should -Contain '    Docker: will be done'
        $messages | Should -Contain '  node-20-31-4-5: a healthy node.'
    }

    Context 'the safe route (K52)' {
        AfterEach {
            & $module { $script:NexusSession = $null }
        }

        It 'offers to protect the nodes once, before the first direct machine is checked, and goes on with the new config' {
            Mock -ModuleName NexusFleet -CommandName Set-NexusSetupProtection -MockWith {
                @{
                    Api = $config.Api; Broker = $config.Broker
                    Agent = @{ Port = 9100; Proxy = @{ Enabled = $true; Port = 9101; Tls = @{ Enabled = $true } } }
                }
            }
            $answers = Get-HappyAnswer
            foreach ($question in 'Address of the machine', 'SSH user', 'SSH port', 'SSH private key', 'Node name', 'Location', 'How does the panel') {
                $answers[$question] = @($answers[$question]) * 2
            }
            $answers['Address of the machine'] = @('20.31.4.5', '20.31.4.6')
            $answers['Node name'] = @('node-a', 'node-b')
            $answers['Add another machine'] = @('yes', 'no')
            Initialize-Answer -Answer $answers

            $null = Start-NexusFleetSetup

            Should -Invoke -ModuleName NexusFleet -CommandName Set-NexusSetupProtection -Times 1 -Exactly
            Should -Invoke -ModuleName NexusFleet -CommandName Test-NexusHost -Times 1 -Exactly -ParameterFilter { $InputObject[0].AgentUrl -eq 'https://20.31.4.5:9101' }
            Should -Invoke -ModuleName NexusFleet -CommandName Test-NexusHost -Times 1 -Exactly -ParameterFilter { $InputObject[0].AgentUrl -eq 'https://20.31.4.6:9101' }
        }

        It 'offers only encryption for an outbound machine' {
            $answers = Get-HappyAnswer
            $answers['How does the panel'] = @('outbound')
            Initialize-Answer -Answer $answers

            $null = Start-NexusFleetSetup

            Should -Invoke -ModuleName NexusFleet -CommandName Set-NexusSetupProtection -Times 1 -Exactly -ParameterFilter { -not $Direct }
        }

        It 'proposes <Expected> with a panel on <BaseUrl> that has <Features>' -ForEach @(
            @{ BaseUrl = 'https://panel.test'; Features = @('agent-link'); Expected = 'outbound' }
            @{ BaseUrl = 'http://panel.test:9400'; Features = @('agent-link'); Expected = 'direct' }
            @{ BaseUrl = 'https://panel.test'; Features = @(); Expected = 'direct' }
        ) {
            $config.Agent.Link = @{ Url = ''; Path = '/agent-link' }
            $session = [pscustomobject]@{ BaseUrl = $BaseUrl; PublicUrl = $BaseUrl; User = 'admin'; Features = $Features }
            & $module { param($Session) $script:NexusSession = $Session } $session
            $answers = Get-HappyAnswer
            $answers['Use the connection'] = @('yes')
            Initialize-Answer -Answer $answers

            $null = Start-NexusFleetSetup

            Should -Invoke -ModuleName NexusFleet -CommandName Read-NexusAnswer -Times 1 -Exactly -ParameterFilter { $Prompt -like 'How does the panel*' -and $Default -eq $Expected }
        }
    }

    It 'shows the Fix: sentence of a failed check, and checks again after "retry"' {
        Mock -ModuleName NexusFleet -CommandName Test-NexusHost -MockWith {
            $checkCount.Value++
            $failed = [pscustomobject]@{ Name = 'DiskSpace'; Status = 'Fail'; Detail = '500 MB free on /. Fix: free up disk space.' }
            [pscustomobject]@{ Host = $InputObject[0].Name; Success = ($checkCount.Value -gt 1); Checks = @($failed) }
        }
        $answers = Get-HappyAnswer
        $answers['Fix it and try again'] = @('retry')
        Initialize-Answer -Answer $answers

        $null = Start-NexusFleetSetup

        Should -Invoke -ModuleName NexusFleet -CommandName Test-NexusHost -Times 2 -Exactly
        $messages | Should -Contain '  FAILED  DiskSpace: 500 MB free on /. Fix: free up disk space.'
        Should -Invoke -ModuleName NexusFleet -CommandName Install-NexusNode -Times 2 -Exactly
    }

    Context 'a freshly installed machine (K24)' {
        BeforeEach {
            # Fails on Sudo until it is prepared.
            $state = @{ Prepared = $false }
            Mock -ModuleName NexusFleet -CommandName Test-NexusHost -MockWith {
                $failed = [pscustomobject]@{ Name = 'Sudo'; Status = 'Fail'; Detail = 'azureuser cannot use sudo without a password. Fix: ...' }
                [pscustomobject]@{ Host = $InputObject[0].Name; Success = $state.Prepared; Checks = @(if (-not $state.Prepared) { $failed }) }
            }
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostBootstrap -MockWith {
                $state.Prepared = $true
                [pscustomobject]@{ PSTypeName = 'NexusFleet.BootstrapResult'; Host = $HostInfo.Name; Success = $true; Changed = $true; Detail = 'key added; sudo without a password set up'; Error = $null }
            }
            $answers = Get-HappyAnswer
            $answers['Prepare it now'] = @('prepare')
            $answers['Password of azureuser'] = @((ConvertTo-SecureString -String 'login-fake' -AsPlainText -Force))
            Initialize-Answer -Answer $answers
        }

        It 'offers to prepare it, asks the password, prepares it and checks again' {
            $null = Start-NexusFleetSetup

            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostBootstrap -Times 1 -Exactly -ParameterFilter {
                $HostInfo.Address -eq '20.31.4.5' -and [System.Net.NetworkCredential]::new('', $Password).Password -eq 'login-fake' -and
                $PublicKey -eq 'ssh-ed25519 AAAAC3fakekey nexusfleet'
            }
            Should -Invoke -ModuleName NexusFleet -CommandName Test-NexusHost -Times 2 -Exactly
            ($messages -join "`n") | Should -Match 'freshly installed machine'
            $messages | Should -Contain '  Prepared: key added; sudo without a password set up.'
        }

        It 'installs and saves the machine with NexusFleet''s key' {
            $null = Start-NexusFleetSetup

            Should -Invoke -ModuleName NexusFleet -CommandName Install-NexusNode -ParameterFilter {
                -not $PesterBoundParameters['WhatIf'] -and $InputObject[0].KeyFile -eq '/user-folder/ssh/nexusfleet_ed25519'
            }
            Should -Invoke -ModuleName NexusFleet -CommandName Save-NexusUserInventory -ParameterFilter { $HostInfo[0].KeyFile -eq '/user-folder/ssh/nexusfleet_ed25519' }
        }

        It 'asks the password again after a failed attempt' {
            $calls = @{ Value = 0 }
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostBootstrap -MockWith {
                $calls.Value++
                $ok = $calls.Value -gt 1
                if ($ok) { $state.Prepared = $true }
                [pscustomobject]@{ Host = $HostInfo.Name; Success = $ok; Changed = $ok; Detail = $(if ($ok) { 'key added' }); Error = $(if (-not $ok) { 'the host refused the password for azureuser' }) }
            }
            $answers = Get-HappyAnswer
            $answers['Prepare it now'] = @('prepare', 'prepare')
            $answers['Password of azureuser'] = @((ConvertTo-SecureString -String 'wrong' -AsPlainText -Force), (ConvertTo-SecureString -String 'login-fake' -AsPlainText -Force))
            Initialize-Answer -Answer $answers

            $null = Start-NexusFleetSetup

            $messages | Should -Contain '  Could not prepare it: the host refused the password for azureuser'
            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostBootstrap -Times 2 -Exactly
        }

        It 'does not prepare it with -WhatIf, says so, and leaves the machine out (#280)' {
            $answers = Get-HappyAnswer
            $answers['Prepare it now'] = @('prepare')
            $answers['Add another machine'] = @('no')
            Initialize-Answer -Answer $answers

            $null = Start-NexusFleetSetup -WhatIf

            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostBootstrap -Times 0 -Exactly
            Should -Invoke -ModuleName NexusFleet -CommandName Get-NexusSshKey -Times 0 -Exactly
            Should -Invoke -ModuleName NexusFleet -CommandName Install-NexusNode -Times 0 -Exactly
            ($messages -join "`n") | Should -Match 'not prepared \(-WhatIf\)'
        }

        It 'uses NexusFleet''s key when the machine was prepared before' {
            $state.Prepared = $true
            Mock -ModuleName NexusFleet -CommandName Get-NexusHostReadiness -MockWith { [pscustomobject]@{ Host = $HostInfo.Name; State = 'Ready'; KeyFile = '/user-folder/ssh/nexusfleet_ed25519' } }

            $null = Start-NexusFleetSetup

            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostBootstrap -Times 0 -Exactly
            Should -Invoke -ModuleName NexusFleet -CommandName Test-NexusHost -ParameterFilter { $InputObject[0].KeyFile -eq '/user-folder/ssh/nexusfleet_ed25519' }
        }
    }

    It 'installs nothing when the only machine is skipped after a failed check' {
        Mock -ModuleName NexusFleet -CommandName Test-NexusHost -MockWith {
            [pscustomobject]@{ Host = $InputObject[0].Name; Success = $false; Error = 'preflight failed unexpectedly'; Checks = @() }
        }
        $answers = Get-HappyAnswer
        $answers['Fix it and try again'] = @('skip')
        Initialize-Answer -Answer $answers

        $result = @(Start-NexusFleetSetup)

        $result | Should -HaveCount 0
        $messages | Should -Contain '  FAILED  preflight failed unexpectedly'
        $messages | Should -Contain 'No machine passed the checks, so there is nothing to install. Run Start-NexusFleetSetup again when they are fixed.'
        Should -Invoke -ModuleName NexusFleet -CommandName Install-NexusNode -Times 0 -Exactly
    }

    It 'installs nothing when the plan is answered with no (the user cancels)' {
        $answers = Get-HappyAnswer
        $answers['Install now'] = @('no')
        Initialize-Answer -Answer $answers

        $result = @(Start-NexusFleetSetup)

        $result | Should -HaveCount 0
        Should -Invoke -ModuleName NexusFleet -CommandName Install-NexusNode -Times 1 -Exactly -ParameterFilter { $PesterBoundParameters['WhatIf'] }
        Should -Invoke -ModuleName NexusFleet -CommandName Install-NexusNode -Times 0 -Exactly -ParameterFilter { -not $PesterBoundParameters['WhatIf'] }
        Should -Invoke -ModuleName NexusFleet -CommandName Save-NexusUserInventory -Times 0 -Exactly
        $messages | Should -Contain 'Stopped. Nothing was installed.'
    }

    It 'explains a wrong token and asks it again after "retry"' {
        $tries = @{ Value = 0 }
        Mock -ModuleName NexusFleet -CommandName Connect-NexusFleet -MockWith {
            $tries.Value++
            if ($tries.Value -eq 1) {
                throw 'NexusInfra API GET /me failed 401: the API token is invalid or expired'
            }
            [pscustomobject]@{ BaseUrl = $BaseUrl; User = 'admin@example.com' }
        }
        $answers = Get-HappyAnswer
        $answers['Address of the panel'] = @('https://panel.test', 'https://panel.test')
        $answers['API token'] = @($token, $token)
        $answers['Store the token'] = @('yes', 'yes')
        $answers['Try again or stop'] = @('retry')
        Initialize-Answer -Answer $answers

        $null = Start-NexusFleetSetup

        Should -Invoke -ModuleName NexusFleet -CommandName Connect-NexusFleet -Times 2 -Exactly
        $messages | Should -Contain '  Could not connect: NexusInfra API GET /me failed 401: the API token is invalid or expired'
        $messages | Should -Contain '  Check the address (open it in a browser) and the token, then try again.'
    }

    It 'stops without installing when the user chooses "stop" after a failed connection' {
        Mock -ModuleName NexusFleet -CommandName Connect-NexusFleet -MockWith { throw 'cannot reach the panel' }
        $answers = Get-HappyAnswer
        $answers['Try again or stop'] = @('stop')
        Initialize-Answer -Answer $answers

        $result = @(Start-NexusFleetSetup)

        $result | Should -HaveCount 0
        Should -Invoke -ModuleName NexusFleet -CommandName Test-NexusHost -Times 0 -Exactly
        Should -Invoke -ModuleName NexusFleet -CommandName Install-NexusNode -Times 0 -Exactly
        $messages | Should -Contain 'Stopped. Nothing was installed.'
    }

    It 'asks the address again when it is not an address, and the token again when nothing was typed' {
        $answers = Get-HappyAnswer
        $answers['Address of the panel'] = @('panel.test', 'https://panel.test', 'https://panel.test')
        $answers['API token'] = @([securestring]::new(), $token)
        Initialize-Answer -Answer $answers

        $null = Start-NexusFleetSetup

        $messages | Should -Contain '  That is not an address: it starts with https:// (or http:// for a lab), e.g. https://panel.example.com.'
        $messages | Should -Contain '  Nothing was typed. Create a token in the panel, copy it, and paste it here.'
        Should -Invoke -ModuleName NexusFleet -CommandName Connect-NexusFleet -Times 1 -Exactly
    }

    It 'allows http:// to another machine only when the user says it is a trusted lab' {
        $answers = Get-HappyAnswer
        $answers['Address of the panel'] = @('http://192.168.0.117:9400', 'http://192.168.0.117:9400')
        $answers['Is this a lab'] = @('no', 'yes')
        Initialize-Answer -Answer $answers

        $null = Start-NexusFleetSetup

        $messages | Should -Contain '  Then use the https:// address of the panel.'
        Should -Invoke -ModuleName NexusFleet -CommandName Connect-NexusFleet -Times 1 -Exactly -ParameterFilter {
            $BaseUrl -eq 'http://192.168.0.117:9400' -and $AllowUnencryptedHttp
        }
    }

    It 'asks the agent secrets again when the broker URL is not valid (an angle bracket of an example)' {
        $answers = Get-HappyAnswer
        $answers['Broker user'] = @('<RABBITMQ_USER>', 'nexusinfra')
        $answers['Broker password'] = @($secret, $secret)
        $answers['INTERNAL_API_TOKEN'] = @($secret, $secret)
        Initialize-Answer -Answer $answers

        $null = Start-NexusFleetSetup

        @($messages | Where-Object { $_ -like '*< or >*' }) | Should -Not -BeNullOrEmpty
        Should -Invoke -ModuleName NexusFleet -CommandName Set-NexusAgentSecret -Times 1 -Exactly -ParameterFilter { $BrokerUser -eq 'nexusinfra' }
    }

    It 'asks all three agent values again when one is empty' {
        $answers = Get-HappyAnswer
        $answers['Broker user'] = @('nexusinfra', 'nexusinfra')
        $answers['Broker password'] = @([securestring]::new(), $secret)
        $answers['INTERNAL_API_TOKEN'] = @($secret, $secret)
        Initialize-Answer -Answer $answers

        $null = Start-NexusFleetSetup

        $messages | Should -Contain '  All three are needed. Open the .env on the panel''s server and copy them from there.'
    }

    It 'reads the agent secrets from the .env on the panel''s server, and remembers where it is, not its values' {
        Mock -ModuleName NexusFleet -CommandName Get-NexusControlPlaneSecret -MockWith {
            @{ RabbitMqUrl = [System.Net.NetworkCredential]::new('', 'amqp://nexusinfra:from-env@panel.test:5672').SecurePassword; InternalApiToken = $secret }
        }
        Mock -ModuleName NexusFleet -CommandName Save-NexusUserConfig -MockWith { Join-Path -Path $TestDrive -ChildPath 'config.psd1' }
        $answers = Get-HappyAnswer
        foreach ($key in 'Broker user', 'Broker password', 'INTERNAL_API_TOKEN', 'Store these secrets') {
            $answers.Remove($key)
        }
        $answers["Where is NexusInfra's"] = @('server')
        $answers['Panel server: address'] = @('panel.test')
        $answers['Panel server: SSH user'] = @('admin')
        $answers['Panel server: SSH port'] = @('22')
        $answers['Panel server: SSH private key'] = @('')
        $answers['Panel server: path of the .env'] = @('/home/admin/nexusinfra/community/.env')
        Initialize-Answer -Answer $answers

        $null = Start-NexusFleetSetup

        Should -Invoke -ModuleName NexusFleet -CommandName Get-NexusControlPlaneSecret -Times 1 -Exactly -ParameterFilter {
            $ControlPlane.Host -eq 'panel.test' -and $ControlPlane.User -eq 'admin' -and $ControlPlane.Port -eq 22 -and
            $ControlPlane.EnvFile -eq '/home/admin/nexusinfra/community/.env'
        }
        Should -Invoke -ModuleName NexusFleet -CommandName Save-NexusUserConfig -Times 1 -Exactly -ParameterFilter {
            $Setting['ControlPlane.EnvFile'] -eq '/home/admin/nexusinfra/community/.env' -and $Setting['ControlPlane.Host'] -eq 'panel.test' -and
            -not ($Setting.Keys -match 'Pass|Token|Secret')
        }
        Should -Invoke -ModuleName NexusFleet -CommandName Set-NexusAgentSecret -Times 0 -Exactly
        Should -Invoke -ModuleName NexusFleet -CommandName Install-NexusNode -Times 1 -Exactly -ParameterFilter {
            -not $PesterBoundParameters['WhatIf'] -and [System.Net.NetworkCredential]::new('', $RabbitMqUrl).Password -eq 'amqp://nexusinfra:from-env@panel.test:5672'
        }
    }

    It 'goes on with the place of the .env it just saved, so the server step can be offered in the first run (#353)' {
        $saved = @{ Value = $false }
        $withServer = $config.Clone()
        $withServer.ControlPlane = @{ EnvFile = '/opt/nexusinfra/.env'; Host = 'panel.test'; User = 'admin'; Port = 22; KeyFile = '' }
        Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith { if ($saved.Value) { $withServer } else { $config } }
        Mock -ModuleName NexusFleet -CommandName Get-NexusSetupSecret -MockWith {
            $saved.Value = $true
            @{ RabbitMqUrl = (ConvertTo-SecureString -String 'amqp://u:p@panel.test:5672' -AsPlainText -Force); InternalApiToken = (ConvertTo-SecureString -String 'x' -AsPlainText -Force) }
        }

        $null = Start-NexusFleetSetup

        Should -Invoke -ModuleName NexusFleet -CommandName Set-NexusSetupProtection -Times 1 -Exactly -ParameterFilter { $Config.ControlPlane.Host -eq 'panel.test' }
    }

    It 'does not remember where the .env is with -WhatIf (#280)' {
        Mock -ModuleName NexusFleet -CommandName Get-NexusControlPlaneSecret -MockWith {
            @{ RabbitMqUrl = [System.Net.NetworkCredential]::new('', 'amqp://nexusinfra:from-env@panel.test:5672').SecurePassword; InternalApiToken = $secret }
        }
        Mock -ModuleName NexusFleet -CommandName Save-NexusUserConfig -MockWith { Join-Path -Path $TestDrive -ChildPath 'config.psd1' }
        $answers = Get-HappyAnswer
        foreach ($key in 'Broker user', 'Broker password', 'INTERNAL_API_TOKEN', 'Store these secrets') {
            $answers.Remove($key)
        }
        $answers["Where is NexusInfra's"] = @('here')
        $answers['Path of the .env'] = @('/srv/nexusinfra/.env')
        Initialize-Answer -Answer $answers

        $null = Start-NexusFleetSetup -WhatIf

        Should -Invoke -ModuleName NexusFleet -CommandName Get-NexusControlPlaneSecret -Times 1 -Exactly
        Should -Invoke -ModuleName NexusFleet -CommandName Save-NexusUserConfig -Times 0 -Exactly
        ($messages -join "`n") | Should -Match 'not remembered \(-WhatIf\)'
    }

    It 'asks nothing about the agent when the place of the .env is already set' {
        $withEnv = $config.Clone()
        $withEnv.ControlPlane = @{ EnvFile = '/srv/nexusinfra/.env'; Host = ''; User = ''; Port = 22; KeyFile = '' }
        Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith { $withEnv }
        Mock -ModuleName NexusFleet -CommandName Get-NexusControlPlaneSecret -MockWith {
            @{ RabbitMqUrl = [System.Net.NetworkCredential]::new('', 'amqp://nexusinfra:from-env@panel.test:5672').SecurePassword; InternalApiToken = $secret }
        }
        $answers = Get-HappyAnswer
        foreach ($key in "Where is NexusInfra's", 'Broker user', 'Broker password', 'INTERNAL_API_TOKEN', 'Store these secrets') {
            $answers.Remove($key)
        }
        Initialize-Answer -Answer $answers

        $null = Start-NexusFleetSetup

        Should -Invoke -ModuleName NexusFleet -CommandName Get-NexusControlPlaneSecret -Times 1 -Exactly
        $messages | Should -Contain '  Read them from the .env you set before (/srv/nexusinfra/.env).'
    }

    It 'shows why the .env could not be read, and lets the values be typed instead' {
        Mock -ModuleName NexusFleet -CommandName Get-NexusControlPlaneSecret -MockWith {
            throw "NexusInfra's .env could not be read (/nope/.env on this computer). Fix: check the path (ControlPlane.EnvFile)."
        }
        Mock -ModuleName NexusFleet -CommandName Save-NexusUserConfig -MockWith { }
        $answers = Get-HappyAnswer
        $answers["Where is NexusInfra's"] = @('here', 'type')
        $answers['Path of the .env on this computer'] = @('/nope/.env')
        Initialize-Answer -Answer $answers

        $null = Start-NexusFleetSetup

        @($messages | Where-Object { $_ -like '*could not be read*Fix: check the path*' }) | Should -HaveCount 1
        Should -Invoke -ModuleName NexusFleet -CommandName Save-NexusUserConfig -Times 0 -Exactly
        Should -Invoke -ModuleName NexusFleet -CommandName Set-NexusAgentSecret -Times 1 -Exactly
    }

    It 'neither asks to store nor stores secrets when this computer cannot store them' {
        Mock -ModuleName NexusFleet -CommandName Test-NexusSecretStorage -MockWith { $false }
        $answers = Get-HappyAnswer
        $answers.Remove('Store the token')
        $answers.Remove('Store these secrets')
        Initialize-Answer -Answer $answers

        $null = Start-NexusFleetSetup

        Should -Invoke -ModuleName NexusFleet -CommandName Connect-NexusFleet -Times 1 -Exactly -ParameterFilter { -not $Save }
        Should -Invoke -ModuleName NexusFleet -CommandName Set-NexusAgentSecret -Times 0 -Exactly
        @($messages | Where-Object { $_ -like '*secrets cannot be stored on this computer yet*' }) | Should -HaveCount 1
    }

    It 'adds a second machine with the first one''s user as the default, and installs both' {
        $answers = Get-HappyAnswer
        $answers['Address of the machine'] = @('20.31.4.5', '20.31.4.6')
        $answers['SSH user'] = @('azureuser', 'azureuser')
        $answers['SSH port'] = @('22', '22')
        $answers['SSH private key'] = @('', '')
        $answers['Node name'] = @('node-20-31-4-5', 'node-20-31-4-6')
        $answers['Location'] = @('azure', 'azure')
        $answers['How does the panel'] = @('direct', 'outbound')
        $answers['Add another machine'] = @('yes', 'no')
        Initialize-Answer -Answer $answers

        $null = Start-NexusFleetSetup

        Should -Invoke -ModuleName NexusFleet -CommandName Read-NexusAnswer -Times 1 -Exactly -ParameterFilter { $Prompt -like 'SSH user*' -and $Default -eq 'azureuser' }
        Should -Invoke -ModuleName NexusFleet -CommandName Install-NexusNode -Times 1 -Exactly -ParameterFilter {
            -not $PesterBoundParameters['WhatIf'] -and $InputObject.Count -eq 2 -and $InputObject[1].Reach -eq 'outbound' -and -not $InputObject[1].AgentUrl
        }
    }

    It 'keeps the connection that is there already, without asking for the token again' {
        & $module { $script:NexusSession = [pscustomobject]@{ BaseUrl = 'https://panel.test'; User = 'admin@example.com' } }
        try {
            $answers = Get-HappyAnswer
            foreach ($key in 'Address of the panel', 'API token', 'Store the token') { $answers.Remove($key) }
            $answers['Use the connection to https://panel.test'] = @('yes')
            Initialize-Answer -Answer $answers

            $null = Start-NexusFleetSetup

            Should -Invoke -ModuleName NexusFleet -CommandName Connect-NexusFleet -Times 0 -Exactly
            Should -Invoke -ModuleName NexusFleet -CommandName Install-NexusNode -Times 2 -Exactly
        }
        finally {
            & $module { $script:NexusSession = $null }
        }
    }

    It 'stops with NexusFleet.SetupRequirementMissing and shows how to install what is missing' {
        Mock -ModuleName NexusFleet -CommandName Test-NexusSetupRequirement -MockWith {
            [pscustomobject]@{ Name = 'ssh client'; Passed = $false; Detail = 'no ssh client found'; Fix = 'Fix: install the OpenSSH client.' }
        }

        { Start-NexusFleetSetup } | Should -Throw -ErrorId 'NexusFleet.SetupRequirementMissing*' -ExpectedMessage '*ssh client*run Start-NexusFleetSetup again*'
        $messages | Should -Contain '           Fix: install the OpenSSH client.'
        Should -Invoke -ModuleName NexusFleet -CommandName Read-NexusAnswer -Times 0 -Exactly
    }

    It 'reports a failed installation per machine and does not save it' {
        Mock -ModuleName NexusFleet -CommandName Install-NexusNode -MockWith {
            $plan = [bool]$PesterBoundParameters['WhatIf']
            [pscustomobject]@{ Host = 'node-20-31-4-5'; Success = $plan; PlanOnly = $plan; Step = 'AgentContainer'; Error = 'docker run failed'; Steps = @() }
        }
        $answers = Get-HappyAnswer
        $answers.Remove('Save these machines')
        Initialize-Answer -Answer $answers

        $null = Start-NexusFleetSetup

        $messages | Should -Contain '  node-20-31-4-5: failed at AgentContainer: docker run failed'
        ($messages -join "`n") | Should -Match 'run Start-NexusFleetSetup again.*only does what is still missing'
        Should -Invoke -ModuleName NexusFleet -CommandName Save-NexusUserInventory -Times 0 -Exactly
    }

    It 'says when a machine cannot be planned' {
        Mock -ModuleName NexusFleet -CommandName Install-NexusNode -MockWith {
            [pscustomobject]@{ Host = 'node-20-31-4-5'; Success = $false; PlanOnly = $true; Step = 'Preflight'; Error = 'the host went away'; Steps = @() }
        }
        $answers = Get-HappyAnswer
        $answers['Install now'] = @('no')
        Initialize-Answer -Answer $answers

        $null = Start-NexusFleetSetup

        $messages | Should -Contain '    cannot be planned: the host went away'
    }
}
