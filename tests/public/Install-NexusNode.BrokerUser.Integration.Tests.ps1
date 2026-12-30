# Integration test: a broker user per node (Broker.PerNodeUser, K45) against the node lab
# (./lab/node-lab/Start-NodeLab.ps1). NexusFleet reaches the lab's control-plane container over ssh (127.0.0.1:2230) and
# runs rabbitmqctl in the real broker with sudo -n docker. node-lab1 is installed with the switch on:
#   - the broker has the user nexusfleet-node-lab1, with exactly the rights of Get-NexusBrokerPermission,
#   - the agent is connected to the broker as that user, and the node is healthy,
#   - the password in the agent's env file is accepted by the broker,
#   - a second run changes nothing,
#   - after Remove-NexusNode the user is gone and the same password is refused.
# The node is removed at the end, so the other integration tests install it again as they expect it.
# Skipped when the lab is not running.
# Run: Invoke-Pester -Path ./tests/public/Install-NexusNode.BrokerUser.Integration.Tests.ps1 -TagFilter Integration -Output Detailed
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll are used in It blocks and mocks; the analyzer does not look across script blocks.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Lab-only secrets, created by Start-NodeLab.ps1 in the git-ignored .keys folder, and the lab agent''s own password.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force -PassThru
    $keys = Join-Path -Path $PSScriptRoot -ChildPath '../../lab/node-lab/.keys'
    $labAvailable = (Test-Path -Path "$keys/api-token") -and (Test-Path -Path "$keys/inventory.lab.json") -and
    (Test-Connection -TargetName '127.0.0.1' -TcpPort 29400 -TimeoutSeconds 2 -Quiet) -and
    (Test-Connection -TargetName '127.0.0.1' -TcpPort 2230 -TimeoutSeconds 2 -Quiet)
    if (-not $labAvailable) {
        return
    }

    $config = & $module { param($Local) Get-NexusConfig -LocalPath $Local } "$keys/nexusinfra.lab.psd1"
    $config.Broker.PerNodeUser = $true

    $settings = @{}
    foreach ($line in Get-Content -Path "$keys/.env") {
        $key, $value = $line -split '=', 2
        $settings[$key] = $value
    }
    $token = ConvertTo-SecureString -String (Get-Content -Path "$keys/api-token" -Raw) -AsPlainText -Force
    $rabbitMqUrl = ConvertTo-SecureString -String "amqp://$($settings.RABBITMQ_USER):$($settings.RABBITMQ_PASS)@172.29.50.10:5672" -AsPlainText -Force
    $internalToken = ConvertTo-SecureString -String $settings.INTERNAL_API_TOKEN -AsPlainText -Force

    $labHost = @(Import-NexusInventory -Path "$keys/inventory.lab.json") | Where-Object Name -EQ 'node-lab1'
    $userName = 'nexusfleet-node-lab1'

    # rabbitmqctl in the lab's broker, the way NexusFleet itself does it.
    $broker = {
        param([string]$Script)
        & $module { param($Config, $Script) Invoke-NexusBrokerCommand -Config $Config -Purpose 'check the lab broker' -Script $Script } $config $Script
    }
    $getUser = { & $module { param($Config, $Name) Get-NexusBrokerUser -Config $Config -Name $Name } $config $userName }
    # Whether the broker accepts this user with this password. Only in this test the password is an argument of
    # rabbitmqctl (authenticate_user has no other way): a lab password of a user the test deletes right after.
    $authenticates = {
        param([securestring]$Password)
        if (-not $Password) {
            return $false
        }
        $plain = [System.Net.NetworkCredential]::new('', $Password).Password
        try {
            $null = & $broker -Script "rmq authenticate_user '$userName' '$plain' >/dev/null"
            $true
        }
        catch {
            $false
        }
    }
    # The password in the agent's env file on node-lab1 (root only), read over ssh as the step BrokerUser does.
    $agentPassword = {
        $ssh = & $module { param($HostInfo, $Config) Get-NexusSshParameter -HostInfo $HostInfo -Config $Config } $labHost $config
        $answer = & $module { param($Ssh) Invoke-NexusHostCommand @Ssh -Command "sudo -n sed -n 's/^RABBITMQ_URL=//p' /etc/nexusinfra/agent.env" } $ssh
        $url = "$($answer.StdOut)".Trim()
        $plain = & $module { param($Url) Get-NexusUrlPassword -Url $Url } $url
        if ($plain) {
            ConvertTo-SecureString -String $plain -AsPlainText -Force
        }
    }
}

