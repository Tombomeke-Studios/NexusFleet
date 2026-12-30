[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll are used in It blocks; the analyzer does not look across script blocks.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Test data: a fake broker URL, never a real secret.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../../NexusFleet.psd1') -Force -PassThru
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../core/FakeFleet.ps1')
    $config = & $module { Get-NexusConfig -LocalPath (Join-Path -Path $TestDrive -ChildPath 'none.psd1') }
    $session = Get-FakeSession

    # Runs one operation of the NexusInfra connector, as the engine does.
    $operation = {
        param([string]$Name, [hashtable]$Context)
        & $module {
            param($Name, $Config, $Context)
            Invoke-NexusPlatformOperation -Name $Name -Config $Config -Context $Context
        } $Name $config $Context
    }

    function Get-TestRecord {
        param([string]$Id = 'node-web01')
        [pscustomobject]@{
            id = $Id; name = 'Web 01'; location = 'home'; agentUrl = 'http://10.0.0.5:9100'; health = 'healthy'
            maintenance = $false; lastHeartbeat = '2026-11-04T07:35:00.000Z'; cpuPercent = 12.5; ramUsedMb = 900; ramTotalMb = 4000
        }
    }
}

AfterAll {
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'The NexusInfra connector' {
    It 'is registered with its config sections' {
        $connector = & $module { Get-NexusConnector -Name 'NexusInfra' }

        $connector.ConfigSection | Should -Be @('Api', 'Agent', 'Broker', 'Health', 'Servers', 'Backup')
    }

    It 'is the platform of the default config' {
        (& $module { Get-NexusConfig -LocalPath (Join-Path -Path $TestDrive -ChildPath 'none.psd1') }).Platform | Should -Be 'NexusInfra'
    }

    It 'runs the shared Docker step and its own steps, in this order' {
        $steps = & $module { Get-NexusStep -Connector 'NexusInfra' }

        $steps.Name | Should -Be @('Docker', 'RegisterNode', 'BrokerUser', 'AgentToken', 'AgentAuthority', 'AgentContainer', 'AgentProxy', 'VerifyHealthy', 'AgentReachable')
        ($steps | Where-Object Name -NE 'Docker').Connector | Should -Be (@('NexusInfra') * 8)
    }

    It 'leaves the step BrokerUser out of a run unless Broker.PerNodeUser is on (K45)' {
        $off = & $module { Get-NexusStep -Connector 'NexusInfra' -Config (Get-NexusConfig) }
        $on = & $module {
            $config = Get-NexusConfig
            $config.Broker.PerNodeUser = $true
            Get-NexusStep -Connector 'NexusInfra' -Config $config
        }

        $off.Name | Should -Not -Contain 'BrokerUser'
        $off.Name | Should -Contain 'AgentContainer'
        $on.Name | Should -Contain 'BrokerUser'
        ($on | Where-Object Name -EQ 'BrokerUser').Switch | Should -Be 'Broker.PerNodeUser'
    }
}

Describe 'The NexusInfra operation GetNodes' {
    It 'asks GET /nodes once and gives every record as a NexusFleet.PlatformNode' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith { @((Get-TestRecord), (Get-TestRecord -Id 'node-web02')) }

        $nodes = @(& $operation -Name 'GetNodes' -Context @{ Session = $session })

        $nodes | Should -HaveCount 2
        $nodes[0].PSObject.TypeNames | Should -Contain 'NexusFleet.PlatformNode'
        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusApi -Times 1 -Exactly -ParameterFilter { $Method -eq 'GET' -and $Path -eq '/nodes' }
    }

    It 'fills the generic fields from NexusInfra''s own: the node id is both Id and Name (the inventory name)' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith { Get-TestRecord }

        $node = & $operation -Name 'GetNodes' -Context @{ Session = $session }

        $node.Id | Should -Be 'node-web01'
        $node.Name | Should -Be 'node-web01'
        $node.Location | Should -Be 'home'
        $node.Health | Should -Be 'healthy'
        $node.LastSeen | Should -Be ([datetime]::new(2026, 11, 4, 7, 35, 0, [System.DateTimeKind]::Utc))
        $node.Maintenance | Should -BeFalse
        $node.Connection | Should -Be 'direct'
        $node.Linked | Should -BeNullOrEmpty
        $node.AgentUrl | Should -Be 'http://10.0.0.5:9100'
        $node.CpuPercent | Should -Be 12.5
        $node.RamUsedMb | Should -Be 900
        $node.RamTotalMb | Should -Be 4000
        $node.Problem | Should -BeNullOrEmpty
        $node.Raw.name | Should -Be 'Web 01'
    }

    It 'accepts a heartbeat time that is already a [datetime] (as Invoke-RestMethod gives it)' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith {
            $record = Get-TestRecord
            $record.lastHeartbeat = [datetime]::new(2026, 11, 4, 7, 35, 0, [System.DateTimeKind]::Utc)
            $record
        }

        (& $operation -Name 'GetNodes' -Context @{ Session = $session }).LastSeen.Hour | Should -Be 7
    }

    It 'reports a node that never sent a heartbeat as never seen (no 1970 time)' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith {
            $record = Get-TestRecord
            $record.lastHeartbeat = '1970-01-01T00:00:00.000Z'
            $record
        }

        (& $operation -Name 'GetNodes' -Context @{ Session = $session }).LastSeen | Should -BeNullOrEmpty
    }

    It 'shows for an outbound node whether its link is up, and a link that is down as a problem' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith {
            foreach ($linked in $true, $false) {
                $record = Get-TestRecord -Id $(if ($linked) { 'node-up' } else { 'node-down' })
                $record | Add-Member -NotePropertyName connection -NotePropertyValue 'outbound'
                $record | Add-Member -NotePropertyName linked -NotePropertyValue $linked
                $record
            }
        }

        $up, $down = @(& $operation -Name 'GetNodes' -Context @{ Session = $session })

        $up.Connection | Should -Be 'outbound'
        $up.Linked | Should -BeTrue
        $up.Problem | Should -BeNullOrEmpty
        $down.Linked | Should -BeFalse
        $down.Problem | Should -BeLike '*agent link is down*'
    }

    It 'gives nothing when NexusInfra has no nodes' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith { }

        @(& $operation -Name 'GetNodes' -Context @{ Session = $session }) | Should -HaveCount 0
    }
}

