# The runner's functions (runner/NexusFleetRunner.ps1), each called directly: the routes without a server, the queue
# with real thread jobs, and the install with Connect-NexusInfra and Add-NexusNode mocked.
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks and mocks; the analyzer does not look across script blocks.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Tests: fake tokens made on the spot.')]
param()

BeforeAll {
    $null = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force -PassThru
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../runner/NexusFleetRunner.ps1')
    $savedUserFolder = $env:NEXUSFLEET_HOME
    $env:NEXUSFLEET_HOME = Join-Path -Path $TestDrive -ChildPath 'user-folder'

    $internal = 'internal-test-token-1234567890'
    $environment = @{
        INTERNAL_API_TOKEN     = $internal
        NEXUSFLEET_PANEL_URL   = 'http://orchestrator:9200/'
        NEXUSFLEET_BROKER_HOST = '10.0.0.2'
        RABBITMQ_USER          = 'agents'
        RABBITMQ_PASS          = 'p@ss:word'
    }
    $validBody = '{"address":"10.0.0.5","user":"fleet","port":2222,"name":"node-a","location":"home","apiToken":"nxi_testtoken"}'

    function Get-TestState {
        param([scriptblock]$StartJob = { param($Job, $ApiToken) $null = $Job, $ApiToken })
        Initialize-NexusRunnerState -InternalApiToken (ConvertTo-SecureString -String $internal -AsPlainText -Force) `
            -PublicKey 'ssh-ed25519 AAAAtest nexusfleet-runner' -StartJob $StartJob
    }
}

AfterAll {
    $env:NEXUSFLEET_HOME = $savedUserFolder
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'Get-NexusRunnerSetting' {
    It 'names every missing variable at once' {
        { Get-NexusRunnerSetting -Environment @{ INTERNAL_API_TOKEN = 'x' } } |
            Should -Throw '*NEXUSFLEET_PANEL_URL, NEXUSFLEET_BROKER_HOST, RABBITMQ_USER, RABBITMQ_PASS*'
    }

    It 'builds the broker URL the nodes get, with the password encoded, and port 5672 by default' {
        $settings = Get-NexusRunnerSetting -Environment $environment

        ConvertFrom-SecureString -SecureString $settings.RabbitMqUrl -AsPlainText |
            Should -Be 'amqp://agents:p%40ss%3Aword@10.0.0.2:5672'
        $settings.PanelUrl | Should -Be 'http://orchestrator:9200'
        ConvertFrom-SecureString -SecureString $settings.InternalApiToken -AsPlainText | Should -Be $internal
    }

    It 'refuses a broker address that only works on the control plane itself, and says what to set' {
        foreach ($address in '127.0.0.1', '0.0.0.0') {
            $wrong = @{} + $environment
            $wrong.NEXUSFLEET_BROKER_HOST = $address
            { Get-NexusRunnerSetting -Environment $wrong } | Should -Throw '*cannot use to reach the broker*Fix: set NEXUSFLEET_BROKER_HOST*'
        }
    }

    It 'takes BROKER_PORT when it is set' {
        $settings = Get-NexusRunnerSetting -Environment ($environment + @{ BROKER_PORT = '5673' })

        $settings.BrokerPort | Should -Be 5673
    }
}

Describe 'Initialize-NexusRunnerFolder' {
    It 'makes the key once, and writes a config NexusFleet can read' {
        Mock ssh-keygen {
            $path = $args[[array]::IndexOf($args, '-f') + 1]
            Set-Content -Path $path -Value 'private'
            Set-Content -Path "$path.pub" -Value 'ssh-ed25519 AAAAnew nexusfleet-runner'
            $global:LASTEXITCODE = 0
        }
        $folder = Join-Path -Path $TestDrive -ChildPath 'data'
        $settings = Get-NexusRunnerSetting -Environment $environment

        $first = Initialize-NexusRunnerFolder -Folder $folder -Setting $settings
        $null = Initialize-NexusRunnerFolder -Folder $folder -Setting $settings

        Should -Invoke ssh-keygen -Times 1 -Exactly
        $first.PublicKey | Should -Be 'ssh-ed25519 AAAAnew nexusfleet-runner'
        $config = Import-PowerShellDataFile -Path $first.ConfigPath
        $config.Api.BaseUrl | Should -Be 'http://orchestrator:9200'
        $config.Api.AllowUnencryptedHttp | Should -BeTrue
        $config.Broker.Host | Should -Be '10.0.0.2'
        $config.Ssh.KnownHostsFile | Should -BeLike '*known_hosts'
        $config.ContainsKey('Agent') | Should -BeFalse
    }

    It 'sets the agent image and who may reach the agents only when they are given' {
        Mock ssh-keygen {
            $path = $args[[array]::IndexOf($args, '-f') + 1]
            Set-Content -Path $path -Value 'private'
            Set-Content -Path "$path.pub" -Value 'ssh-ed25519 AAAAnew nexusfleet-runner'
            $global:LASTEXITCODE = 0
        }
        $withImage = $environment.Clone()
        $withImage['NEXUSFLEET_AGENT_IMAGE'] = '172.29.50.30:5000/nexusinfra/node-agent:dev'
        $withImage['NEXUSFLEET_ALLOW_FROM'] = '10.0.0.2, 10.0.0.3'
        $settings = Get-NexusRunnerSetting -Environment $withImage

        $folder = Initialize-NexusRunnerFolder -Folder (Join-Path -Path $TestDrive -ChildPath 'with-image') -Setting $settings

        $agent = (Import-PowerShellDataFile -Path $folder.ConfigPath).Agent
        $agent.Image | Should -Be '172.29.50.30:5000/nexusinfra/node-agent:dev'
        $agent.Proxy.AllowFrom | Should -Be @('10.0.0.2', '10.0.0.3')
    }
}

Describe 'Test-NexusRunnerAuthorization' {
    BeforeAll {
        $token = ConvertTo-SecureString -String $internal -AsPlainText -Force
    }

    It 'accepts the word Bearer with the internal token, and nothing else' {
        Test-NexusRunnerAuthorization -Header "Bearer $internal" -Token $token | Should -BeTrue
        Test-NexusRunnerAuthorization -Header 'Bearer wrong' -Token $token | Should -BeFalse
        Test-NexusRunnerAuthorization -Header $internal -Token $token | Should -BeFalse
        Test-NexusRunnerAuthorization -Header '' -Token $token | Should -BeFalse
    }
}

Describe 'ConvertTo-NexusRunnerJob' {
    It 'keeps the API token next to the job, never in it' {
        $parsed = ConvertTo-NexusRunnerJob -Body ($validBody | ConvertFrom-Json -AsHashtable)

        $parsed.Problems | Should -BeNullOrEmpty
        $parsed.Job.state | Should -Be 'queued'
        $parsed.Job.port | Should -Be 2222
        ($parsed.Job | ConvertTo-Json) | Should -Not -Match 'nxi_'
        ConvertFrom-SecureString -SecureString $parsed.Secret -AsPlainText | Should -Be 'nxi_testtoken'
    }

    It 'lists every problem of a wrong body at once' {
        $parsed = ConvertTo-NexusRunnerJob -Body @{ address = ''; port = 70000; name = 5; apiToken = 'secret' }

        $parsed.Job | Should -BeNullOrEmpty
        $parsed.Problems | Should -Contain 'address is required (text)'
        $parsed.Problems | Should -Contain 'user is required (text)'
        $parsed.Problems | Should -Contain 'port must be 1-65535'
        $parsed.Problems | Should -Contain 'name must be text'
        $parsed.Problems | Should -Contain 'apiToken is required (an nxi_ API token)'
    }

    It 'keeps the passwords of a fresh machine next to the job too, never in it (K24)' {
        $body = $validBody | ConvertFrom-Json -AsHashtable
        $body.password = 'login-fake'
        $body.sudoPassword = 'sudo-fake'

        $parsed = ConvertTo-NexusRunnerJob -Body $body

        $parsed.Problems | Should -BeNullOrEmpty
        ($parsed.Job | ConvertTo-Json) | Should -Not -Match 'login-fake|sudo-fake|password'
        ConvertFrom-SecureString -SecureString $parsed.HostSecret.Password -AsPlainText | Should -Be 'login-fake'
        ConvertFrom-SecureString -SecureString $parsed.HostSecret.SudoPassword -AsPlainText | Should -Be 'sudo-fake'
    }

    It 'has no host secret without a password' {
        (ConvertTo-NexusRunnerJob -Body ($validBody | ConvertFrom-Json -AsHashtable)).HostSecret | Should -BeNullOrEmpty
    }

    It 'refuses a password that is not one line of text' {
        $parsed = ConvertTo-NexusRunnerJob -Body @{ address = '10.0.0.5'; user = 'tom'; apiToken = 'nxi_x'; password = 5; sudoPassword = "a`nb" }

        $parsed.Problems | Should -Contain 'password must be text'
        $parsed.Problems | Should -Contain 'sudoPassword must be one line'
    }

    It 'uses port 22 when none is given' {
        (ConvertTo-NexusRunnerJob -Body @{ address = 'h'; user = 'u'; apiToken = 'nxi_x' }).Job.port | Should -Be 22
    }
}

