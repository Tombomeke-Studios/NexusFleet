function Invoke-NexusHostCommand {
    <#
    .SYNOPSIS
    Runs one shell command on one Linux host over native ssh and returns a NexusFleet.CommandResult.

    .DESCRIPTION
    The SSH transport (choice from experiment E1). ssh never waits for input: BatchMode=yes (no password
    prompts, except with -Password), a connect time-out, and stdin closed (-n) when nothing is sent. A new host key is accepted
    once (StrictHostKeyChecking=accept-new); a changed key is refused.

    A secret (for example the agent's INTERNAL_API_TOKEN) is sent on stdin as bytes, so it never appears on
    a command line or in the process list of the host. Each secret is one line ending in LF only (never the
    CR/LF PowerShell would add to a string), so the remote command reads them in order, e.g. with:
    IFS= read -r token. A secret with a line break in it is refused.

    The command is run by the remote shell as given: never build it from untrusted text.

    .PARAMETER HostName
    Host name, IPv4 or IPv6 address.

    .PARAMETER Port
    SSH port.

    .PARAMETER UserName
    The (sudo-capable) user to log in as.

    .PARAMETER Command
    The shell command to run on the host.

    .PARAMETER Secret
    Optional secrets to send on stdin, one line each, in this order.

    .PARAMETER KeyFile
    Optional private key file (otherwise ssh uses its defaults and the agent).

    .PARAMETER KnownHostsFile
    Optional known_hosts file (otherwise ~/.ssh/known_hosts).

    .PARAMETER ConnectTimeoutSeconds
    How long ssh waits for the connection.

    .PARAMETER Password
    Optional login password, only for preparing a host that does not know the key yet (Invoke-NexusHostBootstrap).
    ssh may then ask for a password (BatchMode=no, one attempt), and gets it through Invoke-NexusSshClient -AskPass,
    never on a command line. A key that already works is still tried first. Never use it from parallel runspaces.

    .PARAMETER ServerAliveIntervalSeconds
    Optional keepalive: every this many seconds without traffic, ssh asks the host whether it is still there.
    0 (the default) leaves it to ssh. Without a keepalive, a host that freezes while a command runs can keep the
    call waiting for a long time; with one, the call fails once ServerAliveCountMax checks go unanswered.

    .PARAMETER ServerAliveCountMax
    How many keepalive checks in a row may go unanswered before ssh gives up. Only used with
    ServerAliveIntervalSeconds.

    .PARAMETER JumpHostName
    Optional jump host (bastion) to reach a host on a private network through (Get-NexusSshProxyCommand). The login
    itself still goes to HostName, end to end. Because a private address such as 10.0.0.4 can exist in many
    networks, the host's key is then remembered under '<host>:<port>@<jump host>:<jump port>' (HostKeyAlias), so two
    networks never share a known_hosts entry.

    .PARAMETER JumpPort
    The jump host's SSH port.

    .PARAMETER JumpUserName
    The user on the jump host (often the same as UserName).

    .PARAMETER JumpKeyFile
    Optional private key for the jump host.

    .EXAMPLE
    Invoke-NexusHostCommand -HostName '10.0.0.5' -UserName 'fleet' -Command 'docker --version'

    .EXAMPLE
    Invoke-NexusHostCommand -HostName 'web01' -UserName 'fleet' -Command 'IFS= read -r t; echo ${#t}' -Secret $token

    .EXAMPLE
    Invoke-NexusHostCommand -HostName '10.0.0.4' -UserName 'azureuser' -Command 'uptime' -JumpHostName 'bastion.example.com' -JumpUserName 'azureuser'
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        # Letters, digits, dots and dashes, not starting with a dash (that would be an ssh option); or IPv6.
        # Import-NexusInventory checks addresses with the same pattern.
        [Parameter(Mandatory)]
        [ValidatePattern('^([A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?|[0-9A-Fa-f]*:[0-9A-Fa-f:]*)$')]
        [string]$HostName,

        [ValidateRange(1, 65535)]
        [int]$Port = 22,

        [Parameter(Mandatory)]
        [ValidatePattern('^[a-z_][a-z0-9_-]{0,31}$')]
        [string]$UserName,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Command,

        [securestring[]]$Secret,

        [ValidateNotNullOrEmpty()]
        [string]$KeyFile,

        [ValidateNotNullOrEmpty()]
        [string]$KnownHostsFile,

        [securestring]$Password,

        [ValidateRange(1, 300)]
        [int]$ConnectTimeoutSeconds = 10,

        [ValidateRange(0, 300)]
        [int]$ServerAliveIntervalSeconds = 0,

        [ValidateRange(1, 100)]
        [int]$ServerAliveCountMax = 4,

        [ValidatePattern('^([A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?|[0-9A-Fa-f]*:[0-9A-Fa-f:]*)$')]
        [string]$JumpHostName,

        [ValidateRange(1, 65535)]
        [int]$JumpPort = 22,

        [ValidatePattern('^[a-z_][a-z0-9_-]{0,31}$')]
        [string]$JumpUserName,

        [string]$JumpKeyFile
    )

    $sshArgs = [System.Collections.Generic.List[string]]::new()
    # BatchMode=yes: ssh never asks for anything. Only a password login (preparing a host) lets it ask, once, and
    # Invoke-NexusSshClient answers through SSH_ASKPASS.
    if ($Password) {
        $sshArgs.AddRange([string[]]@('-o', 'BatchMode=no', '-o', 'NumberOfPasswordPrompts=1'))
    }
    else {
        $sshArgs.AddRange([string[]]@('-o', 'BatchMode=yes'))
    }
    $sshArgs.AddRange([string[]]@(
            '-o', "ConnectTimeout=$ConnectTimeoutSeconds",
            '-o', 'StrictHostKeyChecking=accept-new',
            '-o', 'LogLevel=INFO',
            '-p', "$Port"))
    if ($KeyFile) { $sshArgs.AddRange([string[]]@('-i', $KeyFile)) }
    # With a password: only this key before the password, or many keys in an ssh agent use up the host's MaxAuthTries
    # ("Too many authentication failures") before the password is tried.
    if ($Password -and $KeyFile) { $sshArgs.AddRange([string[]]@('-o', 'IdentitiesOnly=yes')) }
    if ($KnownHostsFile) { $sshArgs.AddRange([string[]]@('-o', "UserKnownHostsFile=$KnownHostsFile")) }
    if ($ServerAliveIntervalSeconds -gt 0) {
        $sshArgs.AddRange([string[]]@(
                '-o', "ServerAliveInterval=$ServerAliveIntervalSeconds",
                '-o', "ServerAliveCountMax=$ServerAliveCountMax"))
    }
    if ($JumpHostName) {
        $proxy = @{
            SshPath               = Get-NexusSshPath
            HostName              = $JumpHostName
            Port                  = $JumpPort
            UserName              = if ($JumpUserName) { $JumpUserName } else { $UserName }
            ConnectTimeoutSeconds = $ConnectTimeoutSeconds
        }
        if ($JumpKeyFile) { $proxy.KeyFile = $JumpKeyFile }
        if ($KnownHostsFile) { $proxy.KnownHostsFile = $KnownHostsFile }
        $sshArgs.AddRange([string[]]@(
                '-o', "ProxyCommand=$(Get-NexusSshProxyCommand @proxy)",
                '-o', "HostKeyAlias=${HostName}:$Port@${JumpHostName}:$JumpPort"))
    }
    if (-not $Secret) { $sshArgs.Add('-n') }
    $sshArgs.Add("$UserName@$HostName")
    $sshArgs.Add($Command)

    $inputBytes = $null
    if ($Secret) {
        $lines = foreach ($item in $Secret) {
            $plain = [System.Net.NetworkCredential]::new('', $item).Password
            if ($plain -match '[\r\n]') {
                throw 'A secret for Invoke-NexusHostCommand contains a line break; it would arrive as two lines.'
            }
            "$plain`n"
        }
        # Bytes, not a string: a string piped to a native command gets CR/LF appended on Windows (E1).
        $inputBytes = [System.Text.Encoding]::UTF8.GetBytes(-join $lines)
    }

    $raw = if ($Password) {
        Invoke-NexusSshClient -ArgumentList $sshArgs -InputBytes $inputBytes -AskPass $Password
    }
    else {
        Invoke-NexusSshClient -ArgumentList $sshArgs -InputBytes $inputBytes
    }
    if ($inputBytes) {
        [array]::Clear($inputBytes, 0, $inputBytes.Length)   # do not leave the secret in memory longer than needed
    }

    # stderr lines are ErrorRecord objects, stdout lines are strings.
    $stdOut = @($raw.Output | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] } | ForEach-Object { "$_" })
    # LogLevel=INFO, not ERROR: Windows' own OpenSSH (9.5) reports a refused or failed connection only at INFO,
    # so ERROR left the reason empty. The one INFO line that is not a problem, the notice that a new host key was
    # added to known_hosts (accept-new), is dropped here.
    $stdErr = @($raw.Output | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] } | ForEach-Object { "$_" } |
            Where-Object { $_ -notlike 'Warning: Permanently added *' })
    if ($raw.ExitCode -eq 255 -and $stdErr.Count -eq 0) {
        $stdErr = @('ssh exited with 255 without giving a reason')
    }

    ConvertTo-NexusCommandResult -HostName $HostName -ExitCode $raw.ExitCode -StdOut $stdOut -StdErr $stdErr
}
