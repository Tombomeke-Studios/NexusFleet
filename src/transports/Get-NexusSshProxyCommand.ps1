function Get-NexusSshProxyCommand {
    <#
    .SYNOPSIS
    Builds the ssh ProxyCommand that reaches a host through a jump host (bastion).

    .DESCRIPTION
    A host with only a private address (an Azure VM without a public IP, a server in another datacenter) is reached
    through a jump host: one machine with SSH open that passes the connection on. OpenSSH does this itself: the
    ProxyCommand is a second ssh to the jump host with -W, which forwards one TCP connection to the host and port of
    the real login. The real login (keys, host key, the command) still goes end to end to the host itself; the jump
    host only passes bytes and never sees a secret.

    Why a ProxyCommand and not ssh -J: ssh -J starts the second ssh with none of our options, so it could wait for a
    "yes" to a new host key or for a password (no BatchMode), and it would not get the key file. Here the second
    ssh gets the same rules as every NexusFleet call: BatchMode, a connect time-out, accept-new, the key file and the
    known_hosts file.

    The ssh program is named by its full path, and every path is put in double quotes when it needs them, so a key
    in "C:\Users\Tom Dekoning\.ssh" works on Windows as well as on Linux. A path with a double quote, $ or backtick
    is refused: the command is run by a shell on Linux and macOS. A % in a path is doubled (ssh reads %h and %p).

    .PARAMETER SshPath
    The full path of the ssh program (Get-NexusSshPath).

    .PARAMETER HostName
    The jump host's name or address.

    .PARAMETER Port
    The jump host's SSH port.

    .PARAMETER UserName
    The user on the jump host.

    .PARAMETER KeyFile
    Optional private key for the jump host.

    .PARAMETER KnownHostsFile
    Optional known_hosts file, the same one the real login uses.

    .PARAMETER ConnectTimeoutSeconds
    How long the jump's ssh waits for its connection.

    .EXAMPLE
    Get-NexusSshProxyCommand -SshPath '/usr/bin/ssh' -HostName 'bastion.example.com' -Port 22 -UserName 'azureuser' -ConnectTimeoutSeconds 10

    Returns: /usr/bin/ssh -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new -o LogLevel=INFO -p 22 -W "[%h]:%p" azureuser@bastion.example.com
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$SshPath,

        # The same rules as the host name of Invoke-NexusHostCommand: never starts with a dash.
        [Parameter(Mandatory)]
        [ValidatePattern('^([A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?|[0-9A-Fa-f]*:[0-9A-Fa-f:]*)$')]
        [string]$HostName,

        [ValidateRange(1, 65535)]
        [int]$Port = 22,

        [Parameter(Mandatory)]
        [ValidatePattern('^[a-z_][a-z0-9_-]{0,31}$')]
        [string]$UserName,

        [string]$KeyFile,

        [string]$KnownHostsFile,

        [ValidateRange(1, 300)]
        [int]$ConnectTimeoutSeconds = 10
    )

    # One argument of the ProxyCommand, safe for sh (Linux, macOS) and for Windows' command line.
    $quote = {
        param([string]$Text, [string]$What)
        if ($Text -match '["$`\r\n]') {
            throw "The $What '$Text' contains a double quote, `$, backtick or line break; it cannot be used with a jump host. Move the file to a simpler path."
        }
        $Text = $Text.Replace('%', '%%')
        if ($Text -match '^[A-Za-z0-9_@+=:,./-]+$') { $Text } else { '"' + $Text + '"' }
    }

    $parts = [System.Collections.Generic.List[string]]::new()
    $parts.Add((& $quote $SshPath 'path of ssh'))
    $parts.AddRange([string[]]@(
            '-o', 'BatchMode=yes',
            '-o', "ConnectTimeout=$ConnectTimeoutSeconds",
            '-o', 'StrictHostKeyChecking=accept-new',
            '-o', 'LogLevel=INFO',
            '-p', "$Port"))
    if ($KeyFile) { $parts.AddRange([string[]]@('-i', (& $quote $KeyFile 'key file'))) }
    if ($KnownHostsFile) { $parts.AddRange([string[]]@('-o', (& $quote "UserKnownHostsFile=$KnownHostsFile" 'known_hosts file'))) }
    # %h and %p are the real host and port, filled in by ssh. Brackets keep an IPv6 address in one piece; the double
    # quotes keep the brackets away from the shell.
    $parts.AddRange([string[]]@('-W', '"[%h]:%p"', "$UserName@$HostName"))
    $parts -join ' '
}