Describe 'Invoke-NexusRunnerRequest' {
    BeforeEach {
        $state = Get-TestState
        $auth = "Bearer $internal"
    }

    It 'answers /health without a token' {
        (Invoke-NexusRunnerRequest -State $state -Method GET -Path '/health').Status | Should -Be 200
    }

    It 'refuses every other route without the right token' {
        (Invoke-NexusRunnerRequest -State $state -Method GET -Path '/ssh-key').Status | Should -Be 401
        (Invoke-NexusRunnerRequest -State $state -Method GET -Path '/ssh-key' -Authorization 'Bearer x').Status | Should -Be 401
    }

    It 'gives the public key' {
        $answer = Invoke-NexusRunnerRequest -State $state -Method GET -Path '/ssh-key' -Authorization $auth

        $answer.Body.publicKey | Should -Be 'ssh-ed25519 AAAAtest nexusfleet-runner'
    }

    It 'queues a valid job and shows it without its token' {
        $created = Invoke-NexusRunnerRequest -State $state -Method POST -Path '/jobs' -Authorization $auth -Body $validBody
        $shown = Invoke-NexusRunnerRequest -State $state -Method GET -Path "/jobs/$($created.Body.id)" -Authorization $auth

        $created.Status | Should -Be 202
        $state.Queue.Count | Should -Be 1
        $shown.Status | Should -Be 200
        $shown.Body.address | Should -Be '10.0.0.5'
        ($shown.Body | ConvertTo-Json -Depth 8) | Should -Not -Match 'nxi_'
    }

    It 'answers 400 with the problems for a wrong job, and for a body that is not JSON' {
        $wrong = Invoke-NexusRunnerRequest -State $state -Method POST -Path '/jobs' -Authorization $auth -Body '{"address":"h"}'
        $broken = Invoke-NexusRunnerRequest -State $state -Method POST -Path '/jobs' -Authorization $auth -Body '{not json'
        $list = Invoke-NexusRunnerRequest -State $state -Method POST -Path '/jobs' -Authorization $auth -Body '[1]'

        $wrong.Status | Should -Be 400
        $wrong.Body.problems | Should -Contain 'user is required (text)'
        $broken.Status | Should -Be 400
        $list.Status | Should -Be 400
        $state.Queue.Count | Should -Be 0
    }

    It 'answers 404 for an unknown job and an unknown route' {
        (Invoke-NexusRunnerRequest -State $state -Method GET -Path "/jobs/$('0' * 32)" -Authorization $auth).Status |
            Should -Be 404
        (Invoke-NexusRunnerRequest -State $state -Method DELETE -Path '/jobs' -Authorization $auth).Status | Should -Be 404
    }
}

