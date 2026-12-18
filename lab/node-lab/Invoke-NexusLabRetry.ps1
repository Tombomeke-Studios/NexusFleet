<#
.SYNOPSIS
Runs a native command (docker) again when it fails, a few times, with a pause that grows.

.DESCRIPTION
An image registry can fail for a moment (a 502 from Docker Hub while a blob is pulled, #309). For the node lab that is
no reason to give up: the command runs again, up to -MaxAttempts times, with a pause of -DelaySeconds times the attempt
number in between. A command that keeps failing throws, with the command's description and its last exit code.
Only for commands that can run twice without harm, such as `docker compose up --detach` and `docker build`.
The command's own output passes through.

.PARAMETER Command
The command, as a script block. Its success is read from $LASTEXITCODE (0 = success), as for every native program.

.PARAMETER Description
What the command does, for the warning and the error: for example "docker compose up".

.PARAMETER MaxAttempts
How many times it runs at most. Default: 3.

.PARAMETER DelaySeconds
The pause after the first failed attempt; after the second it is twice this, and so on. Default: 15.

.EXAMPLE
./lab/node-lab/Invoke-NexusLabRetry.ps1 -Description 'docker compose up' -Command { docker compose up --detach }

Starts the stack; after a failed pull it tries again after 15 s, then after 30 s, and then gives up.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [scriptblock]$Command,

    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$Description,

    [ValidateRange(1, 10)]
    [int]$MaxAttempts = 3,

    [ValidateRange(0, 300)]
    [int]$DelaySeconds = 15
)

for ($attempt = 1; $attempt -le $MaxAttempts; $attempt++) {
    & $Command
    $exitCode = $LASTEXITCODE
    if ($exitCode -eq 0) {
        return
    }
    if ($attempt -lt $MaxAttempts) {
        $pause = $DelaySeconds * $attempt
        Write-Warning "$Description failed (exit $exitCode, attempt $attempt of $MaxAttempts); trying again in $pause s"
        Start-Sleep -Seconds $pause
    }
}
throw "$Description failed after $MaxAttempts attempts (exit $exitCode)"