Describe 'The NexusInfra operation RemoveNode' {
    It 'deletes the node by its id and answers Removed' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith { }

        & $operation -Name 'RemoveNode' -Context @{ Session = $session; Id = 'node-web01' } | Should -Be 'Removed'
        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusApi -Times 1 -Exactly -ParameterFilter { $Method -eq 'DELETE' -and $Path -eq '/nodes/node-web01' }
    }

    It 'turns NexusInfra''s refusal (409, running servers) into NexusFleet.NodeInUse' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith {
            $refused = [System.InvalidOperationException]::new('NexusInfra says: node still hosts a running deployment')
            throw [System.Management.Automation.ErrorRecord]::new($refused, 'NexusApi.Conflict', 'ResourceExists', $null)
        }

        { & $operation -Name 'RemoveNode' -Context @{ Session = $session; Id = 'node-web01' } } |
            Should -Throw -ErrorId 'NexusFleet.NodeInUse*' -ExpectedMessage 'node node-web01 still hosts a running server'
    }

    It 'passes on another error as it is' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith { throw 'NexusInfra answered 403 Forbidden.' }

        { & $operation -Name 'RemoveNode' -Context @{ Session = $session; Id = 'node-web01' } } | Should -Throw -ExpectedMessage 'NexusInfra answered 403 Forbidden.'
    }
}

