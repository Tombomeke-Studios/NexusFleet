<#
.SYNOPSIS
Starts the Portainer lab: a Portainer CE server and two fresh Ubuntu hosts, for the Portainer connector end to end.

.DESCRIPTION
A lab on this machine that needs nothing but Docker (see docker-compose.yml for the layout), for the second connector
(Platform = 'Portainer', K27-K29, docs/connectors.md#portainer):
  1. Creates lab/portainer-lab/.keys/ (git-ignored): an SSH key pair, an empty known_hosts, and .env with random
     secrets for this lab (the AGENT_SECRET of the server and the agents, the password of Portainer's admin).
  2. Builds the host image (the node lab's) and starts the stack (docker compose).
  3. Waits for Portainer, which made its administrator at its first start from .keys/admin-password
     (--admin-password-file: Portainer 2.45 refuses POST /api/users/admin/init without the setup token it prints in
     its log), signs in and creates an API key for NexusFleet (POST /api/users/<id>/tokens).
  4. Writes for NexusFleet: .keys/api-key, .keys/portainer.lab.psd1 (config override: Platform Portainer, the API
     address, the agent image by digest, known_hosts) and .keys/inventory.lab.json (the two hosts; their agentUrl is
     the address Portainer reaches them on, K38).
Every secret here is a lab-only value, created by this script and kept in the git-ignored .keys folder; none is
printed or put on a command line.

.PARAMETER Remove
Stops the lab and deletes its containers and volumes (the .keys folder stays; delete it by hand for new secrets).

.PARAMETER ShowLogs
Prints the last lines of Portainer's log and of the Portainer agent on each host, and changes nothing (CI does this
after a failure).

.EXAMPLE
./lab/portainer-lab/Start-PortainerLab.ps1

Starts the lab; then ./tools/Invoke-NexusTests.ps1 -Suite Portainer runs the Portainer integration tests against it.

.EXAMPLE
./lab/portainer-lab/Start-PortainerLab.ps1 -Remove
#>
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Lab-only secrets, created by this script in the git-ignored .keys folder.')]
[CmdletBinding(SupportsShouldProcess)]
param(
    [switch]$Remove,

    [switch]$ShowLogs
)
# The agent image of the same Portainer release as the server (docker-compose.yml), pinned by digest.
$agentImage = 'portainer/agent:2.45.5@sha256:e6415d010372784d42693789b3d5f4931aa7d5edf9fa2fd3490755fedb0325da'
$baseUrl = 'http://127.0.0.1:29000/api'

$keyFolder = Join-Path -Path $PSScriptRoot -ChildPath '.keys'
$envFile = Join-Path -Path $keyFolder -ChildPath '.env'
$compose = @('compose', '--project-directory', $PSScriptRoot, '--env-file', $envFile)

if ($ShowLogs) {
    docker @compose logs --tail 80 portainer
    $keyPath = Join-Path -Path $keyFolder -ChildPath 'id_ed25519'
    foreach ($port in 2241, 2242) {
        Write-Output "== the Portainer agent on 127.0.0.1:$port"
        ssh -i $keyPath -o "UserKnownHostsFile=$(Join-Path -Path $keyFolder -ChildPath 'known_hosts')" -o BatchMode=yes `
            -o StrictHostKeyChecking=accept-new -p $port fleet@127.0.0.1 'sudo -n docker ps -a; sudo -n docker logs --tail 80 portainer_agent' 2>&1
    }
    return
}

if ($Remove) {
    if (-not (Test-Path -Path $envFile)) {
        Write-Verbose 'There is no lab to remove.'
        return
    }
    if ($PSCmdlet.ShouldProcess('nexusfleet-portainer-lab', 'Remove the lab containers and volumes')) {
        docker @compose down --volumes --remove-orphans
    }
    return
}

# 1. Keys and secrets (kept between runs, so a restarted lab keeps the same AGENT_SECRET and admin password).
if (-not (Test-Path -Path $keyFolder)) {
    New-Item -Path $keyFolder -ItemType Directory | Out-Null
}
$keyPath = Join-Path -Path $keyFolder -ChildPath 'id_ed25519'
if (-not (Test-Path -Path $keyPath)) {
    ssh-keygen -t ed25519 -N '' -C 'nexusfleet-portainer-lab' -f $keyPath -q
    if ($LASTEXITCODE -ne 0) { throw 'ssh-keygen failed' }
}
$knownHosts = Join-Path -Path $keyFolder -ChildPath 'known_hosts'
# Empty at every start: a rebuilt image has new host keys, and ssh would refuse those (accept-new, never "no").
New-Item -Path $knownHosts -ItemType File -Force | Out-Null
if (-not (Test-Path -Path $envFile)) {
    $random = { [Convert]::ToHexString([System.Security.Cryptography.RandomNumberGenerator]::GetBytes(24)).ToLower() }
    $lines = @(
        "AGENT_SECRET=$(& $random)"
        # Portainer wants at least 12 characters; this is 48.
        "ADMIN_PASSWORD=$(& $random)"
        "LAB_PUBKEY=$((Get-Content -Path "$keyPath.pub" -Raw).Trim())"
    )
    Set-Content -Path $envFile -Value $lines
}
$settings = @{}
foreach ($line in Get-Content -Path $envFile) {
    $key, $value = $line -split '=', 2
    $settings[$key] = $value
}
# The administrator's password as Portainer reads it at its first start (docker-compose.yml), without a line break.
Set-Content -Path (Join-Path -Path $keyFolder -ChildPath 'admin-password') -Value $settings.ADMIN_PASSWORD -NoNewline

# 2. The stack.
if (-not $PSCmdlet.ShouldProcess('nexusfleet-portainer-lab', 'Build and start the lab')) {
    return
}
# Again when a registry fails for a moment (a 502 from Docker Hub for one blob, #309): the node lab's helper.
$retry = Join-Path -Path $PSScriptRoot -ChildPath '../node-lab/Invoke-NexusLabRetry.ps1'
& $retry -Description 'docker compose up' -Command { docker @compose up --detach --build }

# 3. Wait for Portainer. GET /system/status needs no sign-in.
$up = $false
foreach ($attempt in 1..60) {
    try {
        $status = Invoke-RestMethod -Uri "$baseUrl/system/status" -TimeoutSec 5
        Write-Verbose "Portainer $($status.Version) answers"
        $up = $true
        break
    }
    catch {
        Start-Sleep -Seconds 2
    }
}
if (-not $up) { throw "Portainer at $baseUrl did not answer within 2 minutes; see: docker compose -p nexusfleet-portainer-lab logs portainer" }

# Sign in as the administrator Portainer made from the password file.
$admin = @{ Username = 'admin'; Password = $settings.ADMIN_PASSWORD } | ConvertTo-Json
$jwt = (Invoke-RestMethod -Method Post -Uri "$baseUrl/auth" -Body $admin -ContentType 'application/json').jwt
$signedIn = @{ Authorization = "Bearer $jwt" }
$me = Invoke-RestMethod -Uri "$baseUrl/users/me" -Headers $signedIn

# The API key for NexusFleet. A kept key only counts when this Portainer still knows it: its database lives in the
# volume portainer-data, so a removed lab has forgotten every key.
$keyFile = Join-Path -Path $keyFolder -ChildPath 'api-key'
$keyValid = $false
if (Test-Path -Path $keyFile) {
    try {
        $null = Invoke-RestMethod -Uri "$baseUrl/users/me" -Headers @{ 'X-API-Key' = (Get-Content -Path $keyFile -Raw).Trim() } -TimeoutSec 5
        $keyValid = $true
    }
    catch {
        Write-Verbose 'The kept API key is no longer valid; creating a new one.'
    }
}
if (-not $keyValid) {
    # Portainer asks the user's password again before it makes a key.
    $body = @{ description = 'nexusfleet-lab'; password = $settings.ADMIN_PASSWORD } | ConvertTo-Json
    $created = Invoke-RestMethod -Method Post -Uri "$baseUrl/users/$($me.Id)/tokens" -Headers $signedIn -Body $body -ContentType 'application/json'
    Set-Content -Path $keyFile -Value $created.rawAPIKey -NoNewline
}

# 4. What NexusFleet needs for this lab.
$labConfig = @"
# Written by lab/portainer-lab/Start-PortainerLab.ps1: NexusFleet config override for the Portainer lab.
# The API on 127.0.0.1 over HTTP (Portainer's --http-enabled port): the key never leaves this machine.
@{
    Platform       = 'Portainer'
    Api            = @{ BaseUrl = '$baseUrl'; SecretName = 'NexusFleet-PortainerLabKey' }
    PortainerAgent = @{ Image = '$agentImage' }
    Ssh            = @{ KnownHostsFile = '$($knownHosts.Replace('\', '/'))' }
}
"@
Set-Content -Path (Join-Path -Path $keyFolder -ChildPath 'portainer.lab.psd1') -Value $labConfig

# NexusFleet reaches the hosts over ssh on 127.0.0.1; Portainer reaches their agents on the lab network (K38).
$inventory = [ordered]@{
    defaults = [ordered]@{ user = 'fleet'; location = 'lab'; keyFile = $keyPath.Replace('\', '/') }
    hosts    = @(
        [ordered]@{ name = 'portainer-lab1'; address = '127.0.0.1'; port = 2241; agentUrl = 'https://172.29.60.21:9001' }
        [ordered]@{ name = 'portainer-lab2'; address = '127.0.0.1'; port = 2242; agentUrl = 'https://172.29.60.22:9001' }
    )
}
$inventory | ConvertTo-Json -Depth 4 | Set-Content -Path (Join-Path -Path $keyFolder -ChildPath 'inventory.lab.json')

[pscustomobject]@{
    Portainer = "$baseUrl (Portainer $($status.Version); HTTPS with its own certificate on https://127.0.0.1:29443/api)"
    Hosts     = 'portainer-lab1 (127.0.0.1:2241, agent 172.29.60.21:9001), portainer-lab2 (127.0.0.1:2242, agent 172.29.60.22:9001)'
    Config    = 'lab/portainer-lab/.keys/portainer.lab.psd1'
    Inventory = 'lab/portainer-lab/.keys/inventory.lab.json'
}
