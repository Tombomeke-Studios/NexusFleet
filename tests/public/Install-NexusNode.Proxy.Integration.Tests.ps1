# Integration test: the agent proxy (Agent.Proxy, K33) against the node lab (./lab/node-lab/Start-NodeLab.ps1).
# node-lab2 is installed with the proxy on and the orchestrator's lab address (172.29.50.11) as the only allowed one.
# Then, from node-lab1 (a neighbour on the same network, not in the allowlist):
#   - the agent's own port 9100 refuses the connection (published on 127.0.0.1 only),
#   - the proxy's port 9101 accepts the connection but closes it without an answer,
# while NexusInfra still controls the node through the proxy (the step AgentReachable), and the agent answers on the
# host itself. A second run changes nothing. At the end the proxy is turned off again, which must give back a normal
# agent on 9100 and no proxy, so the other integration tests find node-lab2 as they expect it.
# Skipped when the lab is not running.
# Run: Invoke-Pester -Path ./tests/public/Install-NexusNode.Proxy.Integration.Tests.ps1 -TagFilter Integration -Output Detailed
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll are used in It blocks and mocks; the analyzer does not look across script blocks.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Lab-only secrets, created by Start-NodeLab.ps1 in the git-ignored .keys folder.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force -PassThru
    $keys = Join-Path -Path $PSScriptRoot -ChildPath '../../lab/node-lab/.keys'
    $labAvailable = (Test-Path -Path "$keys/api-token") -and (Test-Path -Path "$keys/inventory.lab.json") -and
    (Test-Connection -TargetName '127.0.0.1' -TcpPort 29400 -TimeoutSeconds 2 -Quiet)
    if (-not $labAvailable) {
        return
    }

    $readConfig = { & $module { param($Local) Get-NexusConfig -LocalPath $Local } "$keys/nexusinfra.lab.psd1" }
    $plainConfig = & $readConfig
    # The route without the proxy, which is on by default (K54).
    $plainConfig.Agent.Proxy.Enabled = $false
    $proxyConfig = & $readConfig
    $proxyConfig.Agent.Proxy.Enabled = $true
    # The orchestrator of the lab (lab/node-lab/docker-compose.yml): the one address that may reach the agents.
    $proxyConfig.Agent.Proxy.AllowFrom = @('172.29.50.11')
    # The mock of Get-NexusConfig reads this holder, so a test can switch the config.
    $use = @{ Config = $proxyConfig }

    $settings = @{}
    foreach ($line in Get-Content -Path "$keys/.env") {
        $key, $value = $line -split '=', 2
        $settings[$key] = $value
    }
    $token = ConvertTo-SecureString -String (Get-Content -Path "$keys/api-token" -Raw) -AsPlainText -Force
    $rabbitMqUrl = ConvertTo-SecureString -String "amqp://$($settings.RABBITMQ_USER):$($settings.RABBITMQ_PASS)@172.29.50.10:5672" -AsPlainText -Force
    $internalToken = ConvertTo-SecureString -String $settings.INTERNAL_API_TOKEN -AsPlainText -Force

    $labHosts = @(Import-NexusInventory -Path "$keys/inventory.lab.json")
    $neighbour = $labHosts | Where-Object Name -EQ 'node-lab1'
    $plainHost = $labHosts | Where-Object Name -EQ 'node-lab2'
    # The inventory gives node-lab2 an explicit agentUrl on 9100; with the proxy it is the proxy's port.
    $proxiedHost = $plainHost.PSObject.Copy()
    $proxiedHost.AgentUrl = 'http://172.29.50.22:9101'

    $onHost = {
        param([pscustomobject]$HostInfo, [string]$Command)
        $ssh = @{
            HostName = $HostInfo.Address; Port = $HostInfo.Port; UserName = $HostInfo.User
            KeyFile = $HostInfo.KeyFile; KnownHostsFile = $plainConfig.Ssh.KnownHostsFile
        }
        & $module { param($Ssh, $Command) Invoke-NexusHostCommand @Ssh -Command $Command } $ssh $Command
    }
    # Opens a TCP connection with bash (the lab hosts have no curl), sends GET /health, and prints what comes back.
    # "refused" when nothing listens there for this caller.
    $askHealth = {
        param([pscustomobject]$From, [string]$Address, [int]$Port)
        $script = "timeout 5 bash -c 'exec 3<>/dev/tcp/$Address/$Port || exit 7; printf ""GET /health HTTP/1.0\r\n\r\n"" >&3; cat <&3' 2>/dev/null; " +
        'code=$?; if [ $code -eq 7 ] || [ $code -eq 1 ]; then echo refused; fi; true'
        "$((& $onHost $From $script).StdOut)"
    }
}

