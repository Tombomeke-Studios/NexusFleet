# Integration test: TLS between NexusInfra's orchestrator and the agent proxy (Agent.Proxy.Tls, K34) in the node lab
# (./lab/node-lab/Start-NodeLab.ps1). The lab orchestrator trusts the NexusFleet CA of this computer's user folder through
# NODE_EXTRA_CA_CERTS (lab/node-lab/docker-compose.yml), the way docs/security.md tells an admin to do it.
# node-lab2 is installed with the proxy and TLS on, and the orchestrator's lab address (172.29.50.11) as the only allowed
# one. Then:
#   - NexusInfra controls the node over https: the step AgentReachable passes, the node is healthy, its agentUrl is https;
#   - the orchestrator's own Node fetch gets 200 from https://<node>:9101/health and no answer over plain http;
#   - the key on the host has mode 600; a second run changes nothing;
#   - with TLS off again (the proxy still on) the node is reached over http, and at the end the proxy is turned off, so
#     the other integration tests find node-lab2 as they expect it.
# Skipped when the lab is not running.
# Run: Invoke-Pester -Path ./tests/public/Install-NexusNode.Tls.Integration.Tests.ps1 -TagFilter Integration -Output Detailed
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll are used in It blocks and mocks; the analyzer does not look across script blocks.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Lab-only secrets, created by Start-NodeLab.ps1 in the git-ignored .keys folder.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force -PassThru
    $lab = Join-Path -Path $PSScriptRoot -ChildPath '../../lab/node-lab'
    $keys = Join-Path -Path $lab -ChildPath '.keys'
    $labAvailable = (Test-Path -Path "$keys/api-token") -and (Test-Path -Path "$keys/inventory.lab.json") -and
    (Test-Path -Path "$keys/nexusfleet-ca.pem") -and (Test-Connection -TargetName '127.0.0.1' -TcpPort 29400 -TimeoutSeconds 2 -Quiet)
    if (-not $labAvailable) {
        return
    }

    $readConfig = { & $module { param($Local) Get-NexusConfig -LocalPath $Local } "$keys/nexusinfra.lab.psd1" }
    $plainConfig = & $readConfig
    # The route without the proxy, which is on by default (K54).
    $plainConfig.Agent.Proxy.Enabled = $false
    $proxyConfig = & $readConfig
    $proxyConfig.Agent.Proxy.Enabled = $true
    $proxyConfig.Agent.Proxy.AllowFrom = @('172.29.50.11')
    $tlsConfig = & $readConfig
    $tlsConfig.Agent.Proxy.Enabled = $true
    $tlsConfig.Agent.Proxy.AllowFrom = @('172.29.50.11')
    $tlsConfig.Agent.Proxy.Tls.Enabled = $true
    # The mock of Get-NexusConfig reads this holder, so a test can switch the config.
    $use = @{ Config = $tlsConfig }

    $settings = @{}
    foreach ($line in Get-Content -Path "$keys/.env") {
        $key, $value = $line -split '=', 2
        $settings[$key] = $value
    }
    $token = ConvertTo-SecureString -String (Get-Content -Path "$keys/api-token" -Raw) -AsPlainText -Force
    $rabbitMqUrl = ConvertTo-SecureString -String "amqp://$($settings.RABBITMQ_USER):$($settings.RABBITMQ_PASS)@172.29.50.10:5672" -AsPlainText -Force
    $internalToken = ConvertTo-SecureString -String $settings.INTERNAL_API_TOKEN -AsPlainText -Force

    $plainHost = Import-NexusInventory -Path "$keys/inventory.lab.json" | Where-Object Name -EQ 'node-lab2'
    # The inventory gives node-lab2 an explicit agentUrl on 9100; behind the proxy it is the proxy's port.
    $tlsHost = $plainHost.PSObject.Copy()
    $tlsHost.AgentUrl = 'https://172.29.50.22:9101'
    $proxiedHost = $plainHost.PSObject.Copy()
    $proxiedHost.AgentUrl = 'http://172.29.50.22:9101'
    $install = {
        param([pscustomobject]$HostInfo)
        $HostInfo | Install-NexusNode -RabbitMqUrl $rabbitMqUrl -InternalApiToken $internalToken -Confirm:$false
    }

    $onHost = {
        param([pscustomobject]$HostInfo, [string]$Command)
        $ssh = @{
            HostName = $HostInfo.Address; Port = $HostInfo.Port; UserName = $HostInfo.User
            KeyFile = $HostInfo.KeyFile; KnownHostsFile = $plainConfig.Ssh.KnownHostsFile
        }
        & $module { param($Ssh, $Command) Invoke-NexusHostCommand @Ssh -Command $Command } $ssh $Command
    }
    # Node's fetch in the lab orchestrator itself: the client NexusInfra uses, with the CA it was given. Prints the
    # HTTP status, or "failed <code>" when there was no HTTP answer.
    $fromOrchestrator = {
        param([string]$Url)
        $script = "fetch('$Url', { signal: AbortSignal.timeout(5000) }).then(r => console.log(r.status), e => console.log('failed', e.cause?.code ?? e.message))"
        "$(docker compose --project-directory $lab --env-file "$keys/.env" exec -T orchestrator node -e $script 2>&1)".Trim()
    }
    $nodeRecord = {
        & $module { param($Api) Invoke-NexusApi @Api -Method GET -Path '/nodes' } @{ BaseUrl = $plainConfig.Api.BaseUrl; Token = $token } |
            Where-Object id -EQ $plainHost.Name
    }
}

