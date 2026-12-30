# Integration test: TLS between the agent and the broker (Broker.Tls, K53) in the node lab. The lab's broker has the files
# of Export-NexusFleetCertificate -ServerFolder, the ones docs/security.md tells an administrator to copy.
# node-lab1 is installed with the plain connection, moved to TLS, and back. The broker itself says whether the connection
# of the agent is encrypted (rabbitmqctl list_connections). A certificate for another address must be refused.
# Skipped when the lab is not running.
# Run: Invoke-Pester -Path ./tests/public/Install-NexusNode.BrokerTls.Integration.Tests.ps1 -TagFilter Integration -Output Detailed
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll are used in It blocks and mocks; the analyzer does not look across script blocks.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Lab-only secrets, created by Start-NodeLab.ps1 in the git-ignored .keys folder.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force -PassThru
    $lab = Join-Path -Path $PSScriptRoot -ChildPath '../../lab/node-lab'
    $keys = Join-Path -Path $lab -ChildPath '.keys'
    $labAvailable = (Test-Path -Path "$keys/api-token") -and (Test-Path -Path "$keys/server/broker-tls/broker.crt") -and
    (Test-Connection -TargetName '127.0.0.1' -TcpPort 29400 -TimeoutSeconds 2 -Quiet)
    if (-not $labAvailable) {
        return
    }

    $readConfig = { & $module { param($Local) Get-NexusConfig -LocalPath $Local } "$keys/nexusinfra.lab.psd1" }
    $plainConfig = & $readConfig
    $tlsConfig = & $readConfig
    $tlsConfig.Broker.Tls = $true
    $tlsConfig.Broker.Port = 5671
    # The mock of Get-NexusConfig reads this holder, so a test can switch the config.
    $use = @{ Config = $plainConfig }

    $settings = @{}
    foreach ($line in Get-Content -Path "$keys/.env") {
        $key, $value = $line -split '=', 2
        $settings[$key] = $value
    }
    $token = ConvertTo-SecureString -String (Get-Content -Path "$keys/api-token" -Raw) -AsPlainText -Force
    $rabbitMqUrl = ConvertTo-SecureString -String "amqp://$($settings.RABBITMQ_USER):$($settings.RABBITMQ_PASS)@172.29.50.10:5672" -AsPlainText -Force
    $internalToken = ConvertTo-SecureString -String $settings.INTERNAL_API_TOKEN -AsPlainText -Force
    $labHost = @(Import-NexusInventory -Path "$keys/inventory.lab.json") | Where-Object Name -EQ 'node-lab1'
    # The same plain URL every time: with Broker.Tls, NexusFleet itself turns it into amqps:// on port 5671.
    $install = { $labHost | Install-NexusNode -RabbitMqUrl $rabbitMqUrl -InternalApiToken $internalToken -Confirm:$false }

    # Every connection the broker has, as text for a failed test, and which of node-lab1's are encrypted. The name starts
    # with the address the connection comes from: '172.29.50.21:41234 -> 172.29.50.10:5671'.
    $seen = [System.Collections.Generic.List[string]]::new()
    $encrypted = {
        $json = "$(docker exec nexusfleet-node-lab-rabbitmq rabbitmqctl -q list_connections name ssl --formatter json 2>&1)"
        $seen.Add($json)
        @($json | ConvertFrom-Json | Where-Object name -Match '^(::ffff:)?172\.29\.50\.21:').ssl
    }
}

AfterAll {
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'TLS between the agent and the broker in the node lab (K53)' -Tag 'Integration' {
    BeforeAll {
        if (-not $labAvailable) {
            return
        }
        Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith { $use.Config }
        $null = Connect-NexusInfra -Token $token

        $plain = & $install
        $plainConnections = @(& $encrypted)

        $use.Config = $tlsConfig
        $first = & $install
        $tlsConnections = @(& $encrypted)
        $second = & $install

        # Node checks the name in the certificate: the lab's certificate is for 172.29.50.10, not for this alias.
        $wrongName = "require('tls').connect({ host: '172.29.50.10', port: 5671, ca: require('fs').readFileSync('/etc/nexusfleet/nexusfleet-ca.pem'), servername: 'other.example.com' }).on('secureConnect', () => { console.log('accepted'); process.exit(0) }).on('error', e => { console.log(e.code); process.exit(0) })"
        $refused = "$(docker compose --project-directory $lab --env-file "$keys/.env" exec -T orchestrator node -e $wrongName 2>&1)"

        # Back to how the other integration tests expect node-lab1.
        $use.Config = $plainConfig
        $restored = & $install
        $restoredConnections = @(& $encrypted)
    }

    BeforeEach {
        if (-not $labAvailable) {
            Set-ItResult -Skipped -Because 'the node lab is not running (./lab/node-lab/Start-NodeLab.ps1)'
        }
    }

    It 'starts from a plain connection' {
        $plain.Success | Should -BeTrue -Because $plain.Error
        $plainConnections | Should -Contain $false -Because $seen[0]
    }

    It 'moves the agent to TLS: every connection of the node is encrypted, and the node is healthy' {
        $first.Success | Should -BeTrue -Because $first.Error
        ($first.Steps | Where-Object Step -EQ 'AgentContainer').Outcome | Should -Be 'Applied'
        $tlsConnections | Should -Not -BeNullOrEmpty -Because $seen[1]
        $tlsConnections | Should -Not -Contain $false
    }

    It 'a second run changes nothing' {
        $second.Success | Should -BeTrue -Because $second.Error
        $second.Changed | Should -BeFalse
    }

    It 'a client that expects another name refuses the broker' {
        $refused | Should -Match 'ERR_TLS_CERT_ALTNAME_INVALID'
    }

    It 'goes back to the plain connection when Broker.Tls is off again' {
        $restored.Success | Should -BeTrue -Because $restored.Error
        $restoredConnections | Should -Contain $false -Because $seen[2]
        $restoredConnections | Should -Not -Contain $true
    }
}
