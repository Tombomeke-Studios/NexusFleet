# #181 (K15, the teacher's second point): other tools can call NexusFleet. No cmdlet may ask anything when every
# parameter it needs is given, not even when a person sits at the keyboard (Test-NexusInteractive true).
#   - The only Read-Host is in Read-NexusAnswer, and nothing calls ShouldContinue: so mocking Read-NexusAnswer catches
#     every question a cmdlet could ask.
#   - Every exported cmdlet is called once with all its parameters (and -Confirm:$false where it changes something),
#     with Read-NexusAnswer mocked to fail the test. A new cmdlet must be added to the table, or the test fails.
# Start-NexusFleetSetup and Show-NexusFleet are the exceptions: the guided setup and the menu are interactive by design;
# the cmdlets they call are tested here. A single key is read only in Read-NexusKey.
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks and mocks; the analyzer does not look across script blocks.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Test data: fake secrets, never real ones.')]
param()

BeforeDiscovery {
    # The names for the test cases; the calls themselves are in BeforeAll (Pester runs it after discovery).
    $cmdletNames = @(
        'Connect-NexusFleet', 'Connect-NexusInfra', 'Import-NexusInventory', 'Test-NexusHost', 'Install-NexusNode',
        'Get-NexusFleetStatus', 'Export-NexusFleetStatus', 'Remove-NexusNode', 'Get-NexusServer', 'Invoke-NexusFleetAction',
        'Sync-NexusFleet', 'Set-NexusAgentSecret', 'Add-NexusNode', 'Update-NexusNode', 'Get-NexusBackup',
        'Backup-NexusFleet', 'Test-NexusBackupRetention', 'Set-NexusBackupRetention', 'Export-NexusFleetCertificate'
    )
}

BeforeAll {
    $root = Split-Path -Path $PSScriptRoot -Parent
    $module = Import-Module -Name (Join-Path -Path $root -ChildPath 'NexusFleet.psd1') -Force -PassThru
    . (Join-Path -Path $PSScriptRoot -ChildPath 'core/FakeFleet.ps1')
    $exported = (Import-PowerShellDataFile -Path (Join-Path -Path $root -ChildPath 'NexusFleet.psd1')).FunctionsToExport
    $interactiveOnly = @('Start-NexusFleetSetup', 'Show-NexusFleet')

    $secret = ConvertTo-SecureString -String 'fake-S3cret' -AsPlainText -Force
    $brokerUrl = ConvertTo-SecureString -String 'amqp://fleet:Br0ker-pass@broker:5672' -AsPlainText -Force
    $hostInfo = Get-FakeHostInfo -Name 'node-web01' -Address '10.0.0.5'
    $inventory = Join-Path -Path $TestDrive -ChildPath 'inventory.json'
    Set-Content -Path $inventory -Value '{ "hosts": [ { "name": "node-web01", "address": "10.0.0.5", "user": "fleet" } ] }'
    $status = [pscustomobject]@{ PSTypeName = 'NexusFleet.NodeStatus'; Name = 'node-web01'; Ok = $true; LastHeartbeat = $null }

    # Each exported cmdlet with every parameter it would otherwise ask for.
    $calls = [ordered]@{
        'Connect-NexusFleet'           = { Connect-NexusFleet -Platform 'NexusInfra' -BaseUrl 'https://panel.example.com' -Token $secret -Confirm:$false }
        'Connect-NexusInfra'           = { Connect-NexusInfra -BaseUrl 'https://panel.example.com' -Token $secret -Confirm:$false }
        'Import-NexusInventory'        = { Import-NexusInventory -Path $inventory }
        'Test-NexusHost'               = { $hostInfo | Test-NexusHost -ThrottleLimit 1 }
        'Install-NexusNode'            = { $hostInfo | Install-NexusNode -RabbitMqUrl $brokerUrl -InternalApiToken $secret -ThrottleLimit 1 -Confirm:$false }
        'Get-NexusFleetStatus'         = { $hostInfo | Get-NexusFleetStatus -ThrottleLimit 1 }
        'Export-NexusFleetStatus'      = { $status | Export-NexusFleetStatus -Path (Join-Path -Path $TestDrive -ChildPath 'status.json') -Format Json -Confirm:$false }
        'Remove-NexusNode'             = { $hostInfo | Remove-NexusNode -ThrottleLimit 1 -Confirm:$false }
        'Get-NexusServer'              = { Get-NexusServer -Node 'node-web01' -Status 'running' -Name 'web' }
        'Invoke-NexusFleetAction'      = { Invoke-NexusFleetAction -Action 'restart' -Id 'server-1' -Confirm:$false }
        'Sync-NexusFleet'              = { $hostInfo | Sync-NexusFleet -RabbitMqUrl $brokerUrl -InternalApiToken $secret -ThrottleLimit 1 -Confirm:$false }
        'Set-NexusAgentSecret'         = { Set-NexusAgentSecret -BrokerUser 'nexusinfra' -BrokerPassword $secret -InternalApiToken $secret -Confirm:$false }
        'Add-NexusNode'                = { Add-NexusNode -Address '10.0.0.5' -User 'fleet' -Password $secret -SudoPassword $secret -RabbitMqUrl $brokerUrl -InternalApiToken $secret -ThrottleLimit 1 -Confirm:$false }
        'Update-NexusNode'             = { $hostInfo | Update-NexusNode -Servers 'Keep' -RabbitMqUrl $brokerUrl -InternalApiToken $secret -Confirm:$false }
        'Get-NexusBackup'              = { Get-NexusBackup -Node 'node-web01' -Name 'web' }
        'Backup-NexusFleet'            = { Backup-NexusFleet -Node 'node-web01' -Name 'web' -Confirm:$false }
        'Test-NexusBackupRetention'    = { Test-NexusBackupRetention -Node 'node-web01' -KeepLast 7 -KeepDays 30 }
        'Set-NexusBackupRetention'     = { Set-NexusBackupRetention -Node 'node-web01' -KeepLast 7 -KeepDays 30 -Confirm:$false }
        'Export-NexusFleetCertificate' = { Export-NexusFleetCertificate -Path (Join-Path -Path $TestDrive -ChildPath 'nexusfleet-ca.pem') -Confirm:$false }
    }
}

