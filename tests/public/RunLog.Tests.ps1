# One user command is one run, with one log folder (#245): also when a cmdlet calls another (Add-NexusNode,
# Update-NexusNode and Sync-NexusFleet call Install-NexusNode; the setup calls them all). Unlike the other cmdlet tests,
# Initialize-NexusRunContext is NOT mocked here: the real log folders are counted and read. Against the fake fleet of
# tests/core/FakeFleet.ps1, with -ThrottleLimit 1 so the mocks work.
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks and mocks; the analyzer does not look across script blocks.')]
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
    $config.Broker.Host = 'broker'
    $secrets = Get-FakeSecretSet
    $brokerUrl = [System.Net.NetworkCredential]::new('', $secrets.RabbitMqUrl).Password
    $agentToken = [System.Net.NetworkCredential]::new('', $secrets.InternalApiToken).Password

    # The run folders under the log root, and every line of every log in them.
    function Get-RunFolder { @(Get-ChildItem -Path $config.Log.Directory -Directory -ErrorAction SilentlyContinue) }
    function Get-RunText { (Get-ChildItem -Path $config.Log.Directory -Recurse -File | Get-Content -Raw) -join "`n" }
}

AfterAll {
    $env:NEXUSFLEET_HOME = $savedUserFolder
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'One run, one log folder, per command (#245)' {
    BeforeEach {
        $config.Log.Directory = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString('N'))
        & $module { param($Session) $script:NexusSession = $Session; $script:NexusActiveRun = $null } (Get-FakeSession)
        $fake = Get-FakeFleet
        Add-FakeHost -Fake $fake -Address '20.31.4.5'
        Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith { $config }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostPreflight -MockWith { Get-FakePreflight -HostInfo $HostInfo }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith { Invoke-FakeHostCommand -Fake $fake -HostName $HostName -Command $Command -Password $Password }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith { Invoke-FakeApi -Fake $fake -Method $Method -Path $Path -Body $Body }
        Mock -ModuleName NexusFleet -CommandName Start-Sleep -MockWith { }
    }

    It 'gives Add-NexusNode one folder, its installation by Install-NexusNode included' {
        $null = Add-NexusNode -Address '20.31.4.5' -User 'azureuser' -ThrottleLimit 1 -RabbitMqUrl $secrets.RabbitMqUrl -InternalApiToken $secrets.InternalApiToken

        $folders = Get-RunFolder
        $folders | Should -HaveCount 1
        $run = Get-Content -Path (Join-Path -Path $folders[0].FullName -ChildPath 'run.log') -Raw
        $run | Should -Match 'Add-NexusNode: 1 host\(s\): node-20-31-4-5'
        $run | Should -Match 'Install on 1 host'
        $run | Should -Match 'Recorded node-20-31-4-5'
        Test-Path -Path (Join-Path -Path $folders[0].FullName -ChildPath 'node-20-31-4-5.log') | Should -BeTrue
    }

    It 'keeps every secret of the command out of the logs' {
        $null = Add-NexusNode -Address '20.31.4.5' -User 'azureuser' -ThrottleLimit 1 -RabbitMqUrl $secrets.RabbitMqUrl -InternalApiToken $secrets.InternalApiToken

        $text = Get-RunText
        $text | Should -Not -BeNullOrEmpty
        $text | Should -Not -Match ([regex]::Escape($brokerUrl))
        $text | Should -Not -Match ([regex]::Escape($agentToken))
    }

    It 'gives Sync-NexusFleet one folder for the comparison and the repair' {
        $hostInfo = Get-FakeHostInfo -Name 'node-web01' -Address '20.31.4.5'

        $null = $hostInfo | Sync-NexusFleet -ThrottleLimit 1 -RabbitMqUrl $secrets.RabbitMqUrl -InternalApiToken $secrets.InternalApiToken -Confirm:$false

        Get-RunFolder | Should -HaveCount 1
        (Get-RunText) | Should -Match 'Sync: compare 1 host'
    }

    It 'gives Update-NexusNode one folder: every node''s installation logs into it' {
        $hosts = foreach ($i in 1..2) { Get-FakeHostInfo -Name "node-web0$i" -Address "10.0.0.$i" }
        $runIds = [System.Collections.Generic.List[string]]::new()
        # What Invoke-NexusHostMaintenance does through Install-NexusNode: ask for a run.
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostMaintenance -MockWith {
            # A mock body runs in the test's scope: the module's own (internal) function is reached through the module.
            $runIds.Add((& $module { param($Root) Initialize-NexusRunContext -LogRoot $Root } $Config.Log.Directory).RunId)
            [pscustomobject]@{ PSTypeName = 'NexusFleet.MaintenanceResult'; Host = $HostInfo.Name; Success = $true; Outcome = 'Upgraded'; Step = $null; Detail = $null; Error = $null; Servers = @(); Install = $null }
        }

        $null = $hosts | Update-NexusNode -Confirm:$false

        $folders = Get-RunFolder
        $folders | Should -HaveCount 1
        $runIds | Should -Be @($folders[0].Name, $folders[0].Name)
    }

    It 'gives two commands after each other two folders, also when the first one failed' {
        Mock -ModuleName NexusFleet -CommandName Install-NexusNode -MockWith { throw 'the installation broke' }

        { Add-NexusNode -Address '20.31.4.5' -User 'azureuser' -ThrottleLimit 1 -RabbitMqUrl $secrets.RabbitMqUrl -InternalApiToken $secrets.InternalApiToken } |
            Should -Throw '*the installation broke*'
        & $module { $script:NexusActiveRun } | Should -BeNullOrEmpty
        $null = Get-NexusServer

        Get-RunFolder | Should -HaveCount 2
    }

    It 'logs Get-NexusServer: how many servers were listed, and the filter' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $Path -like '/deployments*' } -MockWith {
            [pscustomobject]@{ items = @(); total = 0; limit = 200; offset = 0 }
        }

        $null = Get-NexusServer -Status 'running'

        (Get-RunText) | Should -Match 'Listed 0 server\(s\) \(status running\)'
    }

    It 'logs Export-NexusFleetStatus: the file and the number of nodes' {
        $status = [pscustomobject]@{ PSTypeName = 'NexusFleet.NodeStatus'; Name = 'node-web01'; Ok = $true; Health = 'healthy'; LastSeen = $null }
        $file = Join-Path -Path $TestDrive -ChildPath 'status.json'

        $null = $status | Export-NexusFleetStatus -Path $file -Confirm:$false

        (Get-RunText) | Should -Match "Exported 1 node\(s\) to .*status\.json as Json"
    }
}

