<#
.SYNOPSIS
Starts the NexusFleet runner: the HTTP service through which the NexusInfra panel adds nodes with NexusFleet.

.DESCRIPTION
The container's entry point (runner/Dockerfile). It reads its settings from the environment, prepares its data
folder (SSH key, config), and then answers requests on -Port until it is stopped. Between requests it moves the jobs
along: one Add-NexusNode at a time, in a background thread, so a long installation never blocks the API.

The contract (routes, fields, states) is in docs/panel-integration.md; the functions are in NexusFleetRunner.ps1.

.PARAMETER Port
The port to listen on, on every address of the container (only the compose network reaches it).

.PARAMETER DataFolder
The runner's volume: its SSH key, config, known hosts, and NexusFleet's user folder (logs, inventory).

.PARAMETER ManifestPath
The NexusFleet module to use.

.EXAMPLE
./runner/Start-NexusFleetRunner.ps1
Starts the runner as the container does: port 9500, data in /data.

.EXAMPLE
./runner/Start-NexusFleetRunner.ps1 -Port 9501 -DataFolder ./runner-data -ManifestPath ./NexusFleet.psd1
Starts it from a clone, for a test on your own machine (the environment variables must be set).
#>
[CmdletBinding()]
param(
    [ValidateRange(1, 65535)]
    [int]$Port = 9500,

    [string]$DataFolder = '/data',

    [string]$ManifestPath = '/opt/nexusfleet/NexusFleet.psd1'
)

$ErrorActionPreference = 'Stop'
. (Join-Path -Path $PSScriptRoot -ChildPath 'NexusFleetRunner.ps1')

$settings = Get-NexusRunnerSetting
$folder = Initialize-NexusRunnerFolder -Folder $DataFolder -Setting $settings

# NexusFleet's user folder and config: the logs and the inventory go to the volume, the config is the runner's.
$env:NEXUSFLEET_HOME = Join-Path -Path $DataFolder -ChildPath 'nexusfleet'
$env:NEXUSFLEET_CONFIG = $folder.ConfigPath

# How one job is started: a thread in this process that imports the module and runs Invoke-NexusRunnerInstall.
# $using: hands the values to the thread; .GetNewClosure() keeps those of this script with the block.
$functionsFile = Join-Path -Path $PSScriptRoot -ChildPath 'NexusFleetRunner.ps1'
$moduleManifest = $ManifestPath
$keyPath = $folder.KeyPath
$startJob = {
    param($Job, $ApiToken, $HostSecret)
    $jobToRun = $Job
    $jobToken = $ApiToken
    # The passwords of a fresh machine (K24), or none.
    $jobHostSecret = if ($HostSecret) { $HostSecret } else { @{} }
    Start-ThreadJob -ScriptBlock {
        . $using:functionsFile
        Import-Module -Name $using:moduleManifest -Force
        $install = @{ Job = $using:jobToRun; ApiToken = $using:jobToken; Setting = $using:settings; KeyPath = $using:keyPath }
        $hostSecret = $using:jobHostSecret
        if ($hostSecret.Password) { $install.Password = $hostSecret.Password }
        if ($hostSecret.SudoPassword) { $install.SudoPassword = $hostSecret.SudoPassword }
        Invoke-NexusRunnerInstall @install
    }
}.GetNewClosure()

$logRoot = Join-Path -Path $env:NEXUSFLEET_HOME -ChildPath 'logs'
$state = Initialize-NexusRunnerState -InternalApiToken $settings.InternalApiToken -PublicKey $folder.PublicKey `
    -StartJob $startJob -LogRoot $logRoot

$listener = [System.Net.HttpListener]::new()
$listener.Prefixes.Add("http://+:$Port/")
$listener.Start()
Write-Information -MessageData "NexusFleet runner listening on port $Port" -InformationAction Continue

try {
    while ($listener.IsListening) {
        $waiting = $listener.GetContextAsync()
        # Wait for a request, but look at the jobs every second meanwhile.
        while (-not $waiting.Wait(1000)) {
            Invoke-NexusRunnerQueue -State $state
        }
        $context = $waiting.Result

        $body = $null
        if ($context.Request.HasEntityBody) {
            $reader = [System.IO.StreamReader]::new($context.Request.InputStream, [Text.Encoding]::UTF8)
            $body = $reader.ReadToEnd()
            $reader.Dispose()
        }
        try {
            $answer = Invoke-NexusRunnerRequest -State $state -Method $context.Request.HttpMethod `
                -Path $context.Request.Url.AbsolutePath -Authorization $context.Request.Headers['Authorization'] -Body $body
        }
        catch {
            $answer = @{ Status = 500; Body = @{ error = "the runner failed: $($_.Exception.Message)" } }
        }

        # Depth 8: a job's results hold the steps of every host.
        $bytes = [Text.Encoding]::UTF8.GetBytes(($answer.Body | ConvertTo-Json -Depth 8 -Compress))
        $context.Response.StatusCode = $answer.Status
        $context.Response.ContentType = 'application/json'
        $context.Response.OutputStream.Write($bytes, 0, $bytes.Length)
        $context.Response.Close()

        Invoke-NexusRunnerQueue -State $state
    }
}
finally {
    $listener.Stop()
}