AfterAll {
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'A broker user per node in the node lab (K45)' -Tag 'Integration' {
    BeforeAll {
        if (-not $labAvailable) {
            return
        }
        Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith { $config }
        $null = Connect-NexusInfra -Token $token

        # Each phase says when it starts: a phase that hangs is then visible in the CI log.
        $phase = { param([string]$Name) Write-Information -MessageData "[$([datetime]::UtcNow.ToString('HH:mm:ss'))] broker user test: $Name" -InformationAction Continue }
        & $phase 'the broker answers over ssh'
        $null = & $broker -Script 'rmq list_users --formatter json'
        # From a clean node: an earlier test may have left it installed with the shared user.
        & $phase 'remove node-lab1'
        $null = $labHost | Remove-NexusNode -Confirm:$false
        & $phase 'preflight'
        $preflight = @($labHost | Test-NexusHost)

        & $phase 'first install'
        $first = @($labHost | Install-NexusNode -RabbitMqUrl $rabbitMqUrl -InternalApiToken $internalToken)
        & $phase "read the broker (first install: success $($first[0].Success) $($first[0].Error))"
        $userAfterInstall = & $getUser
        $connections = (& $broker -Script 'rmq list_connections user --formatter json').StdOut | ConvertFrom-Json
        $password = & $agentPassword
        & $phase 'authenticate with the agent''s password'
        $acceptedBefore = & $authenticates -Password $password
        $nodes = @(& $module { param($Api) Invoke-NexusApi @Api -Method GET -Path '/nodes' } @{ BaseUrl = $config.Api.BaseUrl; Token = $token })

        # A real server on the node: its start command and its reports pass with the rights this user has (K51).
        & $phase 'a server on the node'
        $newServer = Join-Path -Path $PSScriptRoot -ChildPath '../../lab/node-lab/New-NexusLabServer.ps1'
        $server = & $newServer -Node 'node-lab1' -Name 'broker-it' -Token $token
        $queues = (& $broker -Script 'rmq list_queues name --formatter json').StdOut | ConvertFrom-Json
        & $newServer -Node 'node-lab1' -Name 'broker-it' -Token $token -Remove

        & $phase 'second install'
        $second = @($labHost | Install-NexusNode -RabbitMqUrl $rabbitMqUrl -InternalApiToken $internalToken)

        & $phase 'remove'
        $removed = @($labHost | Remove-NexusNode -Confirm:$false)
        $userAfterRemove = & $getUser
        $acceptedAfter = & $authenticates -Password $password
    }

    BeforeEach {
        if (-not $labAvailable) {
            Set-ItResult -Skipped -Because 'the node lab is not running (./lab/node-lab/Start-NodeLab.ps1)'
        }
    }

    It 'the preflight reaches the broker on the control plane' {
        $check = $preflight[0].Checks | Where-Object Name -EQ 'BrokerUsers'
        $check.Status | Should -Be 'Pass' -Because $check.Detail
    }

    It 'makes the users of five nodes at the same time, each its own (#319)' {
        # Install-NexusNode handles hosts in parallel, so their imports reach the broker together.
        $names = 1..5 | ForEach-Object { "nexusfleet-many-$_" }
        $manifest = (Resolve-Path -Path (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1')).ProviderPath
        try {
            $names | ForEach-Object -ThrottleLimit 5 -Parallel {
                $user = @{ name = $_; password_hash = 'kI3GCqW5JLMJa4iX1lo7X4D6XbYqlLgxIs30+P6tENUV2POR'; hashing_algorithm = 'rabbit_password_hashing_sha256'; tags = @() }
                $definitions = @{ users = @($user) } | ConvertTo-Json -Depth 4 -Compress
                $module = Import-Module -Name $using:manifest -PassThru
                & $module {
                    param($Config, $Definitions)
                    $null = Invoke-NexusBrokerCommand -Config $Config -Purpose 'import a user' -Script "rmq_import $(ConvertTo-NexusShellArgument -Value $Definitions)"
                } $using:config $definitions
            }

            $users = (& $broker -Script 'rmq list_users --formatter json').StdOut | ConvertFrom-Json
            foreach ($name in $names) { $users.user | Should -Contain $name }
        }
        finally {
            foreach ($name in $names) { $null = & $broker -Script "rmq delete_user '$name' 2>/dev/null || true" }
        }
    }

    It 'installs the node with its own broker user, with exactly the rights an agent needs' {
        $first[0].Success | Should -BeTrue -Because $first[0].Error
        ($first[0].Steps | Where-Object Step -EQ 'BrokerUser').Outcome | Should -Be 'Applied'
        $userAfterInstall.Exists | Should -BeTrue
        # Said per version, so this cannot pass because the narrow rights silently do nothing: only 0.4 lacks them.
        $nodeRouting = $settings.NEXUSINFRA_VERSION -notlike '0.4.*'
        $wanted = & $module { param($NodeRouting) Get-NexusBrokerPermission -NodeName 'node-lab1' -NodeRouting:$NodeRouting } $nodeRouting
        foreach ($right in $wanted.Keys) {
            $userAfterInstall.Permission[$right] | Should -BeExactly $wanted[$right] -Because $right
        }
    }

    It 'the node receives commands and reports back with those rights: a server runs on it' {
        $server.Status | Should -Be 'running'
        if ($settings.NEXUSINFRA_VERSION -notlike '0.4.*') {
            $queues.name | Should -Contain 'nexusinfra.node-commands.node-lab1'
            $queues.name | Should -Not -Contain 'nexusinfra.node-agent.node-lab1' -Because 'the queue every command went to is gone'
        }
    }

    It 'the agent is connected as that user, and the node is healthy' {
        @($connections).user | Should -Contain $userName
        ($nodes | Where-Object id -EQ 'node-lab1').health | Should -Be 'healthy'
    }

    It 'the broker accepts the password in the agent''s env file' {
        $acceptedBefore | Should -BeTrue
    }

    It 'a second run changes nothing' {
        $second[0].Success | Should -BeTrue -Because $second[0].Error
        $second[0].Changed | Should -BeFalse
    }

    It 'Remove-NexusNode deletes the user, and the old password is refused' {
        $removed[0].Success | Should -BeTrue -Because $removed[0].Error
        $removed[0].BrokerUser | Should -Be 'Removed'
        $userAfterRemove.Exists | Should -BeFalse
        $acceptedAfter | Should -BeFalse
    }
}
