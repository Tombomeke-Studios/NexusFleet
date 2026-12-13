[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll are used in It blocks; the analyzer does not look across script blocks.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Test data: fake secrets, never real ones.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../../NexusFleet.psd1') -Force -PassThru
    . (Join-Path -Path $PSScriptRoot -ChildPath 'FakePortainer.ps1')
    $config = & $module { Get-NexusConfig -LocalPath (Join-Path -Path $TestDrive -ChildPath 'none.psd1') }
    $config.Platform = 'Portainer'
    $session = Get-FakePortainerSession
    $api = @{ BaseUrl = 'https://portainer.test:9443/api'; Token = $session.Token; TimeoutSeconds = 5; RetryCount = 0; AllowUnencryptedHttp = $false }

    # Runs one operation of the Portainer connector, as the engine does.
    $operation = {
        param([string]$Name, [hashtable]$Context)
        & $module {
            param($Name, $Config, $Context)
            Invoke-NexusPlatformOperation -Name $Name -Config $Config -Context $Context
        } $Name $config $Context
    }

    # Two environments as GET /endpoints gives them: an agent that is up, and the local Docker that is down.
    $environments = @(
        [pscustomobject]@{ Id = 3; Name = 'node-web01'; Type = 2; URL = 'tcp://10.0.0.5:9001'; GroupId = 1; Status = 1 }
        [pscustomobject]@{ Id = 1; Name = 'local'; Type = 1; URL = 'unix:///var/run/docker.sock'; GroupId = 1; Status = 2 }
        [pscustomobject]@{ Id = 4; Name = 'edge-01'; Type = 4; URL = 'https://portainer.test'; GroupId = 1; Status = 3 }
    )
}

AfterAll {
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'The Portainer connector' {
    It 'is registered with its config sections and its agent section' {
        $connector = & $module { Get-NexusConnector -Name 'Portainer' }

        $connector.ConfigSection | Should -Be @('Api', 'Portainer', 'PortainerAgent')
        $connector.AgentSection | Should -Be 'PortainerAgent'
    }

    It 'has every operation of the contract' {
        $connector = & $module { Get-NexusConnector -Name 'Portainer' }

        $connector.Operation.Keys | Sort-Object | Should -Be @('Connect', 'GetHostChecks', 'GetNodes', 'GetSecrets', 'GetServers', 'InvokeServerAction', 'RemoveNode')
    }

    It 'runs Docker and its own three steps, none of NexusInfra''s' {
        (& $module { Get-NexusStep -Connector 'Portainer' }).Name | Should -Be @('Docker', 'PortainerAgent', 'RegisterEnvironment', 'VerifyEnvironmentUp')
    }
}

Describe 'The Portainer operation Connect' {
    It 'accepts an administrator''s API key' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $Path -eq '/users/me' } -MockWith { [pscustomobject]@{ Id = 1; Username = 'admin'; Role = 1 } }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $Path -eq '/system/status' } -MockWith { [pscustomobject]@{ Version = '2.33.6' } }

        $account = & $operation -Name 'Connect' -Context @{ Api = $api }

        $account.User | Should -Be 'admin'
        $account.Role | Should -Be 'administrator'
        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $TokenHeader -eq 'X-API-Key' -and $Platform -eq 'Portainer' } -Times 2 -Exactly
    }

    It 'refuses a standard user''s API key (NexusFleet.NotPlatformAdmin)' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith { [pscustomobject]@{ Id = 2; Username = 'tom'; Role = 2 } }

        { & $operation -Name 'Connect' -Context @{ Api = $api } } | Should -Throw -ErrorId 'NexusFleet.NotPlatformAdmin' -ExpectedMessage '*tom*not an administrator*'
    }

    It 'says Api.BaseUrl needs /api when the answer is a web page (NexusFleet.NotPortainer)' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith { '<!DOCTYPE html><html></html>' }

        { & $operation -Name 'Connect' -Context @{ Api = $api } } | Should -Throw -ErrorId 'NexusFleet.NotPortainer' -ExpectedMessage '*/api at the end*'
    }

    It 'still connects when the version cannot be read' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $Path -eq '/users/me' } -MockWith { [pscustomobject]@{ Id = 1; Username = 'admin'; Role = 1 } }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $Path -eq '/system/status' } -MockWith { throw 'no status' }

        (& $operation -Name 'Connect' -Context @{ Api = $api }).User | Should -Be 'admin'
    }
}

