<#
.SYNOPSIS
Creates one small, real server on a node through NexusInfra's own API, and waits until it runs: something to back up.

.DESCRIPTION
The node lab runs no servers, so a backup needs one first. Creating servers is NexusInfra's work, not NexusFleet's
(K36), so this lab helper asks NexusInfra for one, exactly as the panel does:
  1. GET /deployments?q=<Name>: a server with this name already there is used again (the helper can run twice).
  2. Otherwise POST /deployments with the image, the node, the directory it keeps (persistPaths) and autoRestart.
     NexusInfra sends the start to the node's agent, which pulls the image and starts the container.
  3. GET /deployments/<id> every two seconds until the server runs in the same container three times in a row, and
     its data directory can be read there (GET /deployments/<id>/files): only then can a backup read it (#307).
     Failed, crashed or stopped is an error at once.
With -Remove it deletes the server again (DELETE /deployments/<id>); the node then allows its own removal again.

The default image is the lab's own registry (Docker's registry:3, pinned by digest, the same as the registry service
in docker-compose.yml): about 10 MB, it keeps running without any setting, and it keeps its data in
/var/lib/registry, which NexusInfra backs up because it is the server's first persistent directory.

Works against any NexusInfra, not only the lab: give -BaseUrl and -Token (an API token with the scope write).

.PARAMETER Node
The id of the node the server must run on (the inventory name, for example node-lab1). It must be healthy.

.PARAMETER Name
The server's name. Default: backup-demo.

.PARAMETER Image
The Docker image. Default: registry:3, pinned by digest.

.PARAMETER DataPath
The directory in the container that outlives a restart, and that a backup copies. Default: /var/lib/registry.

.PARAMETER BaseUrl
The NexusInfra API. Default: the node lab's gateway, http://127.0.0.1:29400.

.PARAMETER Token
An API token with the scope write. Default: the node lab's token in lab/node-lab/.keys/api-token.

.PARAMETER TimeoutSeconds
How long to wait until the server runs. The first start pulls the image on the node. Default: 180.

.PARAMETER Remove
Delete the server with this name instead (nothing happens when there is none).

.EXAMPLE
./lab/node-lab/New-NexusLabServer.ps1 -Node node-lab1

Creates the server backup-demo on node-lab1 of the node lab and returns it once it runs.

.EXAMPLE
./lab/node-lab/New-NexusLabServer.ps1 -Node node-lab1 -Remove

Deletes the server backup-demo again.

.EXAMPLE
./lab/node-lab/New-NexusLabServer.ps1 -Node node-vm1 -BaseUrl http://192.168.56.1:9400 -Token (Read-Host -AsSecureString 'API token')

The same server on a lab VM, through your own control plane.
#>
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Lab-only token, created by Start-NodeLab.ps1 in the git-ignored .keys folder.')]
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)]
    [ValidatePattern('^[a-z][a-z0-9-]{0,62}$')]
    [string]$Node,

    [ValidatePattern('^[a-z][a-z0-9-]{0,62}$')]
    [string]$Name = 'backup-demo',

    [ValidateNotNullOrEmpty()]
    [string]$Image = 'registry:3@sha256:d4032d4cc323c1731c707931ecada07a53076eac38e3b61ae57533f170f2c6c3',

    [ValidatePattern('^/[A-Za-z0-9._/-]+$')]
    [string]$DataPath = '/var/lib/registry',

    [ValidatePattern('^https?://')]
    [string]$BaseUrl = 'http://127.0.0.1:29400',

    [securestring]$Token,

    [ValidateRange(10, 1800)]
    [int]$TimeoutSeconds = 180,

    [switch]$Remove
)

$ErrorActionPreference = 'Stop'
if (-not $Token) {
    $tokenFile = Join-Path -Path $PSScriptRoot -ChildPath '.keys/api-token'
    if (-not (Test-Path -Path $tokenFile)) {
        throw "No -Token given and no lab token in $tokenFile. Start the node lab first: ./lab/node-lab/Start-NodeLab.ps1"
    }
    $Token = ConvertTo-SecureString -String (Get-Content -Path $tokenFile -Raw).Trim() -AsPlainText -Force
}

# One request to NexusInfra. The token goes in the Authorization header; over http:// only because this is a lab
# (Invoke-RestMethod refuses a token over http:// without -AllowUnencryptedAuthentication).
$api = @{
    Authentication                 = 'Bearer'
    Token                          = $Token
    AllowUnencryptedAuthentication = $BaseUrl.StartsWith('http://')
    ContentType                    = 'application/json'
    TimeoutSec                     = 30
}

