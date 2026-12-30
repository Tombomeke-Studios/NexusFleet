# Install-NexusNode with -ThrottleLimit 1 (one after the other, in this runspace, so the mocks work) against the fake
# fleet of tests/core/FakeFleet.ps1. The real parallel path is in Install-NexusNode.LocalSsh.Tests.ps1.
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks and mocks; the analyzer does not look across script blocks.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Test data: fake secrets, never real ones.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force -PassThru
    . (Join-Path -Path $PSScriptRoot -ChildPath '../core/FakeFleet.ps1')
    $config = & $module { Get-NexusConfig }
    # The direct route without the proxy; the default (K54) is tested in tests/public/ProtectedByDefault.Tests.ps1.
    $config.Agent.Proxy.Enabled = $false
    $config.Health.VerifyTimeoutSeconds = 4
    $config.Health.PollIntervalSeconds = 2
    # The agent proxy with TLS (K34): a config of its own, read before any mock of Get-NexusConfig exists.
    $tlsConfig = & $module { Get-NexusConfig }
    $tlsConfig.Agent.Proxy.Enabled = $true
    $tlsConfig.Agent.Proxy.AllowFrom = @('10.0.0.2')
    $tlsConfig.Agent.Proxy.Tls.Enabled = $true

    $connect = { & $module { param($Session) $script:NexusSession = $Session } (Get-FakeSession) }
    $disconnect = { & $module { $script:NexusSession = $null } }
}