Describe 'The Portainer operation GetNodes' {
    It 'gives every environment as a NexusFleet.PlatformNode' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith { $environments }

        $nodes = @(& $operation -Name 'GetNodes' -Context @{ Session = $session })

        $nodes | Should -HaveCount 3
        $nodes[0].PSObject.TypeNames | Should -Contain 'NexusFleet.PlatformNode'
        $nodes.Id | Should -Be @(3, 1, 4)
        $nodes.Health | Should -Be @('healthy', 'offline', 'unknown')
        $nodes.Connection | Should -Be @('direct', 'direct', 'outbound')
        $nodes[0].AgentUrl | Should -Be 'tcp://10.0.0.5:9001'
        $nodes[0].Maintenance | Should -BeNullOrEmpty
        $nodes[0].Raw.Type | Should -Be 2
        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $Path -eq '/endpoints?excludeSnapshots=true' -and $TokenHeader -eq 'X-API-Key' }
    }
}

Describe 'The Portainer operation RemoveNode' {
    It 'deletes the environment' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith { }

        & $operation -Name 'RemoveNode' -Context @{ Session = $session; Id = 3 } | Should -Be 'Removed'
        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $Method -eq 'DELETE' -and $Path -eq '/endpoints/3' } -Times 1 -Exactly
    }
}

Describe 'The Portainer operation GetServers' {
    BeforeEach {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $Path -like '/endpoints?*' } -MockWith { $environments }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $Path -eq '/endpoints/3/docker/containers/json?all=1' } -MockWith {
            [pscustomobject]@{ Id = 'aaaaaaaaaaaa1111'; Names = @('/web'); State = 'running' }
            [pscustomobject]@{ Id = 'bbbbbbbbbbbb2222'; Names = @('/db'); State = 'exited' }
            [pscustomobject]@{ Id = 'cccccccccccc3333'; Names = @('/portainer_agent'); State = 'running' }
        }
    }

    It 'lists the containers of every agent environment, without the agent itself' {
        $servers = @(& $operation -Name 'GetServers' -Context @{ Session = $session })

        $servers.Name | Should -Be @('web', 'db')
        $servers[0].PSObject.TypeNames | Should -Contain 'NexusFleet.Server'
        $servers[0].Id | Should -Be '3:aaaaaaaaaaaa'
        $servers[0].Node | Should -Be 'node-web01'
        $servers[0].Type | Should -Be 'container'
        # Only the agent environment is asked: the local Docker (type 1) and the Edge agent are not NexusFleet's.
        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $Path -like '*/docker/*' } -Times 1 -Exactly
    }

    It 'filters on <Filter>' -ForEach @(
        @{ Filter = 'status'; Context = @{ Status = 'exited' }; Expected = @('db') }
        @{ Filter = 'name'; Context = @{ Name = 'we' }; Expected = @('web') }
        @{ Filter = 'node'; Context = @{ Node = 'node-other' }; Expected = @() }
    ) {
        $Context.Session = $session

        @(& $operation -Name 'GetServers' -Context $Context).Name | Should -Be $Expected
    }

    It 'warns and goes on when an environment cannot be asked' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $Path -like '*/docker/*' } -MockWith { throw 'environment is down' }

        $output = @(& $operation -Name 'GetServers' -Context @{ Session = $session } 3>&1)

        @($output | Where-Object { $_ -isnot [System.Management.Automation.WarningRecord] }) | Should -HaveCount 0
        "$($output | Where-Object { $_ -is [System.Management.Automation.WarningRecord] })" | Should -Match 'node-web01.*environment is down'
    }
}

