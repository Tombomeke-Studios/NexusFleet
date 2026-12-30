# The functions of the NexusFleet runner: the small HTTP service that lets the NexusInfra panel run Add-NexusNode
# (docs/panel-integration.md, K22). Start-NexusFleetRunner.ps1 dot-sources this file and runs the HTTP loop; the tests
# dot-source it too and call every function directly.
#
# The runner is not part of the module: it is a caller of the module, like a person in a terminal. It only ever
# calls Connect-NexusInfra and Add-NexusNode, so there is no second install path.

function Get-NexusRunnerSetting {
    <#
    .SYNOPSIS
    Reads the runner's settings from its environment, and reports every missing one at once.

    .DESCRIPTION
    The runner runs in the control plane's compose project and gets the same values the orchestrator gets:
    INTERNAL_API_TOKEN, the broker user and password, and how a node reaches the broker. The secrets are returned as
    SecureString, so they are never printed by accident. NEXUSFLEET_AGENT_IMAGE (optional) is the agent image the
    nodes run, for a control plane whose agent is not the published one (a lab built from a NexusInfra branch).

    .PARAMETER Environment
    The variables to read, as a hashtable. Default: the process environment. The tests pass their own.

    .EXAMPLE
    $settings = Get-NexusRunnerSetting
    #>
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
        Justification = 'The secrets arrive as environment variables (plain text by nature); they become SecureString at once.')]
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [hashtable]$Environment
    )

    if (-not $Environment) {
        $Environment = @{}
        foreach ($item in Get-ChildItem -Path Env:) {
            $Environment[$item.Name] = $item.Value
        }
    }

    $required = 'INTERNAL_API_TOKEN', 'NEXUSFLEET_PANEL_URL', 'NEXUSFLEET_BROKER_HOST', 'RABBITMQ_USER', 'RABBITMQ_PASS'
    $missing = @($required | Where-Object { -not $Environment[$_] })
    if ($missing.Count -gt 0) {
        throw "The runner needs these environment variables: $($missing -join ', ')."
    }

    # The broker as a node on another machine reaches it: a loopback or "every address" bind is not such an address.
    $brokerHost = $Environment['NEXUSFLEET_BROKER_HOST']
    if ($brokerHost -in '127.0.0.1', '0.0.0.0', 'localhost', '::1', '::') {
        throw ("NEXUSFLEET_BROKER_HOST is '$brokerHost', which a node on another machine cannot use to reach the broker. " +
            "Fix: set NEXUSFLEET_BROKER_HOST in the control plane's .env to the address the nodes reach it on (for example its LAN or public IP).")
    }

    $port = 5672
    if ($Environment['BROKER_PORT']) {
        $port = [int]$Environment['BROKER_PORT']
    }

    # The broker URL a node's agent gets, with user and password encoded (a password may hold @ or :).
    $user = [uri]::EscapeDataString($Environment['RABBITMQ_USER'])
    $password = [uri]::EscapeDataString($Environment['RABBITMQ_PASS'])
    $brokerUrl = "amqp://${user}:${password}@$($Environment['NEXUSFLEET_BROKER_HOST']):$port"

    @{
        PanelUrl         = $Environment['NEXUSFLEET_PANEL_URL'].TrimEnd('/')
        BrokerHost       = $Environment['NEXUSFLEET_BROKER_HOST']
        BrokerPort       = $port
        InternalApiToken = ConvertTo-SecureString -String $Environment['INTERNAL_API_TOKEN'] -AsPlainText -Force
        RabbitMqUrl      = ConvertTo-SecureString -String $brokerUrl -AsPlainText -Force
        AgentImage       = "$($Environment['NEXUSFLEET_AGENT_IMAGE'])".Trim()
        AllowFrom        = @("$($Environment['NEXUSFLEET_ALLOW_FROM'])" -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    }
}

