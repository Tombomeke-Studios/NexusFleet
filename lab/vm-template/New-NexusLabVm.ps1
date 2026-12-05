<#
.SYNOPSIS
Creates lab VMs as linked clones of the template, starts them, finds their IP and takes a snapshot "fresh".

.DESCRIPTION
Per new VM:
  1. a linked clone of a snapshot of the template (prepare-template.sh), with new MAC addresses (VBoxManage's default);
  2. its memory;
  3. it starts (with a window, or -Headless);
  4. its IP: found through its MAC address in Windows' neighbour (ARP) table, after a short ping sweep of the subnet;
  5. once ssh (port 22) answers, the first boot is done (own host keys and hostname): a snapshot "fresh", the clean
     state to return to before a demo.

Names continue from what exists: with node-vm1 present, the new ones are node-vm2, node-vm3, ...
When an IP is not found, it is also on the VM's login screen; take the snapshot "fresh" yourself then.
Windows only (VirtualBox, Get-NetNeighbor). See lab/vm-template/README.md.

.PARAMETER Count
How many new VMs.

.PARAMETER MemoryMB
Memory per new VM, in order. Fewer values than VMs: the last value counts for the rest.

.PARAMETER Template
The template VM in VirtualBox.

.PARAMETER Snapshot
The template's snapshot to clone from.

.PARAMETER Prefix
The name of the new VMs, before the number.

.PARAMETER Subnet
The first three parts of your home network's addresses, to find the IPs.

.PARAMETER Headless
Start the VMs without a window.

.PARAMETER TimeoutSeconds
How long to look for the IPs.

.PARAMETER VBoxManagePath
Where VBoxManage.exe is.

.EXAMPLE
./lab/vm-template/New-NexusLabVm.ps1
Creates two VMs: the first with 2 GB, the second with 4 GB.

.EXAMPLE
./lab/vm-template/New-NexusLabVm.ps1 -Count 3 -MemoryMB 2048 -Headless
Creates three VMs of 2 GB each, without windows.
#>
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '',
    Justification = 'A lab script for a person at the keyboard: progress per VM; the result is also returned as objects.')]
[CmdletBinding()]
param(
    [ValidateRange(1, 20)]
    [int]$Count = 2,

    [ValidateRange(512, 65536)]
    [int[]]$MemoryMB = @(2048, 4096),

    [string]$Template = 'nexus-template',

    [string]$Snapshot = 'basis',

    [string]$Prefix = 'node-vm',

    [ValidatePattern('^\d{1,3}\.\d{1,3}\.\d{1,3}$')]
    [string]$Subnet = '192.168.0',

    [switch]$Headless,

    [ValidateRange(30, 600)]
    [int]$TimeoutSeconds = 180,

    [string]$VBoxManagePath = 'C:\Program Files\Oracle\VirtualBox\VBoxManage.exe'
)

$ErrorActionPreference = 'Stop'

if (-not (Test-Path -LiteralPath $VBoxManagePath)) {
    throw "VBoxManage not found at $VBoxManagePath. Install VirtualBox, or give -VBoxManagePath."
}