AfterAll {
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'TLS between the orchestrator and the agent proxy in the node lab (K34)' -Tag 'Integration' {
    BeforeAll {
        if (-not $labAvailable) {
            return
        }
        Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith { $use.Config }
        $null = Connect-NexusInfra -Token $token

        $first = & $install $tlsHost
        $second = & $install $tlsHost
        $node = & $nodeRecord
        $overHttps = & $fromOrchestrator 'https://172.29.50.22:9101/health'
        $overHttp = & $fromOrchestrator 'http://172.29.50.22:9101/health'
        $keyMode = "$((& $onHost $plainHost "sudo -n stat -c '%a %U' /etc/nexusinfra/agent-proxy/agent.key").StdOut)".Trim()
    }

    BeforeEach {
        if (-not $labAvailable) {
            Set-ItResult -Skipped -Because 'the node lab is not running (./lab/node-lab/Start-NodeLab.ps1)'
        }
    }

    It 'installs the node with TLS, and NexusInfra controls the agent over https' {
        $first.Success | Should -BeTrue -Because "the install should succeed: $($first.Error)"
        ($first.Steps | Where-Object Step -EQ 'AgentProxy').Outcome | Should -Be 'Applied'
        # The last step asks NexusInfra for the node's disk: the orchestrator calls https://172.29.50.22:9101 itself.
        ($first.Steps | Where-Object Step -EQ 'AgentReachable').Outcome | Should -BeIn 'AlreadyDone', 'Applied'
        $node.health | Should -Be 'healthy'
        $node.agentUrl | Should -Be 'https://172.29.50.22:9101'
    }

    It 'NexusInfra trusts the certificate: 0.4 through NODE_EXTRA_CA_CERTS, later through its API, for this node only' {
        # Said per version, so this cannot pass because the new route silently does nothing.
        if ($settings.NEXUSINFRA_VERSION -like '0.4.*') {
            $overHttps | Should -Be '200'
        }
        else {
            ($first.Steps | Where-Object Step -EQ 'AgentAuthority').Outcome | Should -Be 'Applied'
            $node.agentCa | Should -Match '^[0-9a-f]{64}$'
            $overHttps | Should -Match '^failed' -Because 'only calls to this node trust the CA, not every call this server makes'
        }
    }

    It 'plain http to the proxy port gets no agent' {
        $overHttp | Should -Not -Be '200'
    }

    It 'keeps the key on the host for root only (mode 600)' {
        $keyMode | Should -Be '600 root'
    }

    It 'a second run changes nothing' {
        $second.Success | Should -BeTrue -Because $second.Error
        $second.Changed | Should -BeFalse
    }

    Context 'TLS turned off again' {
        BeforeAll {
            if (-not $labAvailable) {
                return
            }
            $use.Config = $proxyConfig
            $off = & $install $proxiedHost
            $offNode = & $nodeRecord
            $certificateLeft = "$((& $onHost $plainHost 'if sudo -n test -e /etc/nexusinfra/agent-proxy/agent.key; then echo yes; else echo no; fi').StdOut)".Trim()
            $plainAgain = & $fromOrchestrator 'http://172.29.50.22:9101/health'

            # Back to how the other integration tests expect node-lab2: no proxy, the agent on 9100.
            $use.Config = $plainConfig
            $restored = & $install $plainHost
        }

        It 'serves plain http through the proxy, and NexusInfra still controls the node' {
            $off.Success | Should -BeTrue -Because $off.Error
            ($off.Steps | Where-Object Step -EQ 'AgentProxy').Outcome | Should -Be 'Applied'
            ($off.Steps | Where-Object Step -EQ 'AgentReachable').Outcome | Should -BeIn 'AlreadyDone', 'Applied'
            $offNode.agentUrl | Should -Be 'http://172.29.50.22:9101'
            $plainAgain | Should -Be '200'
        }

        It 'leaves no certificate or key on the host' {
            $certificateLeft | Should -Be 'no'
        }

        It 'turns the proxy off again for the other tests' {
            $restored.Success | Should -BeTrue -Because $restored.Error
        }
    }
}
