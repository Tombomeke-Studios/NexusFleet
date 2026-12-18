<#
.SYNOPSIS
Runs the NexusFleet demo on the node lab in one command: every lab host, and one host that cannot work.

.DESCRIPTION
The node lab (lab/node-lab/Start-NodeLab.ps1) writes everything a demo needs into its .keys folder. This script
puts it together and runs Invoke-NexusDemo.ps1:
  1. The lab config override, through $env:NEXUSFLEET_CONFIG (nothing is written into config/; the variable is put
     back afterwards).
  2. The connection, with the lab's API token.
  3. A demo inventory: the two direct hosts, the outbound host when the control plane lists the agent-link feature,
     and node-broken, a host on a port where nothing listens. node-broken is the failing host of criterion 3.
  4. Invoke-NexusDemo.ps1 with the lab's agent secrets.
  5. The backup extra (K37): New-NexusLabServer.ps1 puts the server backup-demo on the first lab host, and
     Invoke-NexusBackupDemo.ps1 adds the section "Backups (extra)" to the same summary.md. A failure there never
     changes the three criteria; it becomes a check that does not hold, with the reason.
Returns what Invoke-NexusDemo.ps1 returns (Folder, Phases, Criteria) plus Backup (Phases, Checks). CI runs it on a
fresh lab and fails when a criterion or a backup check does not hold; locally it is the quickest way to see the whole
MVP work.

