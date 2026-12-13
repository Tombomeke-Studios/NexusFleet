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

        $connector.ConfigSection | Should -Be @('Api', 'Agent', 'Broker', 'Health', 'Servers')
    }

    It 'is the platform of the default config' {
        (& $module { Get-NexusConfig -LocalPath (Join-Path -Path $TestDrive -ChildPath 'none.psd1') }).Platform | Should -Be 'NexusInfra'
    }

    It 'runs the shared Docker step and its own five steps, in this order' {
        $steps = & $module { Get-NexusStep -Connector 'NexusInfra' }

        $steps.Name | Should -Be @('Docker', 'RegisterNode', 'AgentContainer', 'AgentProxy', 'VerifyHealthy', 'AgentReachable')
        ($steps | Where-Object Name -NE 'Docker').Connector | Should -Be @('NexusInfra', 'NexusInfra', 'NexusInfra', 'NexusInfra', 'NexusInfra')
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

    It 'refuses a broken broker URL before any host is touched' {
        $broken = ConvertTo-SecureString -String 'amqp://fleet:<password>@broker:5672' -AsPlainText -Force

        { & $operation -Name 'GetSecrets' -Context @{ Given = @{ RabbitMqUrl = $broken; InternalApiToken = $given.InternalApiToken } } } |
            Should -Throw -ErrorId 'NexusFleet.BrokerUrlInvalid*'
    }
}