Describe 'Send-NexusRunnerAnswer' {
    BeforeEach {
        # A stand-in for an HttpListenerResponse: the properties and methods the runner uses.
        $stream = [System.IO.MemoryStream]::new()
        $response = [pscustomobject]@{ StatusCode = 0; ContentType = $null; OutputStream = $stream; Closed = $false; Aborted = $false }
        $response | Add-Member -MemberType ScriptMethod -Name Close -Value { $this.Closed = $true }
        $response | Add-Member -MemberType ScriptMethod -Name Abort -Value { $this.Aborted = $true }
    }

    It 'writes the answer as JSON with its status, and closes the response' {
        $sent = Send-NexusRunnerAnswer -Response $response -Answer @{ Status = 202; Body = @{ id = 'abc'; state = 'queued' } }

        $sent | Should -BeTrue
        $response.StatusCode | Should -Be 202
        $response.ContentType | Should -Be 'application/json'
        $response.Closed | Should -BeTrue
        $sentBody = [System.Text.Encoding]::UTF8.GetString($stream.ToArray()) | ConvertFrom-Json
        $sentBody.id | Should -Be 'abc'
        $sentBody.state | Should -Be 'queued'
    }

    It 'only warns when the caller is gone, so the runner keeps running (#288)' {
        $stream.Dispose()

        $sent = Send-NexusRunnerAnswer -Response $response -Answer @{ Status = 200; Body = @{ ok = $true } } -WarningVariable warnings -WarningAction SilentlyContinue

        $sent | Should -BeFalse
        $warnings | Should -HaveCount 1
        "$($warnings[0])" | Should -BeLike '*could not be sent*'
        $response.Aborted | Should -BeTrue
    }
}