# The server with this name, or nothing. q= searches part of the name, so the name is compared exactly here.
$query = [uri]::EscapeDataString($Name)
$page = Invoke-RestMethod @api -Method Get -Uri "$BaseUrl/deployments?q=$query&limit=200"
$existing = @($page.items | Where-Object { $_.name -eq $Name }) | Select-Object -First 1

if ($Remove) {
    if ($existing -and $PSCmdlet.ShouldProcess("server $Name ($($existing.id))", 'Delete')) {
        $null = Invoke-RestMethod @api -Method Delete -Uri "$BaseUrl/deployments/$($existing.id)"
        Write-Verbose "Deleted server $Name ($($existing.id))"
    }
    return
}

$clock = [System.Diagnostics.Stopwatch]::StartNew()
if ($existing) {
    $id = $existing.id
    Write-Verbose "Server $Name exists already ($id); waiting until it runs"
}
else {
    if (-not $PSCmdlet.ShouldProcess("server $Name on node $Node", "Create from $Image")) {
        return
    }
    # autoRestart: a node whose agent just started reports what it runs; when that report comes after this
    # request, NexusInfra marks a server that is still pending as stopped, unless it asked to be kept alive.
    # Then it starts it again instead (reconcile, NexusInfra #244).
    $body = @{
        name         = $Name
        dockerImage  = $Image
        nodeId       = $Node
        persistPaths = @($DataPath)
        autoRestart  = $true
    } | ConvertTo-Json
    $created = Invoke-RestMethod @api -Method Post -Uri "$BaseUrl/deployments" -Body $body
    $id = $created.id
    Write-Verbose "Created server $Name ($id) on $Node"
}

# Wait until the server runs in the container that stays, and its data directory can be read there.
# "running" alone is not enough (#307): when the node's agent has just started, NexusInfra may restart the new server
# (reconcile, because of autoRestart). The agent then removes the first container and starts a second one, while
# GET /deployments/<id> still shows the first one as running. A backup of that moment reads a container that is gone.
# So: the same container id three polls in a row, then the data directory listed through NexusInfra's file API (the
# same container and path a backup reads). A server that failed, crashed or stopped will not run by itself: stop
# waiting at once and say so, with what NexusInfra recorded about it (its events).
$attempts = [math]::Ceiling($TimeoutSeconds / 2)
$lastContainer = $null
$sameContainer = 0
$ready = $false
$readError = 'its container did not stay the same for three polls in a row'
for ($attempt = 1; $attempt -le $attempts -and -not $ready; $attempt++) {
    $server = Invoke-RestMethod @api -Method Get -Uri "$BaseUrl/deployments/$id"
    $events = (@($server.events) | ForEach-Object { "$($_.event): $($_.message)" }) -join '; '
    if ($server.status -in 'failed', 'crashed', 'stopped') {
        throw "Server $Name ($id) on $($server.nodeId) is $($server.status), not running. Its events: $events. Delete it with -Remove and try again."
    }

    if ($server.status -eq 'running' -and $server.containerId -eq $lastContainer) {
        $sameContainer++
    }
    elseif ($server.status -eq 'running') {
        $sameContainer = 1
    }
    else {
        $sameContainer = 0
    }
    $lastContainer = $server.containerId

    if ($sameContainer -ge 3) {
        try {
            $null = Invoke-RestMethod @api -Method Get -Uri "$BaseUrl/deployments/$id/files?path=$([uri]::EscapeDataString($DataPath))"
            $ready = $true
        }
        catch {
            $readError = $_.Exception.Message
        }
    }
    if (-not $ready) {
        Start-Sleep -Seconds 2
    }
}

if ($server.status -ne 'running') {
    throw "Server $Name ($id) is still $($server.status) after $TimeoutSeconds s (the node may still be pulling $Image). Its events: $events"
}
if (-not $ready) {
    throw "Server $Name ($id) runs, but NexusInfra cannot read $DataPath in its container after $TimeoutSeconds s: $readError. Its events: $events"
}

[pscustomobject]@{
    Id          = $server.id
    Name        = $server.name
    Node        = $server.nodeId
    Status      = $server.status
    ContainerId = $server.containerId
    Image       = $Image
    Seconds     = [math]::Round($clock.Elapsed.TotalSeconds, 1)
}