function Initialize-NexusRunnerFolder {
    <#
    .SYNOPSIS
    Prepares the runner's data folder: its own SSH key and the NexusFleet config it runs with.

    .DESCRIPTION
    The folder is the runner's volume, so the key survives a restart (the hosts trust that key). The config file
    points NexusFleet at the panel inside the compose network, over plain HTTP that never leaves the machine
    (Api.AllowUnencryptedHttp), sets the broker as the nodes reach it, and keeps known hosts in the volume.

    Returns the path of the private key and the public key's text.

    .PARAMETER Folder
    The data folder (the volume, /data in the container).

    .PARAMETER Setting
    The settings of Get-NexusRunnerSetting.

    .EXAMPLE
    $key = Initialize-NexusRunnerFolder -Folder /data -Setting $settings
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [string]$Folder,

        [Parameter(Mandatory)]
        [hashtable]$Setting
    )

    $null = New-Item -Path $Folder -ItemType Directory -Force
    $keyPath = Join-Path -Path $Folder -ChildPath 'id_ed25519'

    # The key is made once; after that every start reuses it.
    if (-not (Test-Path -LiteralPath $keyPath)) {
        $output = & ssh-keygen -q -t ed25519 -N '' -C 'nexusfleet-runner' -f $keyPath 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "ssh-keygen could not make the runner's key: $($output -join ' ')"
        }
    }

    # Single quotes in a .psd1 string are written twice.
    $panelUrl = $Setting.PanelUrl -replace "'", "''"
    $brokerHost = $Setting.BrokerHost -replace "'", "''"
    $knownHosts = (Join-Path -Path $Folder -ChildPath 'known_hosts') -replace "'", "''"
    # Only when given: otherwise NexusFleet's default agent image stays, and it works out who may reach the agents (K54).
    $agentLines = @(
        if ($Setting.AgentImage) { "        Image = '$($Setting.AgentImage -replace "'", "''")'" }
        if ($Setting.AllowFrom) { "        Proxy = @{ AllowFrom = @('$(($Setting.AllowFrom -replace "'", "''") -join "', '")') }" }
    )
    $agent = if ($agentLines) { "`n    Agent  = @{`n$($agentLines -join "`n")`n    }" } else { '' }
    $config = @"
