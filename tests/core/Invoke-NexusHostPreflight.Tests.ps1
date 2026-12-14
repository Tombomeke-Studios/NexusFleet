[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks and mocks; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    foreach ($file in 'core/ConvertTo-NexusCommandResult', 'transports/Invoke-NexusSshClient', 'transports/Invoke-NexusHostCommand',
        'utils/Initialize-NexusRunContext', 'utils/Write-NexusLog', 'utils/Get-NexusSshParameter', 'utils/ConvertFrom-NexusFactLine', 'core/Invoke-NexusHostPreflight',
        'utils/ConvertFrom-NexusJumpHost', 'utils/Test-NexusLoopbackHost', 'utils/Get-NexusUserFolder',
        'core/Register-NexusConnector', 'core/Get-NexusConnector', 'core/Invoke-NexusPlatformOperation', 'connectors/NexusInfra/Connector') {
        . (Join-Path -Path $PSScriptRoot -ChildPath "../../src/$file.ps1")
    }

    $hostInfo = [pscustomobject]@{
        PSTypeName = 'NexusFleet.Host'; Name = 'node-web01'; Address = '10.0.0.5'; Port = 22; User = 'fleet'
        Location = 'home'; Role = $null; KeyFile = $null; AgentUrl = 'http://10.0.0.5:9100'
    }
    $config = @{
        Platform  = 'NexusInfra'
        Broker    = @{ Host = 'broker.example.com'; Port = 5672 }
        Ssh       = @{ ConnectTimeoutSeconds = 7; KnownHostsFile = '' }
        Preflight = @{ MinDiskFreeMB = 2048; SupportedOs = @('ubuntu'); ThrottleLimit = 10 }
    }

    # The facts script answers with key=value lines; tests change one fact at a time.
    function Get-FactsResult {
        param([hashtable]$Change = @{})
        $facts = [ordered]@{ os = 'ubuntu'; osversion = '24.04'; sudo = 'yes'; diskfreemb = '20000'; docker = 'Docker version 27.3.1'; broker = 'yes' }
        foreach ($key in $Change.Keys) { $facts[$key] = $Change[$key] }
        ConvertTo-NexusCommandResult -HostName '10.0.0.5' -ExitCode 0 -StdOut ($facts.Keys | ForEach-Object { "$_=$($facts[$_])" })
    }
}