AfterAll {
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'The agent proxy in the node lab (K33)' -Tag 'Integration' {
    BeforeAll {
        if (-not $labAvailable) {
            return
        }
        Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith { $use.Config }
        $null = Connect-NexusInfra -Token $token

        # From the open route to the proxy: the tests before this one left the default, which has the proxy.
        $use.Config = $plainConfig
        $null = $plainHost | Install-NexusNode -RabbitMqUrl $rabbitMqUrl -InternalApiToken $internalToken -Confirm:$false
        $use.Config = $proxyConfig
        $first = $proxiedHost | Install-NexusNode -RabbitMqUrl $rabbitMqUrl -InternalApiToken $internalToken -Confirm:$false
        $second = $proxiedHost | Install-NexusNode -RabbitMqUrl $rabbitMqUrl -InternalApiToken $internalToken -Confirm:$false
        $agentPort = & $askHealth $neighbour '172.29.50.22' 9100
        $proxyPort = & $askHealth $neighbour '172.29.50.22' 9101
        $onItself = & $askHealth $plainHost '127.0.0.1' 9100
        $published = "$((& $onHost $plainHost 'sudo -n docker port nexusinfra-node-agent').StdOut)".Trim()
    }

    BeforeEach {
        if (-not $labAvailable) {
            Set-ItResult -Skipped -Because 'the node lab is not running (./lab/node-lab/Start-NodeLab.ps1)'
        }
    }

    It 'installs the node with the proxy, and NexusInfra still controls the agent through it' {
        $first.Success | Should -BeTrue -Because "the install should succeed: $($first.Error)"
        ($first.Steps | Where-Object Step -EQ 'AgentProxy').Outcome | Should -Be 'Applied'
        # The last step calls the agent through NexusInfra, so from 172.29.50.11 through the proxy.
        ($first.Steps | Where-Object Step -EQ 'AgentReachable').Outcome | Should -BeIn 'AlreadyDone', 'Applied'
        $node = & $module { param($Api) Invoke-NexusApi @Api -Method GET -Path '/nodes' } @{ BaseUrl = $plainConfig.Api.BaseUrl; Token = $token } |
            Where-Object id -EQ $plainHost.Name
        $node.health | Should -Be 'healthy'
        $node.agentUrl | Should -Be 'http://172.29.50.22:9101'
    }

    It 'publishes the agent on 127.0.0.1 only' {
        $published | Should -Be '9100/tcp -> 127.0.0.1:9100'
    }

    It 'a neighbour on the same network cannot reach the agent''s port' {
        $agentPort | Should -Match 'refused'
    }

    It 'a neighbour outside the allowlist gets no answer from the proxy' {
        $proxyPort | Should -Not -Match 'HTTP/'
    }

    It 'the agent itself is up: it answers on the host' {
        $onItself | Should -Match 'HTTP/1\.[01] 200'
    }

    It 'a second run changes nothing' {
        $second.Success | Should -BeTrue -Because $second.Error
        $second.Changed | Should -BeFalse
    }

    Context 'turned off again' {
        BeforeAll {
            if (-not $labAvailable) {
                return
            }
            $use.Config = $plainConfig
            $off = $plainHost | Install-NexusNode -RabbitMqUrl $rabbitMqUrl -InternalApiToken $internalToken -Confirm:$false
            $proxyLeft = "$((& $onHost $plainHost 'if sudo -n docker inspect nexusfleet-agent-proxy >/dev/null 2>&1; then echo yes; else echo no; fi').StdOut)".Trim()
            $agentAgain = & $askHealth $neighbour '172.29.50.22' 9100
        }

        It 'removes the proxy and publishes the agent as before' {
            $off.Success | Should -BeTrue -Because $off.Error
            ($off.Steps | Where-Object Step -EQ 'AgentProxy').Outcome | Should -Be 'Applied'
            $proxyLeft | Should -Be 'no'
            $agentAgain | Should -Match 'HTTP/1\.[01] 200'
        }
    }
}