Describe 'The NexusInfra operation MoveServer (#188)' {
    BeforeEach {
        # What GET /deployments/srv-1 answers, one after the other; the last answer stays.
        $answers = [System.Collections.Generic.List[object]]::new()
        Mock -ModuleName NexusFleet -CommandName Start-Sleep -MockWith { }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $Method -eq 'POST' } -MockWith { }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $Method -eq 'GET' } -MockWith {
            $answer = $answers[0]
            if ($answers.Count -gt 1) { $answers.RemoveAt(0) }
            $answer
        }
        $move = @{ Name = 'MoveServer'; Context = @{ Session = $session; ServerId = 'srv-1'; TargetId = 'node-web02' } }
    }

    It 'asks for the move and waits until NexusInfra is done copying' {
        $answers.Add([pscustomobject]@{ nodeId = 'node-web01'; migrating = $true; events = @() })
        $answers.Add([pscustomobject]@{ nodeId = 'node-web02'; migrating = $true; events = @() })
        $answers.Add([pscustomobject]@{ nodeId = 'node-web02'; migrating = $false; events = @() })

        & $operation @move | Should -Be 'Moved'

        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusApi -Times 1 -Exactly -ParameterFilter {
            $Method -eq 'POST' -and $Path -eq '/deployments/srv-1/migrate' -and $Body.nodeId -eq 'node-web02'
        }
        Should -Invoke -ModuleName NexusFleet -CommandName Start-Sleep -Times 2 -Exactly
    }

    It 'gives the last reason NexusInfra recorded when the server is still on its old node' {
        $answers.Add([pscustomobject]@{ nodeId = 'node-web01'; migrating = $false; events = @(
                    [pscustomobject]@{ event = 'migration-failed'; message = 'an old reason' }
                    [pscustomobject]@{ event = 'migration-failed'; message = 'the disk is full' }
                )
            })

        { & $operation @move } | Should -Throw -ExpectedMessage 'the move failed: the disk is full'
    }

    It 'stops waiting after Maintenance.MoveTimeoutSeconds, and says the copy may go on' {
        $answers.Add([pscustomobject]@{ nodeId = 'node-web01'; migrating = $true; events = @() })
        $before = $config.Maintenance.MoveTimeoutSeconds
        $config.Maintenance.MoveTimeoutSeconds = 0
        try {
            { & $operation @move } | Should -Throw -ErrorId 'NexusFleet.MoveTimeout*' -ExpectedMessage '*may still be copying*'
        }
        finally {
            $config.Maintenance.MoveTimeoutSeconds = $before
        }
    }
}

Describe 'The NexusInfra operation GetBackups' {
    It 'asks GET /deployments/<id>/backups and gives each backup with a UTC CreatedAt' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith {
            @(
                [pscustomobject]@{ id = 'bk-2'; name = 'backup-2'; path = '/data'; ref = 'bk_2'; sizeBytes = 2048; createdAt = '2026-12-02T10:00:00.000Z'; offsite = 'stored' }
                [pscustomobject]@{ id = 'bk-1'; name = 'backup-1'; path = '/data'; ref = 'bk_1'; sizeBytes = 1024; createdAt = '2026-12-01T10:00:00.000Z'; offsite = $null }
            )
        }

        $backups = @(& $operation -Name 'GetBackups' -Context @{ Session = $session; ServerId = 'srv-1' })

        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusApi -Times 1 -Exactly -ParameterFilter { $Method -eq 'GET' -and $Path -eq '/deployments/srv-1/backups' }
        $backups | Should -HaveCount 2
        $backups[0].Id | Should -Be 'bk-2'
        $backups[0].Name | Should -Be 'backup-2'
        $backups[0].Path | Should -Be '/data'
        $backups[0].SizeBytes | Should -Be 2048
        $backups[0].CreatedAt | Should -Be ([datetime]::new(2026, 12, 2, 10, 0, 0, [System.DateTimeKind]::Utc))
        $backups[0].Offsite | Should -Be 'stored'
        $backups[1].Offsite | Should -BeNullOrEmpty
    }

    It 'escapes the server id in the path' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith { @() }

        $null = & $operation -Name 'GetBackups' -Context @{ Session = $session; ServerId = 'a/b' }

        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusApi -Times 1 -Exactly -ParameterFilter { $Path -eq '/deployments/a%2Fb/backups' }
    }
}

Describe 'The NexusInfra operation InvokeBackup' {
    It 'asks POST /deployments/<id>/backups with Backup.TimeoutSeconds and gives the new backup' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith {
            [pscustomobject]@{ id = 'bk-3'; name = 'backup-3'; path = '/data'; sizeBytes = 4096; createdAt = '2026-12-03T10:00:00.000Z'; offsite = 'failed'; expired = 2 }
        }

        $backup = & $operation -Name 'InvokeBackup' -Context @{ Session = $session; ServerId = 'srv-1' }

        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusApi -Times 1 -Exactly -ParameterFilter {
            $Method -eq 'POST' -and $Path -eq '/deployments/srv-1/backups' -and $TimeoutSeconds -eq 300
        }
        $backup.Id | Should -Be 'bk-3'
        $backup.Name | Should -Be 'backup-3'
        $backup.SizeBytes | Should -Be 4096
        $backup.Offsite | Should -Be 'failed'
        $backup.Expired | Should -Be 2
    }

    It 'passes on NexusInfra''s refusal as it is (a server that is not running: 409)' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith {
            $refused = [System.InvalidOperationException]::new('NexusInfra API POST failed 409. NexusInfra says: deployment is not running')
            throw [System.Management.Automation.ErrorRecord]::new($refused, 'NexusApi.Conflict', 'ResourceExists', $null)
        }

        { & $operation -Name 'InvokeBackup' -Context @{ Session = $session; ServerId = 'srv-1' } } | Should -Throw -ErrorId 'NexusApi.Conflict*'
    }
}