With -Platform Portainer the same demo runs against the Portainer lab (lab/portainer-lab/Start-PortainerLab.ps1,
#270): its config override (Platform = 'Portainer'), Connect-NexusFleet -Platform Portainer with the lab's API key,
its two hosts plus portainer-broken, and the lab's AGENT_SECRET. The three criteria then mean: one command turns the
hosts into environments Portainer reports up, a second run changes nothing, one failing host does not stop the others.

.PARAMETER Platform
NexusInfra (default: the node lab) or Portainer (the Portainer lab).

.PARAMETER KeysPath
The lab's .keys folder. Default: lab/node-lab/.keys, or lab/portainer-lab/.keys with -Platform Portainer.

.PARAMETER OutputPath
Where the demo results go. Default: lab/demo/results/ (git-ignored).

.EXAMPLE
./lab/node-lab/Start-NodeLab.ps1
./lab/demo/Invoke-NexusLabDemo.ps1

Starts the node lab, then runs the demo on it and prints each phase, the three criteria and the backup checks.

.EXAMPLE
./lab/portainer-lab/Start-PortainerLab.ps1
./lab/demo/Invoke-NexusLabDemo.ps1 -Platform Portainer

The same demo for the second connector, against a real Portainer CE (without the backup part: Portainer has none).
#>
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Lab-only secrets, created by Start-NodeLab.ps1 in the git-ignored .keys folder.')]
[CmdletBinding()]
param(
    [ValidateSet('NexusInfra', 'Portainer')]
    [string]$Platform = 'NexusInfra',

    [string]$KeysPath,

    [string]$OutputPath = (Join-Path -Path $PSScriptRoot -ChildPath 'results')
)

$ErrorActionPreference = 'Stop'
if (-not $KeysPath) {
    $lab = if ($Platform -eq 'Portainer') { 'portainer-lab' } else { 'node-lab' }
    $KeysPath = Join-Path -Path $PSScriptRoot -ChildPath "../$lab/.keys"
}
$keys = (Resolve-Path -Path $KeysPath).ProviderPath
Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force

# The lab's secrets: key=value lines, written by the lab's start script.
$settings = @{}
foreach ($line in Get-Content -Path (Join-Path -Path $keys -ChildPath '.env')) {
    $key, $value = $line -split '=', 2
    $settings[$key] = $value
}

$previousConfig = $env:NEXUSFLEET_CONFIG
try {
    if ($Platform -eq 'Portainer') {
        $env:NEXUSFLEET_CONFIG = Join-Path -Path $keys -ChildPath 'portainer.lab.psd1'
        $apiKey = ConvertTo-SecureString -String (Get-Content -Path (Join-Path -Path $keys -ChildPath 'api-key') -Raw).Trim() -AsPlainText -Force
        $connection = Connect-NexusFleet -Platform Portainer -Token $apiKey
        Write-Verbose "Connected to $($connection.BaseUrl) as $($connection.User)"

        $lab = Get-Content -Path (Join-Path -Path $keys -ChildPath 'inventory.lab.json') -Raw | ConvertFrom-Json
        # Nothing listens on this port, so the preflight fails at Reachable, and the other hosts must go on (criterion 3).
        $hosts = @($lab.hosts) + [pscustomobject]@{ name = 'portainer-broken'; address = '127.0.0.1'; port = 2249; agentUrl = 'https://172.29.60.29:9001' }
        $secrets = @{ AgentSecret = ConvertTo-SecureString -String $settings.AGENT_SECRET -AsPlainText -Force }
    }
    else {
        $env:NEXUSFLEET_CONFIG = Join-Path -Path $keys -ChildPath 'nexusinfra.lab.psd1'
        $tokenText = (Get-Content -Path (Join-Path -Path $keys -ChildPath 'api-token') -Raw).Trim()
        $token = ConvertTo-SecureString -String $tokenText -AsPlainText -Force
        $connection = Connect-NexusInfra -Token $token
        Write-Verbose "Connected to $($connection.BaseUrl) as $($connection.User)"

        # Does this control plane have the agent link? Only then can the outbound host work.
        $features = @((Invoke-RestMethod -Uri "$($connection.BaseUrl)/config" -Headers @{ Authorization = "Bearer $tokenText" }).features)
        $hasLink = 'agent-link' -in $features

        $lab = Get-Content -Path (Join-Path -Path $keys -ChildPath 'inventory.lab.json') -Raw | ConvertFrom-Json
        $hosts = @($lab.hosts)
        if ($hasLink) {
            $outbound = Get-Content -Path (Join-Path -Path $keys -ChildPath 'inventory.outbound.json') -Raw | ConvertFrom-Json
            $hosts += @($outbound.hosts)
        }
        # Nothing listens on this port, so the preflight fails at Reachable, and the other hosts must go on (criterion 3).
        $hosts += [pscustomobject]@{ name = 'node-broken'; address = '127.0.0.1'; port = 2239; agentUrl = 'http://172.29.50.29:9100' }
        # The broker as the hosts see it, on the lab network.
        $secrets = @{
            RabbitMqUrl      = ConvertTo-SecureString -String "amqp://$($settings.RABBITMQ_USER):$($settings.RABBITMQ_PASS)@172.29.50.10:5672" -AsPlainText -Force
            InternalApiToken = ConvertTo-SecureString -String $settings.INTERNAL_API_TOKEN -AsPlainText -Force
        }
    }

    $null = New-Item -Path $OutputPath -ItemType Directory -Force
    $inventoryPath = Join-Path -Path $OutputPath -ChildPath 'inventory.demo.json'
    [ordered]@{ defaults = $lab.defaults; hosts = $hosts } | ConvertTo-Json -Depth 4 | Set-Content -Path $inventoryPath
    Write-Verbose "Demo inventory ($Platform): $(@($hosts.name) -join ', ')"

    $demo = & (Join-Path -Path $PSScriptRoot -ChildPath 'Invoke-NexusDemo.ps1') -InventoryPath $inventoryPath -OutputPath $OutputPath @secrets
    # Portainer has no backups (docs/connectors.md): its demo ends with the three criteria.
    if ($Platform -eq 'Portainer') {
        return $demo
    }

    # The backup extra: one real server on the first lab host, then its backups and retention.
    try {
        $null = & (Join-Path -Path $PSScriptRoot -ChildPath '../node-lab/New-NexusLabServer.ps1') -Node $lab.hosts[0].name -Token $token
        $backup = & (Join-Path -Path $PSScriptRoot -ChildPath 'Invoke-NexusBackupDemo.ps1') -ServerName 'backup-demo' -Folder $demo.Folder
    }
    catch {
        $reason = $_.Exception.Message
        $backup = [pscustomobject]@{
            Phases = @()
            Checks = @([pscustomobject]@{ Check = 'the backup part ran'; Holds = $false; Detail = $reason })
        }
        Add-Content -Path (Join-Path -Path $demo.Folder -ChildPath 'summary.md') -Value @('', '## Backups (extra)', '', "Did not run: $reason")
    }

    [pscustomobject]@{
        Folder   = $demo.Folder
        Phases   = $demo.Phases
        Criteria = $demo.Criteria
        Backup   = $backup
    }
}
finally {
    $env:NEXUSFLEET_CONFIG = $previousConfig
}
