function Test-NexusSetupRequirement {
    <#
    .SYNOPSIS
    Checks what this computer needs before NexusFleet can set up nodes: PowerShell 7.6 or later and an ssh client.

    .DESCRIPTION
    Returns one object per requirement: Name, Passed, Detail (what was found) and Fix (what to do when it is missing,
    for this operating system). Start-NexusFleetSetup shows them as its first step and stops when one is missing.

    .PARAMETER PowerShellVersion
    The PowerShell version to check. Default: this session's (major.minor). A parameter, so the tests can check an
    old version.

    .PARAMETER SshCommand
    The name of the ssh client. Default: ssh. A parameter, so the tests can check a missing one.

    .PARAMETER OnWindows
    Whether this machine runs Windows, for the Fix sentence. Default: $IsWindows.

    .EXAMPLE
    Test-NexusSetupRequirement | Where-Object { -not $_.Passed }
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [version]$PowerShellVersion = [version]::new($PSVersionTable.PSVersion.Major, $PSVersionTable.PSVersion.Minor),

        [ValidateNotNullOrEmpty()]
        [string]$SshCommand = 'ssh',

        [bool]$OnWindows = $IsWindows
    )

    $minimum = [version]'7.6'
    [pscustomobject]@{
        Name   = 'PowerShell'
        Passed = $PowerShellVersion -ge $minimum
        Detail = "PowerShell $PowerShellVersion (needed: $minimum or later)"
        Fix    = 'Fix: install PowerShell 7.6 or later (https://aka.ms/powershell) and run NexusFleet in pwsh, in Windows Terminal on Windows.'
    }

    $ssh = Get-Command -Name $SshCommand -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    $sshFix = if ($OnWindows) {
        'Fix: install the OpenSSH client: Settings, System, Optional features, OpenSSH Client; or as administrator: Add-WindowsCapability -Online -Name OpenSSH.Client~~~~0.0.1.0'
    }
    else {
        'Fix: install the OpenSSH client, e.g. sudo apt install openssh-client on Ubuntu or Debian (macOS has it already).'
    }
    [pscustomobject]@{
        Name   = 'ssh client'
        Passed = [bool]$ssh
        Detail = if ($ssh) { "ssh found: $($ssh.Source)" } else { 'no ssh client found; NexusFleet reaches every machine over ssh' }
        Fix    = $sshFix
    }
}