Describe 'Invoke-NexusHostPreflight' {
    BeforeEach {
        $facts = @{}
        Mock -CommandName Invoke-NexusHostCommand -ParameterFilter { $Command -eq 'true' } -MockWith {
            ConvertTo-NexusCommandResult -HostName '10.0.0.5' -ExitCode 0
        }
        Mock -CommandName Invoke-NexusHostCommand -ParameterFilter { $Command -like '*os-release*' } -MockWith { Get-FactsResult -Change $facts }
    }

    It 'passes every check on a ready host and returns one result object' {
        $result = Invoke-NexusHostPreflight -HostInfo $hostInfo -Config $config

        $result.PSObject.TypeNames | Should -Contain 'NexusFleet.PreflightResult'
        $result.Host | Should -Be 'node-web01'
        $result.Address | Should -Be '10.0.0.5'
        $result.Success | Should -BeTrue
        $result.Step | Should -BeNullOrEmpty
        $result.Checks.Name | Should -Be @('Reachable', 'SshAuth', 'OS', 'Sudo', 'DiskSpace', 'Docker', 'Broker')
        $result.Checks.Status | Should -Be @('Pass', 'Pass', 'Pass', 'Pass', 'Pass', 'Pass', 'Pass')
    }

    It 'uses the host''s address, port, user and key and the configured ssh settings' {
        $withKey = $hostInfo.PSObject.Copy()
        $withKey.KeyFile = 'C:\keys\fleet'
        $sshConfig = @{ Platform = 'NexusInfra'; Broker = $config.Broker; Preflight = $config.Preflight; Ssh = @{ ConnectTimeoutSeconds = 7; KnownHostsFile = 'C:\keys\known_hosts' } }

        $null = Invoke-NexusHostPreflight -HostInfo $withKey -Config $sshConfig

        Should -Invoke -CommandName Invoke-NexusHostCommand -ParameterFilter {
            $HostName -eq '10.0.0.5' -and $Port -eq 22 -and $UserName -eq 'fleet' -and $KeyFile -eq 'C:\keys\fleet' -and
            $KnownHostsFile -eq 'C:\keys\known_hosts' -and $ConnectTimeoutSeconds -eq 7
        }
    }

    It 'checks the configured broker address from the host' {
        $null = Invoke-NexusHostPreflight -HostInfo $hostInfo -Config $config

        Should -Invoke -CommandName Invoke-NexusHostCommand -ParameterFilter { $Command -like '*/dev/tcp/broker.example.com/5672*' }
    }

    Context 'a host with reach outbound' {
        BeforeAll {
            $outbound = $hostInfo.PSObject.Copy()
            $outbound | Add-Member -NotePropertyName Reach -NotePropertyValue 'outbound'
            $outbound.AgentUrl = $null
            $linkUrl = 'wss://nexus.example.com/agent-link'
        }

        It 'also checks from the host that the agent link''s address can be reached' {
            $facts = @{ agentlink = 'yes' }

            $result = Invoke-NexusHostPreflight -HostInfo $outbound -Config $config -LinkUrl $linkUrl

            $result.Success | Should -BeTrue
            $result.Checks.Name | Should -Be @('Reachable', 'SshAuth', 'OS', 'Sudo', 'DiskSpace', 'Docker', 'Broker', 'AgentLink')
            Should -Invoke -CommandName Invoke-NexusHostCommand -ParameterFilter { $Command -like '*/dev/tcp/nexus.example.com/443*' }
        }

        It 'puts the link check on a line of its own, after the broker check (#109)' {
            $sent = @{}
            Mock -CommandName Invoke-NexusHostCommand -ParameterFilter { $Command -like '*os-release*' } -MockWith {
                $sent.Script = $Command
                Get-FactsResult -Change @{ agentlink = 'yes' }
            }

            $null = Invoke-NexusHostPreflight -HostInfo $outbound -Config $config -LinkUrl $linkUrl

            # Glued to the line before, "fi" and "if" become one word bash cannot parse, and the broker check fails.
            $lines = @($sent.Script -split "`n" | Where-Object { $_ -like 'if *' })
            $lines | Where-Object { $_ -like '*/dev/tcp/nexus.example.com/443*' } | Should -HaveCount 1
            foreach ($line in $lines) {
                $line.TrimEnd() | Should -BeLike '*; fi' -Because "every check must be a complete command: $line"
                $line | Should -Not -BeLike '*fiif*'
            }
        }

        It 'fails AgentLink when the host cannot reach the link''s address' {
            $facts = @{ agentlink = 'no' }

            $result = Invoke-NexusHostPreflight -HostInfo $outbound -Config $config -LinkUrl $linkUrl

            $result.Success | Should -BeFalse
            $result.Step | Should -Be 'AgentLink'
            $result.Error | Should -BeLike '*nexus.example.com:443*not reachable*'
        }

        It 'fails AgentLink when the control plane does not support the agent link' {
            $facts = @{ agentlink = 'yes' }

            $result = Invoke-NexusHostPreflight -HostInfo $outbound -Config $config -LinkUrl $linkUrl -LinkUnsupported

            $result.Step | Should -Be 'AgentLink'
            $result.Error | Should -BeLike '*does not support the agent link*'
        }

        It 'fails AgentLink without asking the host when the link URL is on localhost' {
            $facts = @{ agentlink = 'yes' }

            $result = Invoke-NexusHostPreflight -HostInfo $outbound -Config $config -LinkUrl 'ws://localhost:9400/agent-link'

            $result.Step | Should -Be 'AgentLink'
            $result.Error | Should -BeLike "*points to this computer's own address*Fix: set PANEL_URL*Agent.Link.Url*config.psd1*"
        }

        It 'fails AgentLink when there is no link URL' {
            $result = Invoke-NexusHostPreflight -HostInfo $outbound -Config $config

            $result.Step | Should -Be 'AgentLink'
            $result.Error | Should -BeLike '*no agent link URL*'
        }
    }

    It 'fails Broker without asking the host when Broker.Host is localhost (NexusFleet on the control plane)' {
        $local = @{} + $config
        $local.Broker = @{ Host = 'localhost'; Port = 5672 }
        $sent = @{}
        Mock -CommandName Invoke-NexusHostCommand -ParameterFilter { $Command -like '*os-release*' } -MockWith {
            $sent.Script = $Command
            Get-FactsResult
        }

        $result = Invoke-NexusHostPreflight -HostInfo $hostInfo -Config $local

        $result.Step | Should -Be 'Broker'
        $result.Error | Should -BeLike "*Broker.Host is localhost*Fix: set PANEL_URL*Broker.Host*Broker = @{ Host = 'nexus.example.com' }*"
        $sent.Script | Should -Not -BeLike '*/dev/tcp/localhost*'
    }

    It 'names the jump host in the fix when a host behind one cannot be reached' {
        $behind = [pscustomobject]@{
            PSTypeName = 'NexusFleet.Host'; Name = 'node-az01'; Address = '10.1.0.4'; Port = 22; User = 'azureuser'
            Location = 'azure'; Role = $null; KeyFile = $null; AgentUrl = $null; Reach = 'direct'
            JumpHost = 'azureuser@bastion.example.com:22'; JumpKeyFile = $null
        }
        Mock -CommandName Invoke-NexusHostCommand -ParameterFilter { $Command -eq 'true' } -MockWith {
            ConvertTo-NexusCommandResult -HostName '10.1.0.4' -ExitCode 255 -StdErr 'Connection closed by UNKNOWN port 65535'
        }

        $result = Invoke-NexusHostPreflight -HostInfo $behind -Config $config

        $result.Step | Should -Be 'Reachable'
        $result.Error | Should -BeLike '*Fix: check that the jump host azureuser@bastion.example.com:22 lets you in*reaches 10.1.0.4 on port 22*'
        Should -Invoke -CommandName Invoke-NexusHostCommand -ParameterFilter { $JumpHostName -eq 'bastion.example.com' -and $JumpUserName -eq 'azureuser' }
    }

    It 'points a host it cannot reach directly to a jump host' {
        Mock -CommandName Invoke-NexusHostCommand -ParameterFilter { $Command -eq 'true' } -MockWith {
            ConvertTo-NexusCommandResult -HostName '10.0.0.5' -ExitCode 255 -StdErr 'ssh: connect to host 10.0.0.5 port 22: Connection timed out'
        }

        $result = Invoke-NexusHostPreflight -HostInfo $hostInfo -Config $config

        $result.Error | Should -BeLike '*only a private address*needs a jumpHost in the inventory*'
    }

    It 'only warns when Docker is missing, because the install adds it' {
        $facts = @{ docker = '' }

        $result = Invoke-NexusHostPreflight -HostInfo $hostInfo -Config $config

        $result.Success | Should -BeTrue
        ($result.Checks | Where-Object Name -EQ 'Docker').Status | Should -Be 'Warning'
    }

    Context 'a host that is not ready' {
        It 'stops at Reachable when ssh cannot connect, and runs no other check' {
            Mock -CommandName Invoke-NexusHostCommand -ParameterFilter { $Command -eq 'true' } -MockWith {
                ConvertTo-NexusCommandResult -HostName '10.0.0.5' -ExitCode 255 -StdErr 'ssh: connect to host 10.0.0.5 port 22: Connection timed out'
            }

            $result = Invoke-NexusHostPreflight -HostInfo $hostInfo -Config $config

            $result.Success | Should -BeFalse
            $result.Step | Should -Be 'Reachable'
            $result.Error | Should -Match 'Connection timed out'
            $result.Error | Should -BeLike '*Fix: check that the host is on*port 22 is open from this machine*'
            Should -Invoke -CommandName Invoke-NexusHostCommand -ParameterFilter { $Command -like '*os-release*' } -Times 0 -Exactly
        }

        It 'reports SshAuth when the host answers but refuses the key' {
            Mock -CommandName Invoke-NexusHostCommand -ParameterFilter { $Command -eq 'true' } -MockWith {
                ConvertTo-NexusCommandResult -HostName '10.0.0.5' -ExitCode 255 -StdErr 'fleet@10.0.0.5: Permission denied (publickey).'
            }

            $result = Invoke-NexusHostPreflight -HostInfo $hostInfo -Config $config

            $result.Step | Should -Be 'SshAuth'
            ($result.Checks | Where-Object Name -EQ 'Reachable').Status | Should -Be 'Pass'
            $result.Error | Should -BeLike '*Fix: check the user and keyFile in the inventory*authorized_keys of fleet*Add-NexusNode -Address 10.0.0.5 -User fleet prepares it*'
            $result.Error | Should -Not -BeLike '*..*'
        }

        It 'puts -Port in the Add-NexusNode line of a host on another port (#229)' {
            Mock -CommandName Invoke-NexusHostCommand -ParameterFilter { $Command -eq 'true' } -MockWith {
                ConvertTo-NexusCommandResult -HostName '10.0.0.5' -ExitCode 255 -StdErr 'Permission denied (publickey).'
            }
            $onPort = $hostInfo.PSObject.Copy()
            $onPort.Port = 2222

            (Invoke-NexusHostPreflight -HostInfo $onPort -Config $config).Error | Should -BeLike '*Add-NexusNode -Address 10.0.0.5 -User fleet -Port 2222 prepares it*'
        }

        It 'fails <Check> when <Fact> is <Value>' -ForEach @(
            @{ Check = 'OS'; Fact = 'os'; Value = 'centos'; Detail = '*centos*ubuntu*Fix: use a supported OS*' }
            @{ Check = 'Sudo'; Fact = 'sudo'; Value = 'no'; Detail = '*sudo*password*Fix: Add-NexusNode -Address 10.0.0.5 -User fleet sets it up*or on the host, as root:*NOPASSWD:ALL*/etc/sudoers.d/*' }
            @{ Check = 'DiskSpace'; Fact = 'diskfreemb'; Value = '500'; Detail = '*500 MB*2048 MB*Fix: free up or add disk space*' }
            @{ Check = 'Broker'; Fact = 'broker'; Value = 'no'; Detail = '*broker.example.com:5672*Fix: on the control plane*BROKER_BIND*' }
        ) {
            $facts = @{ $Fact = $Value }

            $result = Invoke-NexusHostPreflight -HostInfo $hostInfo -Config $config

            $result.Success | Should -BeFalse
            $result.Step | Should -Be $Check
            $failed = $result.Checks | Where-Object Name -EQ $Check
            $failed.Status | Should -Be 'Fail'
            $failed.Detail | Should -BeLike $Detail
        }

        It 'reports every failed check, and Step is the first one' {
            $facts = @{ sudo = 'no'; diskfreemb = '100' }

            $result = Invoke-NexusHostPreflight -HostInfo $hostInfo -Config $config

            $result.Step | Should -Be 'Sudo'
            @($result.Checks | Where-Object Status -EQ 'Fail').Name | Should -Be @('Sudo', 'DiskSpace')
        }

        It 'reports the ssh error, not an empty OS, when the connection fails while reading the facts (#281)' {
            Mock -CommandName Invoke-NexusHostCommand -ParameterFilter { $Command -like '*os-release*' } -MockWith {
                ConvertTo-NexusCommandResult -HostName '10.0.0.5' -ExitCode 255 -StdErr 'Connection reset by 10.0.0.5 port 22'
            }

            $result = Invoke-NexusHostPreflight -HostInfo $hostInfo -Config $config

            $result.Success | Should -BeFalse
            $result.Step | Should -Be 'Preflight'
            $result.Error | Should -Match 'Connection reset by 10.0.0.5 port 22'
            @($result.Checks | Where-Object Status -EQ 'Fail') | Should -BeNullOrEmpty
        }

        It 'never throws: an unexpected error becomes a failed result' {
            Mock -CommandName Invoke-NexusHostCommand -ParameterFilter { $Command -eq 'true' } -MockWith { throw 'something unexpected' }

            $result = Invoke-NexusHostPreflight -HostInfo $hostInfo -Config $config

            $result.Success | Should -BeFalse
            $result.Step | Should -Be 'Preflight'
            $result.Error | Should -Match 'something unexpected'
        }
    }

    It 'logs every check to the host''s log when a run context is given' {
        $runContext = Initialize-NexusRunContext -LogRoot $TestDrive
        $facts = @{ docker = '' }

        $null = Invoke-NexusHostPreflight -HostInfo $hostInfo -Config $config -RunContext $runContext

        $log = (Get-Content -Path (Join-Path -Path $runContext.LogDirectory -ChildPath 'node-web01.log')) -join "`n"
        $log | Should -Match 'step=OS .*Pass'
        $log | Should -Match 'WARNING .*step=Docker'
    }

    Context 'the platform''s own checks' {
        It 'has none of NexusInfra''s checks for a platform without GetHostChecks' {
            Register-NexusConnector -Name 'Bare'
            $bare = $config.Clone()
            $bare.Platform = 'Bare'

            $result = Invoke-NexusHostPreflight -HostInfo $hostInfo -Config $bare

            $result.Success | Should -BeTrue
            $result.Checks.Name | Should -Be @('Reachable', 'SshAuth', 'OS', 'Sudo', 'DiskSpace', 'Docker')
            Should -Invoke -CommandName Invoke-NexusHostCommand -ParameterFilter { $Command -like '*/dev/tcp/*' } -Times 0 -Exactly
        }

        It 'runs a check of another platform, with its fix' {
            Register-NexusConnector -Name 'Probe' -Operation @{
                GetHostChecks = { [pscustomobject]@{ Name = 'Port9001'; Test = 'true'; Pass = 'free'; Fail = 'port 9001 is taken'; Fix = 'Fix: stop what uses it.' } }
            }
            $probe = $config.Clone()
            $probe.Platform = 'Probe'
            $facts = @{ port9001 = 'no' }

            $result = Invoke-NexusHostPreflight -HostInfo $hostInfo -Config $probe

            $result.Step | Should -Be 'Port9001'
            $result.Error | Should -Be 'port 9001 is taken. Fix: stop what uses it.'
        }

        It 'fails at Preflight, without throwing, for a platform no connector has' {
            $unknown = $config.Clone()
            $unknown.Platform = 'Nope'

            $result = Invoke-NexusHostPreflight -HostInfo $hostInfo -Config $unknown

            $result.Success | Should -BeFalse
            $result.Step | Should -Be 'Preflight'
            $result.Error | Should -BeLike "*'Nope'*"
        }
    }
}
