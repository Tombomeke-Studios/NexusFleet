<#
.SYNOPSIS
Presses the panel's "New node" button through the API, for a freshly installed host, and checks what NexusFleet did.

.DESCRIPTION
The end-to-end proof of the panel integration (K22, docs/panel-integration.md) and of preparing a fresh host (K24),
against the node lab started with -WithRunner (and -BuildFrom a NexusInfra with the fleet install). It does what
the dashboard's form does, as the signed-in lab admin:

  1. Signs in (POST /auth/login): the install route refuses an API token, only a signed-in person may start it.
  2. GET /config must list the feature fleet-install, and GET /nodes/install/ssh-key the runner's key.
  3. POST /nodes/install for node4 (user "fresh", its password from the lab's .env), then follows
     GET /nodes/install/<job> until the job ends.
  4. Presses the button a second time for the same host, without a password: the host now knows the runner's key,
     and nothing changes.

and then checks, each as a line of the result:
  - the first job succeeded, and NexusInfra reports the node healthy (GET /nodes);
  - the second job succeeded without changing anything;
  - the password is in no answer the panel gave;
  - the jobs' short-lived API tokens are revoked once the jobs are done (GET /me/tokens).

Writes the answers of the last poll of each job and summary.md to -OutputPath. Throws when a check fails.

.PARAMETER BaseUrl
The lab panel (the gateway). Default: http://127.0.0.1:29400.

.PARAMETER Address
The fresh host as the runner reaches it on the lab network. Default: 172.29.50.24 (node4).

.PARAMETER NodeName
The node name to install it under. Default: node-fresh.

.PARAMETER TimeoutMinutes
How long one job may take before the test gives up. Default: 15 (the runner stops a job after 15 minutes too).

.PARAMETER OutputPath
Where to write the job answers and summary.md. Default: TestResults/panel in the repository.

.EXAMPLE
./lab/node-lab/Start-NodeLab.ps1 -Version fleet-community -BuildFrom ../NexusInfra -WithRunner
./lab/node-lab/Test-NexusPanelInstall.ps1

Starts the lab with the runner, then installs node4 through the panel's API and prints the checks.
#>
[CmdletBinding()]
[OutputType([pscustomobject])]
param(
    [string]$BaseUrl = 'http://127.0.0.1:29400',

    [string]$Address = '172.29.50.24',

    [string]$NodeName = 'node-fresh',

    [ValidateRange(1, 60)]
    [int]$TimeoutMinutes = 15,

    [string]$OutputPath = (Join-Path -Path $PSScriptRoot -ChildPath '../../TestResults/panel')
)

$ErrorActionPreference = 'Stop'
$jobTimeout = [TimeSpan]::FromMinutes($TimeoutMinutes)
$null = New-Item -Path $OutputPath -ItemType Directory -Force

# The lab's own secrets (lab-only values, written by Start-NodeLab.ps1).
$settings = @{}
foreach ($line in Get-Content -Path (Join-Path -Path $PSScriptRoot -ChildPath '.keys/.env')) {
    $key, $value = $line -split '=', 2
    $settings[$key] = $value
}
if (-not $settings.FRESH_PASSWORD) {
    throw 'The lab has no FRESH_PASSWORD; start it with Start-NodeLab.ps1 -WithRunner.'
}

# Every answer the panel gives, as text, to look for the password afterwards.
$answers = [System.Collections.Generic.List[string]]::new()
$call = {
    param([string]$Method, [string]$Path, [object]$Body)
    $request = @{ Method = $Method; Uri = "$BaseUrl$Path"; Headers = $headers; TimeoutSec = 30 }
    if ($Body) {
        $request.Body = $Body | ConvertTo-Json -Depth 5
        $request.ContentType = 'application/json'
    }
    $answer = Invoke-RestMethod @request
    $answers.Add(($answer | ConvertTo-Json -Depth 20 -Compress))
    $answer
}

# 1. Signed in as the lab admin, like a person in the dashboard.
$login = @{ email = 'admin@lab.local'; password = $settings.ADMIN_PASSWORD } | ConvertTo-Json
$jwt = (Invoke-RestMethod -Method Post -Uri "$BaseUrl/auth/login" -Body $login -ContentType 'application/json').token
$headers = @{ Authorization = "Bearer $jwt" }

# 2. The feature and the runner's key.
$features = @((& $call GET '/config').features)
if ('fleet-install' -notin $features) {
    throw "The panel does not list the feature fleet-install (features: $($features -join ', ')). Start the lab with -WithRunner and -BuildFrom a NexusInfra with the fleet install."
}
$publicKey = (& $call GET '/nodes/install/ssh-key').publicKey
Write-Output "Runner key: $publicKey"

# 3. and 4. One press of the button, followed until the job ends.
$press = {
    param([hashtable]$Form, [string]$Label)
    $started = & $call POST '/nodes/install' $Form
    Write-Output "${Label}: job $($started.jobId)"
    $deadline = [DateTime]::UtcNow + $jobTimeout
    $seen = ''
    do {
        Start-Sleep -Seconds 5
        $job = & $call GET "/nodes/install/$($started.jobId)"
        $now = if ($job.progress) { "$($job.state): $($job.progress.step) $($job.progress.message)" } else { $job.state }
        if ($now -ne $seen) {
            Write-Output "  $now"
            $seen = $now
        }
    } while ($job.state -notin 'succeeded', 'failed' -and [DateTime]::UtcNow -lt $deadline)
    $job | ConvertTo-Json -Depth 20 | Set-Content -Path (Join-Path -Path $OutputPath -ChildPath "$Label.json")
    $job
}

$form = @{ address = $Address; user = 'fresh'; name = $NodeName; location = 'lab'; password = $settings.FRESH_PASSWORD }
$first = & $press $form 'first-install' | Select-Object -Last 1
$second = & $press @{ address = $Address; user = 'fresh'; name = $NodeName; location = 'lab' } 'second-install' | Select-Object -Last 1

# The checks.
$checks = [System.Collections.Generic.List[object]]::new()
$add = {
    param([string]$Check, [bool]$Holds, [string]$Detail)
    $checks.Add([pscustomobject]@{ Check = $Check; Holds = $Holds; Detail = $Detail })
}

& $add 'The first job (with the password) succeeded' ($first.state -eq 'succeeded') "$($first.state) $($first.error) $(@($first.results | ForEach-Object { "$($_.Host): $($_.Step) $($_.Error)" }) -join '; ')"

$node = @(& $call GET '/nodes') | ForEach-Object { $_ } | Where-Object id -EQ $NodeName | Select-Object -First 1
& $add 'NexusInfra reports the node healthy' ($node.health -eq 'healthy') "health: $($node.health)"

$unchanged = $second.state -eq 'succeeded' -and -not ($second.results | Where-Object Changed)
& $add 'The second job (key only) changed nothing' $unchanged "$($second.state), changed: $(@($second.results.Changed) -join ', ')"

$leaked = @($answers | Where-Object { $_.Contains($settings.FRESH_PASSWORD) }).Count
& $add 'The password is in no answer of the panel' ($leaked -eq 0) "$leaked of $($answers.Count) answers"

$tokens = @(& $call GET '/me/tokens') | ForEach-Object { $_ } | Where-Object name -Like 'NexusFleet install*'
& $add 'The jobs'' API tokens are revoked' ($tokens.Count -eq 0) "$($tokens.Count) left"

$table = @('| Check | Holds | Detail |', '|---|---|---|') + @($checks | ForEach-Object { "| $($_.Check) | $(if ($_.Holds) { 'yes' } else { '**no**' }) | $($_.Detail -replace '\|', '/') |" })
$summary = @('## The panel''s New node button, end to end', '', "Fresh host $Address installed as $NodeName through the panel's API and NexusFleet's runner.", '') + $table
$summary | Set-Content -Path (Join-Path -Path $OutputPath -ChildPath 'summary.md')
$checks | Format-Table -AutoSize -Wrap | Out-String | Write-Output

$failed = @($checks | Where-Object { -not $_.Holds })
if ($failed.Count -gt 0) {
    throw "The panel test failed: $(@($failed.Check) -join '; '). See $OutputPath."
}