Describe 'Invoke-NexusRunnerQueue' {
    It 'runs one job at a time, in order, and drops the token once the job has started' {
        $started = [System.Collections.Generic.List[string]]::new()
        $state = Get-TestState -StartJob {
            param($Job, $ApiToken)
            $null = $ApiToken
            $started.Add($Job.id)
            Start-ThreadJob -ScriptBlock { @{ Results = @([pscustomobject]@{ Host = 'node-a'; Success = $true }); Error = $null } }
        }.GetNewClosure()
        $first = (Invoke-NexusRunnerRequest -State $state -Method POST -Path '/jobs' -Authorization "Bearer $internal" -Body $validBody).Body.id
        $second = (Invoke-NexusRunnerRequest -State $state -Method POST -Path '/jobs' -Authorization "Bearer $internal" -Body $validBody).Body.id

        Invoke-NexusRunnerQueue -State $state

        $started | Should -Be @($first)
        $state.Jobs[$first].Job.state | Should -Be 'running'
        $state.Jobs[$first].Secret | Should -BeNullOrEmpty
        $state.Jobs[$first].HostSecret | Should -BeNullOrEmpty
        $state.Jobs[$second].Job.state | Should -Be 'queued'

        $null = Wait-Job -Job $state.Jobs[$first].Background -Timeout 30
        Invoke-NexusRunnerQueue -State $state

        $state.Jobs[$first].Job.state | Should -Be 'succeeded'
        $state.Jobs[$first].Job.finishedAt | Should -Not -BeNullOrEmpty
        $state.Jobs[$second].Job.state | Should -Be 'running'
        $null = Wait-Job -Job $state.Jobs[$second].Background -Timeout 30
        Invoke-NexusRunnerQueue -State $state
    }

    It 'marks a job failed when a host failed, and keeps the error' {
        $state = Get-TestState -StartJob {
            param($Job, $ApiToken)
            $null = $Job, $ApiToken
            Start-ThreadJob -ScriptBlock { @{ Results = @([pscustomobject]@{ Host = 'node-a'; Success = $false }); Error = 'Fix: open port 22' } }
        }
        $id = (Invoke-NexusRunnerRequest -State $state -Method POST -Path '/jobs' -Authorization "Bearer $internal" -Body $validBody).Body.id

        Invoke-NexusRunnerQueue -State $state
        $null = Wait-Job -Job $state.Jobs[$id].Background -Timeout 30
        Invoke-NexusRunnerQueue -State $state

        $state.Jobs[$id].Job.state | Should -Be 'failed'
        $state.Jobs[$id].Job.error | Should -Be 'Fix: open port 22'
        $state.Running | Should -BeNullOrEmpty
    }

    It 'marks a job failed when its thread gave no result' {
        $state = Get-TestState -StartJob {
            param($Job, $ApiToken)
            $null = $Job, $ApiToken
            Start-ThreadJob -ScriptBlock { $null = 1 }
        }
        $id = (Invoke-NexusRunnerRequest -State $state -Method POST -Path '/jobs' -Authorization "Bearer $internal" -Body $validBody).Body.id

        Invoke-NexusRunnerQueue -State $state
        $null = Wait-Job -Job $state.Jobs[$id].Background -Timeout 30
        Invoke-NexusRunnerQueue -State $state

        $state.Jobs[$id].Job.state | Should -Be 'failed'
        $state.Jobs[$id].Job.error | Should -Be 'the job ended without a result'
    }
}