AfterAll {
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'Only Read-NexusAnswer asks a person anything' {
    It 'Read-Host is called only in Read-NexusAnswer, and nothing calls ShouldContinue or $Host.UI.Prompt' {
        $found = foreach ($file in Get-ChildItem -Path (Join-Path -Path $root -ChildPath 'src') -Recurse -Filter '*.ps1') {
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$null, [ref]$null)
            $commands = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] }, $true) |
                Where-Object { $_.GetCommandName() -eq 'Read-Host' }
            $members = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.InvokeMemberExpressionAst] }, $true) |
                Where-Object { "$($_.Member)" -in 'ShouldContinue', 'Prompt', 'PromptForChoice', 'PromptForCredential', 'ReadLine', 'ReadLineAsSecureString', 'ReadKey' }
            foreach ($hit in @($commands) + @($members)) {
                "$($file.Name):$($hit.Extent.StartLineNumber) $($hit.Extent.Text)"
            }
        }

        $found | Where-Object { $_ -notlike 'Read-NexusAnswer.ps1:*' -and $_ -notlike 'Read-NexusInputLine.ps1:*' -and $_ -notlike 'Read-NexusKey.ps1:*' } | Should -BeNullOrEmpty
    }
}

Describe 'No cmdlet asks anything when every parameter is given (#181)' {
    BeforeAll {
        $userHome = $env:NEXUSFLEET_HOME
        $env:NEXUSFLEET_HOME = Join-Path -Path $TestDrive -ChildPath 'home'
    }

    AfterAll {
        $env:NEXUSFLEET_HOME = $userHome
        & $module { $script:NexusSession = $null }
    }

    BeforeEach {
        & $module { param($Session) $script:NexusSession = $Session } (Get-FakeSession)
        $config = & $module { Get-NexusConfig }
        $config.Broker.Host = 'broker'
        Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith { $config }

        # A person is there: a cmdlet that asks when it may would ask now.
        Mock -ModuleName NexusFleet -CommandName Test-NexusInteractive -MockWith { $true }
        Mock -ModuleName NexusFleet -CommandName Read-NexusAnswer -MockWith { throw "PROMPTED: $Prompt" }

        # Everything behind the cmdlets answers without a network, a host or a vault.
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusPlatformOperation -MockWith {
            switch ($Name) {
                'Connect' { [pscustomobject]@{ User = 'admin@example.com'; Role = 'owner'; Features = @(); PanelUrl = $null } }
                'GetSecrets' { @{ RabbitMqUrl = $Context.Given.RabbitMqUrl; InternalApiToken = $Context.Given.InternalApiToken } }
                'InvokeServerAction' { [pscustomobject]@{ Id = 'server-1'; Name = 'web'; Success = $true; Status = 200; Error = $null } }
                default { @() }
            }
        }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostLoop -MockWith { }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostMaintenance -MockWith {
            [pscustomobject]@{ PSTypeName = 'NexusFleet.MaintenanceResult'; Host = $HostInfo.Name; Success = $true }
        }
        Mock -ModuleName NexusFleet -CommandName Get-NexusHostReadiness -MockWith { [pscustomobject]@{ Readiness = 'NeedsSudo'; KeyFile = $null; Detail = 'sudo asks a password' } }
        Mock -ModuleName NexusFleet -CommandName Get-NexusSshKey -MockWith { [pscustomobject]@{ KeyFile = 'key'; PublicKey = 'ssh-ed25519 AAAA fake' } }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostBootstrap -MockWith { [pscustomobject]@{ Success = $true; Detail = 'prepared'; Error = $null } }
        Mock -ModuleName NexusFleet -CommandName Save-NexusStoredToken -MockWith { }
        Mock -ModuleName NexusFleet -CommandName Save-NexusUserConfig -MockWith { Join-Path -Path $TestDrive -ChildPath 'config.psd1' }
        Mock -ModuleName NexusFleet -CommandName Save-NexusUserInventory -MockWith { $inventory }
        Mock -ModuleName NexusFleet -CommandName Get-NexusSecretStore -MockWith { 'File' }
    }

    It 'has a call for every exported cmdlet (a new cmdlet must be added here)' {
        @($exported | Where-Object { $_ -notin $calls.Keys -and $_ -notin $interactiveOnly }) | Should -BeNullOrEmpty
    }

    It '<_> asks nothing' -ForEach $cmdletNames {
        $null = & $calls[$_] 3>$null

        Should -Invoke -ModuleName NexusFleet -CommandName Read-NexusAnswer -Times 0 -Exactly
    }
}