# Runs VBoxManage with these arguments, and throws with its output when it fails.
function Invoke-VBox {
    param([string[]]$Argument)
    $output = & $VBoxManagePath @Argument 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "VBoxManage $($Argument -join ' ') failed:`n$($output -join "`n")"
    }
    $output
}

# The existing VMs, the template and its snapshot.
$existing = @(Invoke-VBox -Argument 'list', 'vms' | ForEach-Object { if ($_ -match '^"(.+)"') { $Matches[1] } })
if ($Template -notin $existing) {
    throw "The template '$Template' does not exist in VirtualBox."
}
$snapshots = (Invoke-VBox -Argument 'snapshot', $Template, 'list', '--machinereadable') -join "`n"
if ($snapshots -notmatch "=`"$([regex]::Escape($Snapshot))`"") {
    throw "The template '$Template' has no snapshot '$Snapshot'."
}

# The next free names.
$names = [System.Collections.Generic.List[string]]::new()
$number = 1
while ($names.Count -lt $Count) {
    $candidate = "$Prefix$number"
    if ($candidate -notin $existing) {
        $names.Add($candidate)
    }
    $number++
}

# 1-3. Clone, memory, start.
$vms = foreach ($i in 0..($names.Count - 1)) {
    $name = $names[$i]
    $memory = if ($i -lt $MemoryMB.Count) { $MemoryMB[$i] } else { $MemoryMB[-1] }

    Write-Host "==> ${name}: cloning ($memory MB)" -ForegroundColor Cyan
    $folder = Join-Path -Path ([Environment]::GetFolderPath('UserProfile')) -ChildPath "VirtualBox VMs\$name"
    if (Test-Path -LiteralPath $folder) {
        throw "The folder '$folder' still exists (left over from a removed VM). Remove it first."
    }
    $null = Invoke-VBox -Argument 'clonevm', $Template, '--snapshot', $Snapshot, '--options', 'link', '--name', $name, '--register'
    $null = Invoke-VBox -Argument 'modifyvm', $name, '--memory', $memory

    # The MAC address as Windows shows it (AA-BB-CC-DD-EE-FF), to find the VM's IP later.
    $info = Invoke-VBox -Argument 'showvminfo', $name, '--machinereadable'
    $macLine = $info | Where-Object { $_ -match '^macaddress1="([0-9A-Fa-f]{12})"' } | Select-Object -First 1
    $null = $macLine -match '"([0-9A-Fa-f]{12})"'
    $mac = (($Matches[1].ToUpper()) -split '(..)' | Where-Object { $_ }) -join '-'

    $type = if ($Headless) { 'headless' } else { 'gui' }
    $null = Invoke-VBox -Argument 'startvm', $name, '--type', $type
    [pscustomobject]@{ Name = $name; MemoryMB = $memory; Mac = $mac; IP = $null; Snapshot = $false }
}

# 4-5. Find the IPs: a ping sweep fills the neighbour table, then look up each MAC address.
Write-Host "`n==> Looking for the IPs (up to $TimeoutSeconds s; the VMs boot first)" -ForegroundColor Cyan
$deadline = (Get-Date).AddSeconds($TimeoutSeconds)
Start-Sleep -Seconds 20
while ((Get-Date) -lt $deadline -and ($vms | Where-Object { -not $_.Snapshot })) {
    1..254 | ForEach-Object -ThrottleLimit 64 -Parallel {
        $null = Test-Connection -TargetName "$($using:Subnet).$_" -Count 1 -TimeoutSeconds 1 -Quiet -ErrorAction SilentlyContinue
    }
    $neighbors = Get-NetNeighbor -AddressFamily IPv4 -ErrorAction SilentlyContinue

    foreach ($vm in $vms | Where-Object { -not $_.Snapshot }) {
        if (-not $vm.IP) {
            $hit = $neighbors | Where-Object { $_.LinkLayerAddress -eq $vm.Mac -and $_.IPAddress -like "$Subnet.*" } |
                Select-Object -First 1
            if ($hit) {
                $vm.IP = $hit.IPAddress
                Write-Host "$($vm.Name): IP $($vm.IP)"
            }
        }
        # ssh answers = the first boot is done: snapshot "fresh".
        if ($vm.IP) {
            $tcp = [System.Net.Sockets.TcpClient]::new()
            try {
                $open = $tcp.ConnectAsync($vm.IP, 22).Wait(2000)
            }
            catch {
                $open = $false
            }
            finally {
                $tcp.Dispose()
            }
            if ($open) {
                Start-Sleep -Seconds 5
                $null = Invoke-VBox -Argument 'snapshot', $vm.Name, 'take', 'fresh'
                $vm.Snapshot = $true
                Write-Host "$($vm.Name): snapshot 'fresh' taken"
            }
        }
    }
    if ($vms | Where-Object { -not $_.Snapshot }) {
        Start-Sleep -Seconds 10
    }
}

if ($vms | Where-Object { -not $_.Snapshot }) {
    Write-Warning 'Not every VM was found: its IP is on its login screen. Take the snapshot "fresh" yourself (Snapshots > Take).'
}
$vms