Describe 'Get-NexusRunnerLog and ConvertFrom-NexusRunnerLogLine' {
    It 'reads the host log of the newest run since the job started, never run.log or an older run' {
        $root = Join-Path -Path $TestDrive -ChildPath 'logs-read'
        $old = New-Item -Path (Join-Path -Path $root -ChildPath 'old-run') -ItemType Directory -Force
        Set-Content -Path (Join-Path -Path $old.FullName -ChildPath 'node-a.log') -Value 'old line'
        $old.LastWriteTimeUtc = [DateTime]::UtcNow.AddHours(-1)
        $connect = New-Item -Path (Join-Path -Path $root -ChildPath 'connect-run') -ItemType Directory -Force
        Set-Content -Path (Join-Path -Path $connect.FullName -ChildPath 'run.log') -Value 'connected'
        $install = New-Item -Path (Join-Path -Path $root -ChildPath 'install-run') -ItemType Directory -Force
        Set-Content -Path (Join-Path -Path $install.FullName -ChildPath 'node-a.log') -Value 'first', 'second'

        Get-NexusRunnerLog -LogRoot $root -Since ([DateTime]::UtcNow.AddMinutes(-5)) | Should -Be @('first', 'second')
    }

    It 'gives nothing when no run has a host log yet' {
        Get-NexusRunnerLog -LogRoot (Join-Path -Path $TestDrive -ChildPath 'no-logs') -Since ([DateTime]::UtcNow) |
            Should -BeNullOrEmpty
    }

    It 'takes the step and message of a log line, and nothing of a line in another shape' {
        $line = '2026-12-05T18:00:00Z INFO    run=abc host=node-a step=Docker applying: Docker Engine installed and running'

        $progress = ConvertFrom-NexusRunnerLogLine -Line $line

        $progress.step | Should -Be 'Docker'
        $progress.message | Should -Be 'applying: Docker Engine installed and running'
        $progress.at | Should -Be '2026-12-05T18:00:00Z'
        ConvertFrom-NexusRunnerLogLine -Line 'something else' | Should -BeNullOrEmpty
    }
}

Describe 'Invoke-NexusRunnerQueue with a log and a time-out' {
    It 'shows the log and the current step of a running job, before it ends' {
        $root = Join-Path -Path $TestDrive -ChildPath 'logs-live'
        $state = Get-TestState -StartJob {
            param($Job, $ApiToken)
            $null = $Job, $ApiToken
            Start-ThreadJob -ScriptBlock { Start-Sleep -Seconds 30 }
        }
        $state.LogRoot = $root
        $id = (Invoke-NexusRunnerRequest -State $state -Method POST -Path '/jobs' -Authorization "Bearer $internal" -Body $validBody).Body.id
        Invoke-NexusRunnerQueue -State $state
        $run = New-Item -Path (Join-Path -Path $root -ChildPath 'run-1') -ItemType Directory -Force
        Set-Content -Path (Join-Path -Path $run.FullName -ChildPath 'node-a.log') -Value '2026-12-05T18:00:00Z INFO    run=r host=node-a step=Docker applying: Docker'

        Invoke-NexusRunnerQueue -State $state

        $state.Jobs[$id].Job.state | Should -Be 'running'
        $state.Jobs[$id].Job.log.Count | Should -Be 1
        $state.Jobs[$id].Job.progress.step | Should -Be 'Docker'
        Stop-Job -Job $state.Jobs[$id].Background
        Remove-Job -Job $state.Jobs[$id].Background -Force
    }

    It 'stops a job that runs past the time-out, so the next one can start' {
        $state = Get-TestState -StartJob {
            param($Job, $ApiToken)
            $null = $Job, $ApiToken
            Start-ThreadJob -ScriptBlock { Start-Sleep -Seconds 60 }
        }
        $first = (Invoke-NexusRunnerRequest -State $state -Method POST -Path '/jobs' -Authorization "Bearer $internal" -Body $validBody).Body.id
        $second = (Invoke-NexusRunnerRequest -State $state -Method POST -Path '/jobs' -Authorization "Bearer $internal" -Body $validBody).Body.id
        Invoke-NexusRunnerQueue -State $state

        Invoke-NexusRunnerQueue -State $state -Now ([DateTime]::UtcNow.AddMinutes(16))

        $state.Jobs[$first].Job.state | Should -Be 'failed'
        $state.Jobs[$first].Job.error | Should -BeLike '*longer than 15 minutes*Fix:*'
        $state.Jobs[$second].Job.state | Should -Be 'running'
        Stop-Job -Job $state.Jobs[$second].Background
        Remove-Job -Job $state.Jobs[$second].Background -Force
    }

    It 'forgets the oldest finished jobs beyond KeepFinished' {
        $state = Get-TestState -StartJob {
            param($Job, $ApiToken)
            $null = $Job, $ApiToken
            Start-ThreadJob -ScriptBlock { @{ Results = @([pscustomobject]@{ Host = 'node-a'; Success = $true }); Error = $null } }
        }
        $state.KeepFinished = 2
        $ids = foreach ($n in 1..3) {
            (Invoke-NexusRunnerRequest -State $state -Method POST -Path '/jobs' -Authorization "Bearer $internal" -Body $validBody).Body.id
        }
        foreach ($n in 1..3) {
            Invoke-NexusRunnerQueue -State $state
            $null = Wait-Job -Job $state.Jobs[$state.Running].Background -Timeout 30
        }
        Invoke-NexusRunnerQueue -State $state

        $state.Jobs.Contains($ids[0]) | Should -BeFalse
        $state.Jobs.Contains($ids[1]) | Should -BeTrue
        $state.Jobs.Contains($ids[2]) | Should -BeTrue
    }
}