Describe 'The NexusInfra operation GetBackupRetention' {
    It 'reads backupRetention of GET /deployments/<id>, with 0 for no limit' -ForEach @(
        @{ Retention = [pscustomobject]@{ keepLast = 7; keepDays = 30 }; KeepLast = 7; KeepDays = 30 }
        @{ Retention = [pscustomobject]@{ keepLast = 3 }; KeepLast = 3; KeepDays = 0 }
        @{ Retention = [pscustomobject]@{}; KeepLast = 0; KeepDays = 0 }
        @{ Retention = $null; KeepLast = 0; KeepDays = 0 }
    ) {
        $answer = [pscustomobject]@{ id = 'srv-1'; name = 'web'; backupRetention = $Retention }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith { $answer }

        $policy = & $operation -Name 'GetBackupRetention' -Context @{ Session = $session; ServerId = 'srv-1' }

        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusApi -Times 1 -Exactly -ParameterFilter { $Method -eq 'GET' -and $Path -eq '/deployments/srv-1' }
        $policy.KeepLast | Should -Be $KeepLast
        $policy.KeepDays | Should -Be $KeepDays
    }
}

Describe 'The NexusInfra operation SetBackupRetention' {
    It 'sends PUT /deployments/<id>/backups/retention, 0 as null, and gives how many backups NexusInfra removed' {
        $sent = @{}
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith {
            $sent.Body = $Body
            [pscustomobject]@{ backupRetention = [pscustomobject]@{ keepLast = 7 }; expired = 4 }
        }

        $answer = & $operation -Name 'SetBackupRetention' -Context @{ Session = $session; ServerId = 'srv-1'; KeepLast = 7; KeepDays = 0 }

        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusApi -Times 1 -Exactly -ParameterFilter { $Method -eq 'PUT' -and $Path -eq '/deployments/srv-1/backups/retention' }
        $sent.Body.keepLast | Should -Be 7
        $sent.Body.ContainsKey('keepDays') | Should -BeTrue
        $sent.Body.keepDays | Should -BeNullOrEmpty
        $answer.KeepLast | Should -Be 7
        $answer.KeepDays | Should -Be 0
        $answer.Expired | Should -Be 4
    }
}

Describe 'The NexusInfra operation GetSecrets (K28)' {
    BeforeAll {
        $given = Get-FakeSecretSet
    }

    It 'gives the two agent secrets that were passed, without asking where they are stored' {
        Mock -ModuleName NexusFleet -CommandName Get-NexusStoredToken -MockWith { throw 'not asked' }

        $secrets = & $operation -Name 'GetSecrets' -Context @{ Given = @{ RabbitMqUrl = $given.RabbitMqUrl; InternalApiToken = $given.InternalApiToken } }

        $secrets.Keys | Sort-Object | Should -Be @('InternalApiToken', 'RabbitMqUrl')
        [System.Net.NetworkCredential]::new('', $secrets.RabbitMqUrl).Password | Should -Be 'amqp://fleet:Br0ker-pass@broker:5672'
        Should -Invoke -ModuleName NexusFleet -CommandName Get-NexusStoredToken -Times 0 -Exactly
    }

    It 'finds what was not passed the way Get-NexusAgentSecret does (stored, then the .env)' {
        Mock -ModuleName NexusFleet -CommandName Get-NexusAgentSecret -MockWith { @{ RabbitMqUrl = $given.RabbitMqUrl; InternalApiToken = $given.InternalApiToken } }

        $null = & $operation -Name 'GetSecrets' -Context @{ Given = @{} }

        Should -Invoke -ModuleName NexusFleet -CommandName Get-NexusAgentSecret -Times 1 -Exactly
    }

    It 'moves a plain broker URL to TLS with Broker.Tls (K53)' -ForEach @(
        @{ From = 'amqp://fleet:p%40ss@broker:5672'; To = 'amqps://fleet:p%40ss@broker:5671' }
        @{ From = 'amqp://fleet:pass@broker'; To = 'amqps://fleet:pass@broker:5671' }
        @{ From = 'amqp://fleet:pass@[2001:db8::1]:5672/nexus'; To = 'amqps://fleet:pass@[2001:db8::1]:5671/nexus' }
        @{ From = 'amqps://fleet:pass@broker:5999'; To = 'amqps://fleet:pass@broker:5999' }
        @{ From = 'not a url'; To = 'not a url' }
    ) {
        $secure = ConvertTo-SecureString -String $From -AsPlainText -Force

        $url = & $module { param($Url) ConvertTo-NexusTlsBrokerUrl -Url $Url -Port 5671 } $secure

        [System.Net.NetworkCredential]::new('', $url).Password | Should -BeExactly $To
    }

    It 'refuses a broken broker URL before any host is touched' {
        $broken = ConvertTo-SecureString -String 'amqp://fleet:<password>@broker:5672' -AsPlainText -Force

        { & $operation -Name 'GetSecrets' -Context @{ Given = @{ RabbitMqUrl = $broken; InternalApiToken = $given.InternalApiToken } } } |
            Should -Throw -ErrorId 'NexusFleet.BrokerUrlInvalid*'
    }
}