@{
    Api    = @{
        BaseUrl              = '$panelUrl'
        AllowUnencryptedHttp = `$true
    }
    Broker = @{
        Host = '$brokerHost'
        Port = $($Setting.BrokerPort)
    }
    Ssh    = @{
        KnownHostsFile = '$knownHosts'
    }$agent
}
"@
    $configPath = Join-Path -Path $Folder -ChildPath 'runner.psd1'
    Set-Content -Path $configPath -Value $config -Encoding utf8

    @{
        KeyPath    = $keyPath
        PublicKey  = (Get-Content -LiteralPath "$keyPath.pub" -Raw).Trim()
        ConfigPath = $configPath
    }
}

function Initialize-NexusRunnerState {
    <#
    .SYNOPSIS
    Makes the runner's in-memory state: the jobs, the queue and the job that runs.

    .PARAMETER InternalApiToken
    The token every caller must send (the control plane's INTERNAL_API_TOKEN).

    .PARAMETER PublicKey
    The runner's public SSH key, for GET /ssh-key.

    .PARAMETER StartJob
    A script block that starts one job in the background and returns the background job: param($Job, $ApiToken,
    $HostSecret). The runner passes a block around Start-ThreadJob; the tests pass a fake.

    .PARAMETER LogRoot
    Where NexusFleet writes its run folders (the user folder's logs/). The queue reads a running job's log from there,
    so the panel sees progress before the job ends. Empty: no live log.

    .PARAMETER MaxRunMinutes
    How long one job may run before it is stopped. An install takes minutes; this catches a job that hangs, which
    would otherwise block every job after it. 15 stays under the 20 minutes the panel's token for a job lives.

    .PARAMETER KeepFinished
    How many finished jobs to remember; the oldest beyond this are forgotten.

    .EXAMPLE
    $state = Initialize-NexusRunnerState -InternalApiToken $settings.InternalApiToken -PublicKey $key.PublicKey -StartJob $start
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [securestring]$InternalApiToken,

        [Parameter(Mandatory)]
        [string]$PublicKey,

        [Parameter(Mandatory)]
        [scriptblock]$StartJob,

        [string]$LogRoot = '',

        [ValidateRange(1, 1440)]
        [int]$MaxRunMinutes = 15,

        [ValidateRange(1, 1000)]
        [int]$KeepFinished = 50
    )

    @{
        Token         = $InternalApiToken
        PublicKey     = $PublicKey
        StartJob      = $StartJob
        LogRoot       = $LogRoot
        MaxRunMinutes = $MaxRunMinutes
        KeepFinished  = $KeepFinished
        Jobs          = [ordered]@{}
        Queue         = [System.Collections.Generic.Queue[string]]::new()
        Running       = $null
    }
}

function Test-NexusRunnerAuthorization {
    <#
    .SYNOPSIS
    Is the Authorization header "Bearer <the internal token>"?

    .DESCRIPTION
    The comparison takes the same time whether the first or the last character differs, so the answer time gives
    nothing away about the token.

    .PARAMETER Header
    The request's Authorization header (may be empty).

    .PARAMETER Token
    The token it must carry.

    .EXAMPLE
    Test-NexusRunnerAuthorization -Header $request.Headers['Authorization'] -Token $state.Token
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [AllowEmptyString()]
        [AllowNull()]
        [string]$Header,

        [Parameter(Mandatory)]
        [securestring]$Token
    )

    if (-not $Header -or -not $Header.StartsWith('Bearer ')) {
        return $false
    }
    $given = [Text.Encoding]::UTF8.GetBytes($Header.Substring(7))
    $expected = [Text.Encoding]::UTF8.GetBytes((ConvertFrom-SecureString -SecureString $Token -AsPlainText))
    [System.Security.Cryptography.CryptographicOperations]::FixedTimeEquals($given, $expected)
}

function ConvertTo-NexusRunnerJob {
    <#
    .SYNOPSIS
    Turns the body of POST /jobs into a job, or into the list of what is wrong with it.

    .DESCRIPTION
    Only the shape is checked here (the fields that must be there, and their types). The rules for a host (a valid
    name, address, user) are NexusFleet's own: Add-NexusNode applies them, and a host it refuses fails the job with
    every problem in its error. So there is one set of rules, not a second copy in the runner.

    password and sudoPassword (optional, K24) are for a freshly installed machine: the login password of user, and
    its sudo password when that differs. Add-NexusNode uses them only for a host that is not prepared yet. Like the
    API token they become SecureStrings at once and stay next to the job (HostSecret), never in it.

    .PARAMETER Body
    The request body, parsed from JSON into a hashtable.

    .EXAMPLE
    $parsed = ConvertTo-NexusRunnerJob -Body $body
    #>
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
        Justification = 'The API token arrives in a JSON body (plain text by nature); it becomes SecureString at once.')]
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [hashtable]$Body
    )

    $problems = [System.Collections.Generic.List[string]]::new()
    foreach ($field in 'address', 'user') {
        if ($Body[$field] -isnot [string] -or -not $Body[$field].Trim()) {
            $problems.Add("$field is required (text)")
        }
    }
    $port = 22
    if ($null -ne $Body['port']) {
        if ($Body['port'] -isnot [int] -and $Body['port'] -isnot [long]) {
            $problems.Add('port must be a whole number')
        }
        elseif ($Body['port'] -lt 1 -or $Body['port'] -gt 65535) {
            $problems.Add('port must be 1-65535')
        }
        else {
            $port = [int]$Body['port']
        }
    }
    foreach ($field in 'name', 'location') {
        if ($null -ne $Body[$field] -and $Body[$field] -isnot [string]) {
            $problems.Add("$field must be text")
        }
    }
    if ($Body['apiToken'] -isnot [string] -or -not $Body['apiToken'].StartsWith('nxi_')) {
        $problems.Add('apiToken is required (an nxi_ API token)')
    }
    foreach ($field in 'password', 'sudoPassword') {
        if ($null -ne $Body[$field] -and $Body[$field] -isnot [string]) {
            $problems.Add("$field must be text")
        }
        elseif ($Body[$field] -match '[\r\n]') {
            $problems.Add("$field must be one line")
        }
    }
    if ($problems.Count -gt 0) {
        return @{ Job = $null; Problems = @($problems) }
    }

    $job = [ordered]@{
        id         = [guid]::NewGuid().ToString('n')
        state      = 'queued'
        address    = $Body['address'].Trim()
        user       = $Body['user'].Trim()
        port       = $port
        name       = $Body['name']
        location   = $Body['location']
        createdAt  = [DateTime]::UtcNow.ToString('o')
        startedAt  = $null
        finishedAt = $null
        results    = @()
        log        = @()
        progress   = $null
        error      = $null
    }
    # The secrets stay next to the job, never in it: the job is what GET /jobs shows.
    $hostSecret = $null
    if ($Body['password']) {
        $hostSecret = @{ Password = ConvertTo-SecureString -String $Body['password'] -AsPlainText -Force; SudoPassword = $null }
        if ($Body['sudoPassword']) {
            $hostSecret.SudoPassword = ConvertTo-SecureString -String $Body['sudoPassword'] -AsPlainText -Force
        }
    }
    @{ Job = $job; Secret = (ConvertTo-SecureString -String $Body['apiToken'] -AsPlainText -Force); HostSecret = $hostSecret; Problems = @() }
}

function Invoke-NexusRunnerRequest {
    <#
    .SYNOPSIS
    Answers one HTTP request of the runner's API: returns the status code and the body to send as JSON.

    .DESCRIPTION
    The routes of docs/panel-integration.md: GET /health (open), GET /ssh-key, POST /jobs, GET /jobs/<id> (all with
    the internal token). Nothing here touches the network: Start-NexusFleetRunner.ps1 reads the request from the
    HttpListener and writes this answer back, so the tests can check every route without a server.

    .PARAMETER State
    The runner's state (Initialize-NexusRunnerState).

    .PARAMETER Method
    GET or POST.

    .PARAMETER Path
    The request path, e.g. /jobs/1a2b.

    .PARAMETER Authorization
    The request's Authorization header.

    .PARAMETER Body
    The request body as text (JSON), for POST.

    .EXAMPLE
    $answer = Invoke-NexusRunnerRequest -State $state -Method GET -Path /health
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [hashtable]$State,

        [Parameter(Mandatory)]
        [string]$Method,

        [Parameter(Mandatory)]
        [string]$Path,

        [AllowEmptyString()]
        [AllowNull()]
        [string]$Authorization,

        [AllowEmptyString()]
        [AllowNull()]
        [string]$Body
    )

    $Path = $Path.TrimEnd('/')
    if ($Method -eq 'GET' -and $Path -eq '/health') {
        return @{ Status = 200; Body = @{ ok = $true } }
    }
    if (-not (Test-NexusRunnerAuthorization -Header $Authorization -Token $State.Token)) {
        return @{ Status = 401; Body = @{ error = 'missing or wrong token' } }
    }

    if ($Method -eq 'GET' -and $Path -eq '/ssh-key') {
        return @{ Status = 200; Body = @{ publicKey = $State.PublicKey } }
    }

    if ($Method -eq 'POST' -and $Path -eq '/jobs') {
        try {
            $parsed = $Body | ConvertFrom-Json -AsHashtable -ErrorAction Stop
        }
        catch {
            return @{ Status = 400; Body = @{ error = 'the body is not valid JSON'; problems = @() } }
        }
        if ($parsed -isnot [hashtable]) {
            return @{ Status = 400; Body = @{ error = 'the body must be a JSON object'; problems = @() } }
        }
        $request = ConvertTo-NexusRunnerJob -Body $parsed
        if ($request.Problems.Count -gt 0) {
            return @{ Status = 400; Body = @{ error = 'the job is not valid'; problems = $request.Problems } }
        }
        $id = $request.Job.id
        $State.Jobs[$id] = @{ Job = $request.Job; Secret = $request.Secret; HostSecret = $request.HostSecret; Background = $null }
        $State.Queue.Enqueue($id)
        return @{ Status = 202; Body = @{ id = $id; state = 'queued' } }
    }

    if ($Method -eq 'GET' -and $Path -match '^/jobs/([0-9a-f]{32})$') {
        $entry = $State.Jobs[$Matches[1]]
        if (-not $entry) {
            return @{ Status = 404; Body = @{ error = 'no such job' } }
        }
        return @{ Status = 200; Body = $entry.Job }
    }

    @{ Status = 404; Body = @{ error = "no route $Method $Path" } }
}

function Send-NexusRunnerAnswer {
    <#
    .SYNOPSIS
    Writes one answer of Invoke-NexusRunnerRequest to the caller as JSON. Never throws.

    .DESCRIPTION
    The caller (the panel) may have closed the connection before the answer is written: its own time-out, a restart.
    Then writing throws. Start-NexusFleetRunner.ps1 runs with ErrorActionPreference Stop, so that error would end its
    loop and stop the runner, with every queued and running job lost (#288). Here it is only a warning, and the
    response is aborted, so the runner keeps listening and moving the queue.

    Returns $true when the answer was sent, $false when it could not be.

    .PARAMETER Response
    The HttpListenerResponse of the request (or any object with StatusCode, ContentType, OutputStream, Close and Abort).

    .PARAMETER Answer
    The answer of Invoke-NexusRunnerRequest: Status and Body.

    .EXAMPLE
    $null = Send-NexusRunnerAnswer -Response $context.Response -Answer $answer
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [object]$Response,

        [Parameter(Mandatory)]
        [hashtable]$Answer
    )

    # Depth 8: a job's results hold the steps of every host.
    $bytes = [Text.Encoding]::UTF8.GetBytes(($Answer.Body | ConvertTo-Json -Depth 8 -Compress))
    try {
        $Response.StatusCode = $Answer.Status
        $Response.ContentType = 'application/json'
        $Response.OutputStream.Write($bytes, 0, $bytes.Length)
        $Response.Close()
        $true
    }
    catch {
        Write-Warning "The answer could not be sent (the caller closed the connection?): $($_.Exception.Message)"
        # Free the connection; when even that fails, there is nothing left to free.
        try { $Response.Abort() } catch { Write-Verbose "Abort failed: $($_.Exception.Message)" }
        $false
    }
}

function Get-NexusRunnerLog {
    <#
    .SYNOPSIS
    The lines of the host log a job is writing, read while it runs and once it is done.

    .DESCRIPTION
    Every NexusFleet cmdlet run writes a folder <LogRoot>/<RunId>/ with run.log and one <host>.log. The runner runs one
    job at a time, so the newest folder written since the job started that holds a host log is this job's install.
    Write-NexusLog has already taken the secrets out of every line.

    .PARAMETER LogRoot
    The folder with the run folders.

    .PARAMETER Since
    When the job started (UTC). Older run folders belong to earlier jobs.

    .EXAMPLE
    Get-NexusRunnerLog -LogRoot /data/nexusfleet/logs -Since $started
    #>
    [CmdletBinding()]
    [OutputType([object[]], [System.Array])]
    param(
        [Parameter(Mandatory)]
        [string]$LogRoot,

        [Parameter(Mandatory)]
        [datetime]$Since
    )

    # A second of slack: a folder's time and the job's start come from different calls.
    $runs = Get-ChildItem -Path $LogRoot -Directory -ErrorAction SilentlyContinue |
        Where-Object { $_.LastWriteTimeUtc -ge $Since.AddSeconds(-1) } |
        Sort-Object -Property LastWriteTimeUtc -Descending
    foreach ($run in $runs) {
        $hostLog = Get-ChildItem -Path $run.FullName -Filter '*.log' -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -ne 'run.log' } | Select-Object -First 1
        if ($hostLog) {
            return @(Get-Content -LiteralPath $hostLog.FullName -ErrorAction SilentlyContinue)
        }
    }
    @()
}

function ConvertFrom-NexusRunnerLogLine {
    <#
    .SYNOPSIS
    The step and message of one NexusFleet log line, for the panel's "now doing" line.

    .DESCRIPTION
    A line reads "<time> <LEVEL> run=<id> host=<name> step=<step> <message>" (Write-NexusLog). Returns $null for a
    line in another shape, so a change in the log format shows no progress rather than a wrong one.

    .PARAMETER Line
    One log line.

    .EXAMPLE
    ConvertFrom-NexusRunnerLogLine -Line $job.log[-1]
    #>
    [CmdletBinding()]
    [OutputType([System.Collections.Specialized.OrderedDictionary])]
    param(
        [AllowEmptyString()]
        [AllowNull()]
        [string]$Line
    )

    if ($Line -match '^(\S+)\s+\S+\s+run=\S+\s+host=\S+\s+step=(\S+)\s(.*)$') {
        return [ordered]@{ at = $Matches[1]; step = $Matches[2]; message = $Matches[3] }
    }
    $null
}

function Invoke-NexusRunnerQueue {
    <#
    .SYNOPSIS
    Moves the jobs along: shows a running job's log, ends a finished or hung job, and starts the next one.

    .DESCRIPTION
    Start-NexusFleetRunner.ps1 calls this about once a second, between requests. One job runs at a time, the others
    wait in order.

    - A running job gets the lines of its host log so far, and its last step as progress, so the panel shows what
      NexusFleet is doing while it works (an install takes minutes).
    - A job past MaxRunMinutes is stopped and fails with a Fix: sentence, so one hung host never blocks the queue.
    - A finished job gets state succeeded (every host succeeded) or failed, its results, its log and its error.
    - Beyond KeepFinished finished jobs, the oldest are forgotten.

    The API token and the host's passwords of a job are dropped as soon as the job has started: they live only in the
    background job.

    .PARAMETER State
    The runner's state (Initialize-NexusRunnerState).

    .PARAMETER Now
    The current time (UTC). The tests pass their own, to reach the time-out without waiting.

    .EXAMPLE
    Invoke-NexusRunnerQueue -State $state
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [hashtable]$State,

        [datetime]$Now = [DateTime]::UtcNow
    )

    # 1. The running job: its log so far, and whether it is done or hung.
    if ($State.Running) {
        $entry = $State.Jobs[$State.Running]
        $job = $entry.Job
        $background = $entry.Background
        $started = [DateTime]::Parse($job.startedAt, [Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::RoundtripKind)

        if ($State.LogRoot) {
            $job.log = @(Get-NexusRunnerLog -LogRoot $State.LogRoot -Since $started)
            if ($job.log.Count -gt 0) {
                $job.progress = ConvertFrom-NexusRunnerLogLine -Line $job.log[-1]
            }
        }

        $finished = $background.State -in 'Completed', 'Failed', 'Stopped'
        $hung = -not $finished -and ($Now - $started).TotalMinutes -ge $State.MaxRunMinutes
        if ($hung) {
            Stop-Job -Job $background
            Remove-Job -Job $background -Force
            $job.error = ("The install ran longer than $($State.MaxRunMinutes) minutes and was stopped. " +
                'Fix: look at the log for the last step it reached, check that host, and start the install again.')
            $job.state = 'failed'
            $job.finishedAt = $Now.ToString('o')
            $entry.Background = $null
            $State.Running = $null
        }
        elseif ($finished) {
            $errors = @()
            $outcome = Receive-Job -Job $background -ErrorAction SilentlyContinue -ErrorVariable errors |
                Select-Object -Last 1
            Remove-Job -Job $background -Force

            # Read the log once more: the job may have written its last lines after the read above.
            if ($State.LogRoot) {
                $job.log = @(Get-NexusRunnerLog -LogRoot $State.LogRoot -Since $started)
            }
            $job.finishedAt = $Now.ToString('o')
            if ($outcome) {
                $job.results = @($outcome.Results)
                $job.error = $outcome.Error
            }
            elseif ($errors.Count -gt 0) {
                $job.error = "$($errors[0])"
            }
            else {
                $job.error = 'the job ended without a result'
            }
            $allSucceeded = $job.results.Count -gt 0 -and -not ($job.results | Where-Object { -not $_.Success })
            if ($allSucceeded -and -not $job.error) {
                $job.state = 'succeeded'
            }
            else {
                $job.state = 'failed'
            }
            $entry.Background = $null
            $State.Running = $null
        }
    }

    # 2. Forget the oldest finished jobs beyond KeepFinished.
    $done = @($State.Jobs.Keys | Where-Object { $State.Jobs[$_].Job.state -in 'succeeded', 'failed' })
    if ($done.Count -gt $State.KeepFinished) {
        foreach ($id in $done | Select-Object -First ($done.Count - $State.KeepFinished)) {
            $State.Jobs.Remove($id)
        }
    }

    # 3. Nothing runs and a job waits: start it.
    if (-not $State.Running -and $State.Queue.Count -gt 0) {
        $id = $State.Queue.Dequeue()
        $entry = $State.Jobs[$id]
        $entry.Job.state = 'running'
        $entry.Job.startedAt = $Now.ToString('o')
        $entry.Background = & $State.StartJob $entry.Job $entry.Secret $entry.HostSecret
        $entry.Secret = $null
        $entry.HostSecret = $null
        $State.Running = $id
    }
}

function Invoke-NexusRunnerInstall {
    <#
    .SYNOPSIS
    The work of one job: connect to the panel with the job's token and run Add-NexusNode for its host.

    .DESCRIPTION
    Runs in the background job (a thread of the runner). It never throws: a failure comes back as Error, so the job
    always gets an outcome. The log is not read here: the queue reads it, while the job runs and when it ends.

    .PARAMETER Job
    The job (address, user, port, name, location).

    .PARAMETER ApiToken
    The job's short-lived nxi_ token.

    .PARAMETER Setting
    The settings of Get-NexusRunnerSetting (panel URL and the agent's secrets).

    .PARAMETER KeyPath
    The runner's private SSH key.

    .PARAMETER Password
    The login password of the job's user, for a machine that is not prepared yet (K24). Optional.

    .PARAMETER SudoPassword
    The user's sudo password, when it differs from Password. Optional.

    .EXAMPLE
    Invoke-NexusRunnerInstall -Job $job -ApiToken $token -Setting $settings -KeyPath /data/id_ed25519
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Job,

        [Parameter(Mandatory)]
        [securestring]$ApiToken,

        [Parameter(Mandatory)]
        [hashtable]$Setting,

        [Parameter(Mandatory)]
        [string]$KeyPath,

        [securestring]$Password,

        [securestring]$SudoPassword
    )

    $outcome = @{ Results = @(); Error = $null }
    try {
        Connect-NexusInfra -BaseUrl $Setting.PanelUrl -Token $ApiToken -AllowUnencryptedHttp -Confirm:$false -ErrorAction Stop |
            Out-Null

        $add = @{
            Address          = $Job.address
            User             = $Job.user
            Port             = $Job.port
            KeyFile          = $KeyPath
            RabbitMqUrl      = $Setting.RabbitMqUrl
            InternalApiToken = $Setting.InternalApiToken
            Confirm          = $false
            ErrorAction      = 'Stop'
        }
        if ($Job.name) {
            $add.Name = $Job.name
        }
        if ($Job.location) {
            $add.Location = $Job.location
        }
        # A fresh machine: Add-NexusNode prepares it with the password first (K24). Without one it asks nobody here,
        # and the preflight says what is missing.
        if ($Password) {
            $add.Password = $Password
        }
        if ($SudoPassword) {
            $add.SudoPassword = $SudoPassword
        }
        $outcome.Results = @(Add-NexusNode @add)
    }
    catch {
        $outcome.Error = "$($_.Exception.Message)"
    }
    $outcome
}
