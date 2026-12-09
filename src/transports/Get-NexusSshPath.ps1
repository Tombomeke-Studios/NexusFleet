function Get-NexusSshPath {
    <#
    .SYNOPSIS
    Returns the full path of the ssh program that NexusFleet runs.

    .DESCRIPTION
    Invoke-NexusSshClient starts ssh by name. A jump host's ProxyCommand (Get-NexusSshProxyCommand) starts a second
    ssh, and that one needs the full path: on Windows, OpenSSH cannot find "ssh" by name for a ProxyCommand. This
    returns the same program, so both connections use the same ssh.

    .EXAMPLE
    Get-NexusSshPath

    Returns e.g. /usr/bin/ssh, or C:\Windows\System32\OpenSSH\ssh.exe.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()

    $command = Get-Command -Name 'ssh' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $command) {
        throw 'The ssh client was not found. Install OpenSSH (Windows: Settings > System > Optional features > OpenSSH Client).'
    }
    $command.Source
}