Describe 'The NexusInfra operations with a broker user per node (K45)' {
    BeforeAll {
        $userConfig = & $module { Get-NexusConfig -LocalPath (Join-Path -Path $TestDrive -ChildPath 'none.psd1') }
        $userConfig.Broker.Host = 'broker'
        $userConfig.Broker.PerNodeUser = $true
        $userConfig.ControlPlane.Host = 'cp.example.com'
        $userConfig.ControlPlane.User = 'admin'
        $userOperation = {
            param([string]$Name, [hashtable]$Context, [hashtable]$Config = $userConfig)
            & $module {
                param($Name, $Config, $Context)
                Invoke-NexusPlatformOperation -Name $Name -Config $Config -Context $Context
            } $Name $Config $Context
        }
    }

    BeforeEach {
        $fake = Get-FakeFleet
        $fake.BrokerUsers['nexusfleet-node-web01'] = @{ PasswordHash = 'p'; Permission = $null }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusBrokerCommand -MockWith { Invoke-FakeBrokerCommand -Fake $fake -Script $Script }
    }

    It 'RemoveNodeAccess deletes the node''s broker user' {
        & $userOperation -Name 'RemoveNodeAccess' -Context @{ Name = 'node-web01'; PlanOnly = $false } | Should -Be 'Removed'

        $fake.BrokerUsers.Keys | Should -Not -Contain 'nexusfleet-node-web01'
    }

    It 'RemoveNodeAccess only says what it would do with PlanOnly, and Absent for a node without a user' {
        & $userOperation -Name 'RemoveNodeAccess' -Context @{ Name = 'node-web01'; PlanOnly = $true } | Should -Be 'WouldRemove'
        & $userOperation -Name 'RemoveNodeAccess' -Context @{ Name = 'node-web02'; PlanOnly = $false } | Should -Be 'Absent'
        $fake.BrokerUsers.Keys | Should -Contain 'nexusfleet-node-web01'
    }

    It 'RemoveNodeAccess asks nothing with the switch off' {
        & $operation -Name 'RemoveNodeAccess' -Context @{ Name = 'node-web01'; PlanOnly = $false } | Should -Be 'NotUsed'

        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusBrokerCommand -Times 0 -Exactly
    }

    It 'GetHostChecks adds a passing BrokerUsers check when the broker can be managed' {
        $hostInfo = Get-FakeHostInfo -Name 'node-web01' -Address '10.0.0.5'

        $check = & $userOperation -Name 'GetHostChecks' -Context @{ HostInfo = $hostInfo } | Where-Object Name -EQ 'BrokerUsers'

        $check.Test | Should -Be 'true'
        $check.Pass | Should -Be 'broker users can be managed on cp.example.com'
    }

    It 'GetHostChecks fails BrokerUsers with the Fix when the control plane cannot be reached' {
        $fake.BrokerUnreachable = $true
        $hostInfo = Get-FakeHostInfo -Name 'node-web01' -Address '10.0.0.5'

        $check = & $userOperation -Name 'GetHostChecks' -Context @{ HostInfo = $hostInfo } | Where-Object Name -EQ 'BrokerUsers'

        $check.Test | Should -BeNullOrEmpty
        $check.Fail | Should -BeLike 'Could not reach the broker: cannot reach the control plane*'
        $check.Fix | Should -BeLike 'Fix: check that this computer reaches cp.example.com*'
    }

    It 'GetHostChecks has no BrokerUsers check with the switch off' {
        $hostInfo = Get-FakeHostInfo -Name 'node-web01' -Address '10.0.0.5'

        (& $operation -Name 'GetHostChecks' -Context @{ HostInfo = $hostInfo }).Name | Should -Not -Contain 'BrokerUsers'
    }
}