Describe 'The guided setup''s text is its log (#245)' {
    BeforeEach {
        $config.Log.Directory = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString('N'))
        Mock -ModuleName NexusFleet -CommandName Write-Information -MockWith { }
    }

    It 'writes every line that says something into the active run, the known secrets redacted' {
        & $module {
            param($Root)
            $script:NexusActiveRun = Initialize-NexusRunContext -LogRoot $Root -Secret 'S3cret-typed'
            try {
                Write-NexusSetupMessage -Message 'Step 2 of 6: your NexusInfra panel'
                Write-NexusSetupMessage -Message ''
                Write-NexusSetupMessage -Message '  Could not connect: token S3cret-typed was refused'
            }
            finally {
                $script:NexusActiveRun = $null
            }
        } $config.Log.Directory

        $lines = @(Get-Content -Path (Join-Path -Path (Get-RunFolder)[0].FullName -ChildPath 'run.log'))
        $lines | Should -HaveCount 2
        $lines[0] | Should -Match 'Step 2 of 6: your NexusInfra panel$'
        $lines[1] | Should -Not -Match 'S3cret-typed'
    }

    It 'writes nothing without an active run (the setup is not running)' {
        & $module { $script:NexusActiveRun = $null; Write-NexusSetupMessage -Message 'a line' }

        Get-RunFolder | Should -HaveCount 0
    }
}