Describe 'The Portainer operation InvokeServerAction' {
    It 'sends one Docker action per server and answers per server' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith { }

        $answers = @(& $operation -Name 'InvokeServerAction' -Context @{ Session = $session; Action = 'restart'; Ids = @('3:aaaaaaaaaaaa', '3:bbbbbbbbbbbb') })

        $answers.Success | Should -Be @($true, $true)
        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $Method -eq 'POST' -and $Path -eq '/endpoints/3/docker/containers/aaaaaaaaaaaa/restart' } -Times 1 -Exactly
    }

    It 'counts a container that already has that state (304) as a success' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith {
            throw [System.Management.Automation.ErrorRecord]::new([System.InvalidOperationException]::new('304'), 'NexusApi.NotModified', 'InvalidOperation', $null)
        }

        $answer = & $operation -Name 'InvokeServerAction' -Context @{ Session = $session; Action = 'start'; Ids = @('3:aaaaaaaaaaaa') }

        $answer.Success | Should -BeTrue
        $answer.Status | Should -Be 304
    }

    It 'gives a failure to that server only, and goes on with the next' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $Path -like '*aaaaaaaaaaaa*' } -MockWith { throw 'no such container' }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $Path -like '*bbbbbbbbbbbb*' } -MockWith { }

        $answers = @(& $operation -Name 'InvokeServerAction' -Context @{ Session = $session; Action = 'stop'; Ids = @('3:aaaaaaaaaaaa', '3:bbbbbbbbbbbb') })

        $answers.Success | Should -Be @($false, $true)
        $answers[0].Error | Should -Match 'no such container'
    }

    It 'refuses an id that is not <environment>:<container> without asking Portainer' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith { }

        $answer = & $operation -Name 'InvokeServerAction' -Context @{ Session = $session; Action = 'stop'; Ids = @('web; rm -rf /') }

        $answer.Success | Should -BeFalse
        $answer.Error | Should -Match 'not a Portainer server id'
        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusApi -Times 0 -Exactly
    }
}

Describe 'The Portainer operation GetHostChecks' {
    It 'checks that port <Port> is free or the agent''s, for a direct host' -ForEach @(@{ Port = 9001 }) {
        $checks = @(& $operation -Name 'GetHostChecks' -Context @{ HostInfo = (Get-FakePortainerHostInfo -Name 'node-web01' -Address '10.0.0.5') })

        $checks.Name | Should -Be @('AgentPort')
        $checks[0].Test | Should -Be "! timeout 2 bash -c '</dev/tcp/127.0.0.1/$Port' || sudo -n docker inspect 'portainer_agent' >/dev/null"
        $checks[0].Fix | Should -Match '^Fix: .*PortainerAgent.Port'
    }

    It 'fails a host with reach outbound at once, with a fix' {
        $outbound = Get-FakePortainerHostInfo -Name 'node-web01' -Address '10.0.0.5'
        $outbound.Reach = 'outbound'

        $checks = @(& $operation -Name 'GetHostChecks' -Context @{ HostInfo = $outbound })

        $checks.Name | Should -Be @('Reach')
        $checks[0].Test | Should -BeNullOrEmpty
        $checks[0].Fail | Should -Match 'not supported for Portainer'
        $checks[0].Fix | Should -Match 'reach to direct'
    }
}

Describe 'The Portainer operation GetSecrets' {
    It 'gives the AGENT_SECRET that was passed, without asking the store' {
        $given = ConvertTo-SecureString -String 'Agent-S3cret' -AsPlainText -Force
        Mock -ModuleName NexusFleet -CommandName Get-NexusStoredToken -MockWith { throw 'not asked' }

        $secrets = & $operation -Name 'GetSecrets' -Context @{ Given = @{ AgentSecret = $given } }

        [System.Net.NetworkCredential]::new('', $secrets.AgentSecret).Password | Should -Be 'Agent-S3cret'
    }

    It 'else reads the one stored under Portainer.AgentSecretName' {
        Mock -ModuleName NexusFleet -CommandName Get-NexusStoredToken -MockWith { ConvertTo-SecureString -String 'stored' -AsPlainText -Force }

        $secrets = & $operation -Name 'GetSecrets' -Context @{ Given = @{} }

        [System.Net.NetworkCredential]::new('', $secrets.AgentSecret).Password | Should -Be 'stored'
        Should -Invoke -ModuleName NexusFleet -CommandName Get-NexusStoredToken -ParameterFilter { $SecretName -eq 'NexusFleet-PortainerAgentSecret' } -Times 1 -Exactly
    }
}