AfterAll {
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'Install-NexusNode' {
    BeforeEach {
        & $connect
        $fake = Get-FakeFleet
        $hosts = foreach ($i in 1..3) {
            Add-FakeHost -Fake $fake -Address "10.0.0.$i"
            Get-FakeHostInfo -Name "node-web0$i" -Address "10.0.0.$i"
        }
        $runContext = & $module { param($Root) Initialize-NexusRunContext -LogRoot $Root } $TestDrive
        Mock -ModuleName NexusFleet -CommandName Initialize-NexusRunContext -MockWith { $runContext }
        Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith { $config }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostPreflight -MockWith { Get-FakePreflight -HostInfo $HostInfo }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Invoke-FakeHostCommand -Fake $fake -HostName $HostName -Command $Command }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith { Invoke-FakeApi -Fake $fake -Method $Method -Path $Path -Body $Body }
        Mock -ModuleName NexusFleet -CommandName Start-Sleep -MockWith { }
        Mock -ModuleName NexusFleet -CommandName Get-NexusStoredToken -MockWith {
            # A stored broker URL must be a valid one (Assert-NexusBrokerUrl); the token is any text.
            $text = if ($SecretName -like '*RabbitMq*') { 'amqp://fleet:stored-pass@broker:5672' } else { "stored-$SecretName" }
            ConvertTo-SecureString -String $text -AsPlainText -Force
        }
    }

    It 'needs Connect-NexusInfra first' {
        & $disconnect

        { $hosts | Install-NexusNode -ThrottleLimit 1 } | Should -Throw -ErrorId 'NexusFleet.NotConnected*'
    }

    It 'turns every host into a healthy node, one result per host' {
        $results = @($hosts | Install-NexusNode -ThrottleLimit 1 -RabbitMqUrl (Get-FakeSecretSet).RabbitMqUrl -InternalApiToken (Get-FakeSecretSet).InternalApiToken)

        $results | Should -HaveCount 3
        $results.Host | Should -Be @('node-web01', 'node-web02', 'node-web03')
        $results.Success | Should -Not -Contain $false
        $results.Changed | Should -Not -Contain $false
        @($fake.Heartbeating.Keys | Sort-Object) | Should -Be @('node-web01', 'node-web02', 'node-web03')
    }

    It 'warns once per run about an open agent port, in a dry run too, and never for a protected node (K52)' {
        $null = $hosts | Install-NexusNode -ThrottleLimit 1 -WhatIf -WarningVariable planned -WarningAction SilentlyContinue
        $null = $hosts | Install-NexusNode -ThrottleLimit 1 -WarningVariable again -WarningAction SilentlyContinue

        @($planned -like '*node-web01, node-web02, node-web03*port 9100*Fix: turn Agent.Proxy on again*') | Should -HaveCount 1
        @($again -like '*port 9100*') | Should -HaveCount 0 -Because 'the mock gives both calls the same run'
        Get-Content -Path (Join-Path -Path $runContext.LogDirectory -ChildPath 'run.log') -Raw | Should -Match 'listens on port 9100'
    }

    Context 'TLS to the broker (Broker.Tls, K53)' {
        BeforeAll {
            $brokerTlsConfig = & $module { Get-NexusConfig }
            $brokerTlsConfig.Agent.Proxy.Enabled = $false
            $brokerTlsConfig.Broker.Host = 'broker'
            $brokerTlsConfig.Broker.Port = 5671
            $brokerTlsConfig.Broker.Tls = $true
            $savedUserFolder = $env:NEXUSFLEET_HOME
        }

        BeforeEach {
            $env:NEXUSFLEET_HOME = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString('N'))
            $agentHost = $fake.Hosts['10.0.0.1']
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith {
                Invoke-FakeHostCommand -Fake $fake -HostName $HostName -Command $Command -Secret $PesterBoundParameters.Secret
            }
        }

        AfterEach {
            $env:NEXUSFLEET_HOME = $savedUserFolder
        }

        It 'moves an existing agent to amqps with the CA, and a second run changes nothing' {
            $null = $hosts[0] | Install-NexusNode -ThrottleLimit 1 -WarningAction SilentlyContinue
            $agentHost.BrokerUrl | Should -BeLike 'amqp://*'
            Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith { $brokerTlsConfig }

            $plan = $hosts[0] | Install-NexusNode -ThrottleLimit 1 -WhatIf -WarningAction SilentlyContinue
            $moved = $hosts[0] | Install-NexusNode -ThrottleLimit 1 -WarningAction SilentlyContinue
            $again = $hosts[0] | Install-NexusNode -ThrottleLimit 1 -WarningAction SilentlyContinue

            ($plan.Steps | Where-Object Step -EQ 'AgentContainer').Detail | Should -Match 'broker with TLS'
            $moved.Success | Should -BeTrue -Because $moved.Error
            $agentHost.BrokerUrl | Should -Be 'amqps://fleet:stored-pass@broker:5671'
            $exported = Join-Path -Path $env:NEXUSFLEET_HOME -ChildPath 'exported.pem'
            $null = Export-NexusFleetCertificate -Path $exported
            $agentHost.CaHash | Should -Be (Get-FileHash -Path $exported).Hash.ToLowerInvariant() -Because 'the agent gets exactly the CA of this computer'
            $again.Changed | Should -BeFalse
        }

        It 'gives an agent the new CA when it changed' {
            Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith { $brokerTlsConfig }
            $null = $hosts[0] | Install-NexusNode -ThrottleLimit 1 -WarningAction SilentlyContinue
            $agentHost.CaHash = 'another'

            ($hosts[0] | Install-NexusNode -ThrottleLimit 1 -WarningAction SilentlyContinue).Changed | Should -BeTrue
        }
    }

    It 'changes nothing on a second run' {
        $null = $hosts | Install-NexusNode -ThrottleLimit 1
        $fake.Changes.Clear()

        $second = @($hosts | Install-NexusNode -ThrottleLimit 1)

        $second.Success | Should -Not -Contain $false
        $second.Changed | Should -Not -Contain $true
        $fake.Changes | Should -BeNullOrEmpty
    }

    It 'gives a failing host its own error and rolls it back, while the others finish' {
        $fake.FailAt = 'AgentContainer@10.0.0.2'

        $results = @($hosts | Install-NexusNode -ThrottleLimit 1)

        $results | Should -HaveCount 3
        ($results | Where-Object Host -EQ 'node-web02').Step | Should -Be 'AgentContainer'
        ($results | Where-Object Host -NE 'node-web02').Success | Should -Not -Contain $false
        $fake.Nodes.Keys | Should -Not -Contain 'node-web02'
        $fake.Hosts['10.0.0.2'].Docker | Should -BeFalse
    }

    It 'passes -Force on to every host' {
        $null = $hosts | Install-NexusNode -ThrottleLimit 1
        $fake.Changes.Clear()

        $forced = @($hosts | Install-NexusNode -ThrottleLimit 1 -Force)

        $forced.Changed | Should -Not -Contain $false
        @($fake.Changes | Where-Object { $_ -like '*start agent' }) | Should -HaveCount 3
    }

    Context 'secrets' {
        It 'reads the agent secrets from SecretManagement when they are not passed' {
            $null = $hosts | Install-NexusNode -ThrottleLimit 1

            Should -Invoke -ModuleName NexusFleet -CommandName Get-NexusStoredToken -Times 1 -Exactly -ParameterFilter { $SecretName -eq 'NexusFleet-RabbitMqUrl' }
            Should -Invoke -ModuleName NexusFleet -CommandName Get-NexusStoredToken -Times 1 -Exactly -ParameterFilter { $SecretName -eq 'NexusFleet-InternalApiToken' }
            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -ParameterFilter {
                $Secret.Count -eq 2 -and [System.Net.NetworkCredential]::new('', $Secret[0]).Password -eq 'amqp://fleet:stored-pass@broker:5672'
            }
        }

        It 'uses the parameters before SecretManagement' {
            $secrets = Get-FakeSecretSet

            $null = $hosts | Install-NexusNode -ThrottleLimit 1 -RabbitMqUrl $secrets.RabbitMqUrl -InternalApiToken $secrets.InternalApiToken

            Should -Invoke -ModuleName NexusFleet -CommandName Get-NexusStoredToken -Times 0 -Exactly
        }

        It 'refuses a broken broker URL before any host is touched (F6: the brackets of an example)' {
            $broken = ConvertTo-SecureString -String 'amqp://fleet:<password>@broker:5672' -AsPlainText -Force

            { $hosts | Install-NexusNode -ThrottleLimit 1 -RabbitMqUrl $broken -InternalApiToken (Get-FakeSecretSet).InternalApiToken } |
                Should -Throw -ErrorId 'NexusFleet.BrokerUrlInvalid*' -ExpectedMessage '*contains < or >*'
            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostPreflight -Times 0 -Exactly
            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -Times 0 -Exactly
        }

        It 'refuses an agent link URL on localhost for an outbound host before any host is touched' {
            # The fake session's panel address is http://localhost:9400 and Agent.Link.Url is empty: the link would be
            # ws://localhost:9400/agent-link, which every node reads as itself.
            $outbound = Get-FakeHostInfo -Name 'node-out01' -Address '10.0.0.9' -Outbound

            { $outbound | Install-NexusNode -ThrottleLimit 1 -RabbitMqUrl (Get-FakeSecretSet).RabbitMqUrl -InternalApiToken (Get-FakeSecretSet).InternalApiToken } |
                Should -Throw -ErrorId 'NexusFleet.AgentLinkLoopback*' -ExpectedMessage "*ws://localhost:9400/agent-link*Agent = @{ Link = @{ Url = *"
            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostPreflight -Times 0 -Exactly
        }

        It 'refuses an http agentUrl on a port of your own when the agent proxy does TLS, before any host is touched (K34)' {
            foreach ($item in $hosts) { $item.AgentUrl = $item.AgentUrl.Replace(':9100', ':18080') }
            Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith { $tlsConfig }
            Mock -ModuleName NexusFleet -CommandName Get-NexusCertificateAuthority -MockWith { }

            { $hosts | Install-NexusNode -ThrottleLimit 1 -RabbitMqUrl (Get-FakeSecretSet).RabbitMqUrl -InternalApiToken (Get-FakeSecretSet).InternalApiToken } |
                Should -Throw -ErrorId 'NexusFleet.AgentUrlNotHttps*' -ExpectedMessage '*node-web01 (http://10.0.0.1:18080)*https://<address>:9101*'
            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostPreflight -Times 0 -Exactly
            Should -Invoke -ModuleName NexusFleet -CommandName Get-NexusCertificateAuthority -Times 0 -Exactly
        }

        It 'makes the NexusFleet CA once, before the hosts run, and not in a dry run (K34)' {
            Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith { $tlsConfig }
            Mock -ModuleName NexusFleet -CommandName Get-NexusCertificateAuthority -MockWith { [pscustomobject]@{ Subject = 'CN=test'; NotAfter = [datetime]::MaxValue } }
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostLoop -MockWith { }
            foreach ($item in $hosts) { $item.AgentUrl = $item.AgentUrl.Replace('http://', 'https://') }

            $null = $hosts | Install-NexusNode -ThrottleLimit 1 -WhatIf
            Should -Invoke -ModuleName NexusFleet -CommandName Get-NexusCertificateAuthority -Times 0 -Exactly

            $null = $hosts | Install-NexusNode -ThrottleLimit 1 -RabbitMqUrl (Get-FakeSecretSet).RabbitMqUrl -InternalApiToken (Get-FakeSecretSet).InternalApiToken -Confirm:$false
            Should -Invoke -ModuleName NexusFleet -CommandName Get-NexusCertificateAuthority -Times 1 -Exactly -ParameterFilter { $Create }
        }

        It 'tells an outbound agent the panel''s public address when connected on localhost (K25)' {
            & $module { param($Session) $Session | Add-Member -NotePropertyName PublicUrl -NotePropertyValue 'https://panel.example.com'; $script:NexusSession = $Session } (Get-FakeSession)
            $outbound = Get-FakeHostInfo -Name 'node-out01' -Address '10.0.0.9' -Outbound

            { $outbound | Install-NexusNode -ThrottleLimit 1 -RabbitMqUrl (Get-FakeSecretSet).RabbitMqUrl -InternalApiToken (Get-FakeSecretSet).InternalApiToken -WhatIf:$false -Confirm:$false } |
                Should -Not -Throw
            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostPreflight -ParameterFilter { $LinkUrl -eq 'wss://panel.example.com/agent-link' }
        }

        It 'keeps every secret out of the logs' {
            # This run context keeps the secrets Install-NexusNode passes in, so Write-NexusLog really redacts them.
            $logDir = (New-Item -Path (Join-Path -Path $TestDrive -ChildPath 'redaction') -ItemType Directory -Force).FullName
            Mock -ModuleName NexusFleet -CommandName Initialize-NexusRunContext -MockWith {
                [pscustomobject]@{ PSTypeName = 'NexusFleet.RunContext'; RunId = 'test'; LogDirectory = $logDir; Secrets = @($Secret) }
            }
            $secrets = Get-FakeSecretSet
            $fake.FailAt = 'AgentContainer@10.0.0.1'

            $null = $hosts | Install-NexusNode -ThrottleLimit 1 -RabbitMqUrl $secrets.RabbitMqUrl -InternalApiToken $secrets.InternalApiToken

            Should -Invoke -ModuleName NexusFleet -CommandName Initialize-NexusRunContext -Times 1 -Exactly -ParameterFilter {
                $Secret -contains 'amqp://fleet:Br0ker-pass@broker:5672' -and $Secret -contains 'internal-T0ken' -and $Secret -contains 'nxi_fake' -and
                $Secret -contains 'Br0ker-pass'
            }
            $logs = Get-ChildItem -Path $logDir -Filter '*.log' | Get-Content -Raw
            $logs | Should -Not -BeNullOrEmpty
            ($logs -join "`n") | Should -Not -Match 'Br0ker-pass|internal-T0ken|nxi_fake'
        }
    }

    Context '-WhatIf' {
        It 'returns the plan per host, makes no changing call and needs no secrets' {
            $results = @($hosts | Install-NexusNode -ThrottleLimit 1 -WhatIf)

            $results | Should -HaveCount 3
            $results.PlanOnly | Should -Not -Contain $false
            $results[0].Steps.Outcome | Should -Be @('WouldApply', 'WouldApply', 'AlreadyDone', 'AlreadyDone', 'WouldApply', 'AlreadyDone', 'WouldApply', 'WouldApply')
            $fake.Changes | Should -BeNullOrEmpty
            Should -Invoke -ModuleName NexusFleet -CommandName Get-NexusStoredToken -Times 0 -Exactly
            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusApi -Times 0 -ParameterFilter { $Method -ne 'GET' }
        }

        It 'logs the dry run' {
            $null = $hosts | Install-NexusNode -ThrottleLimit 1 -WhatIf

            Get-Content -Path (Join-Path -Path $runContext.LogDirectory -ChildPath 'run.log') -Raw | Should -Match '3 host\(s\) plan only'
        }
    }

    Context 'scale' {
        It 'gives each of 60 generated hosts its own correct result; 3 unreachable and 2 failing ones do not stop the rest' {
            $fake = Get-FakeFleet
            $many = foreach ($i in 1..60) {
                $address = "10.1.0.$i"
                if ($i -notin 7, 30, 59) { Add-FakeHost -Fake $fake -Address $address }
                Get-FakeHostInfo -Name ('node-{0:d3}' -f $i) -Address $address
            }
            $fake.FailAt = 'RegisterNode@node-020'
            $broken = 'node-007', 'node-030', 'node-059', 'node-020'

            $results = @($many | Install-NexusNode -ThrottleLimit 1)

            $results | Should -HaveCount 60
            @($results.Host | Sort-Object -Unique) | Should -HaveCount 60
            @($results | Where-Object { -not $_.Success }).Host | Sort-Object | Should -Be @($broken | Sort-Object)
            ($results | Where-Object Host -EQ 'node-030').Error | Should -Match 'ssh to node-030 \(10\.1\.0\.30\) failed'
            ($results | Where-Object Host -EQ 'node-020').Step | Should -Be 'RegisterNode'
            $fake.Heartbeating.Count | Should -Be 56
        }
    }
}