Describe 'Invoke-NexusRunnerInstall' {
    BeforeAll {
        $settings = Get-NexusRunnerSetting -Environment $environment
        $token = ConvertTo-SecureString -String 'nxi_testtoken' -AsPlainText -Force
        $job = (ConvertTo-NexusRunnerJob -Body ($validBody | ConvertFrom-Json -AsHashtable)).Job
        # A real file: Add-NexusNode checks that -KeyFile exists, and its mock keeps that check.
        $keyPath = Join-Path -Path $TestDrive -ChildPath 'id_ed25519'
        Set-Content -Path $keyPath -Value 'not a real key'
    }

    It 'connects with the job token, and runs Add-NexusNode with the runner key and the agent secrets' {
        Mock Connect-NexusInfra { }
        Mock Add-NexusNode { [pscustomobject]@{ Host = 'node-a'; Success = $true } }

        $outcome = Invoke-NexusRunnerInstall -Job $job -ApiToken $token -Setting $settings -KeyPath $keyPath

        $outcome.Error | Should -BeNullOrEmpty
        $outcome.Results[0].Host | Should -Be 'node-a'
        Should -Invoke Connect-NexusInfra -Times 1 -Exactly -ParameterFilter {
            $BaseUrl -eq 'http://orchestrator:9200' -and $AllowUnencryptedHttp -and
            (ConvertFrom-SecureString -SecureString $Token -AsPlainText) -eq 'nxi_testtoken'
        }
        Should -Invoke Add-NexusNode -Times 1 -Exactly -ParameterFilter {
            $Address -eq '10.0.0.5' -and $User -eq 'fleet' -and $Port -eq 2222 -and $Name -eq 'node-a' -and
            $Location -eq 'home' -and $KeyFile -eq $keyPath -and $null -ne $RabbitMqUrl -and $null -ne $InternalApiToken
        }
    }

    It 'hands the passwords of a fresh machine to Add-NexusNode (K24)' {
        Mock Connect-NexusInfra { }
        Mock Add-NexusNode { [pscustomobject]@{ Host = 'node-a'; Success = $true } }
        $login = ConvertTo-SecureString -String 'login-fake' -AsPlainText -Force
        $sudo = ConvertTo-SecureString -String 'sudo-fake' -AsPlainText -Force

        $null = Invoke-NexusRunnerInstall -Job $job -ApiToken $token -Setting $settings -KeyPath $keyPath -Password $login -SudoPassword $sudo

        Should -Invoke Add-NexusNode -Times 1 -Exactly -ParameterFilter {
            (ConvertFrom-SecureString -SecureString $Password -AsPlainText) -eq 'login-fake' -and
            (ConvertFrom-SecureString -SecureString $SudoPassword -AsPlainText) -eq 'sudo-fake'
        }
    }

    It 'gives Add-NexusNode no password when the job has none' {
        Mock Connect-NexusInfra { }
        Mock Add-NexusNode { [pscustomobject]@{ Host = 'node-a'; Success = $true } }

        $null = Invoke-NexusRunnerInstall -Job $job -ApiToken $token -Setting $settings -KeyPath $keyPath

        Should -Invoke Add-NexusNode -Times 1 -Exactly -ParameterFilter { -not $PesterBoundParameters.ContainsKey('Password') }
    }

    It 'never throws: a failure comes back as the error' {
        Mock Connect-NexusInfra { throw 'The token was refused (401).' }
        Mock Add-NexusNode { }

        $outcome = Invoke-NexusRunnerInstall -Job $job -ApiToken $token -Setting $settings -KeyPath $keyPath

        $outcome.Error | Should -Be 'The token was refused (401).'
        Should -Invoke Add-NexusNode -Times 0 -Exactly
    }
}
