function Invoke-NexusSshClient {
    <#
    .SYNOPSIS
    Starts the native ssh client with the given arguments and optional stdin bytes; returns its raw output.

    .DESCRIPTION
    The smallest possible wrapper around the ssh program, so that Invoke-NexusHostCommand can be unit
    tested: Pester cannot see what is piped into a mocked external program, but it can see the
    -InputBytes parameter of this function. This wrapper itself is covered by the integration test
    against the lab container (tests/transports/Invoke-NexusHostCommand.Integration.Tests.ps1).

    .PARAMETER ArgumentList
    The arguments for ssh.

    .PARAMETER InputBytes
    Optional bytes to send on ssh's stdin.

    .PARAMETER AskPass
    Optional login password, for a host that does not know the key yet (Invoke-NexusHostBootstrap). ssh gets it from
    a small program (New-NexusAskPassFile, SSH_ASKPASS with SSH_ASKPASS_REQUIRE=force, OpenSSH 8.4 or newer) that
    prints the environment variable NEXUSFLEET_SSH_PASSWORD. The variables are set only while ssh runs and are then
    put back as they were; the program is removed. Environment variables belong to the whole PowerShell process, so
    never use AskPass from parallel runspaces: NexusFleet prepares hosts one after the other.

    .EXAMPLE
    Invoke-NexusSshClient -ArgumentList '-o', 'BatchMode=yes', 'fleet@web01', 'uname -a'
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [string[]]$ArgumentList,

        [byte[]]$InputBytes,

        [securestring]$AskPass
    )

    # ssh's error output must be collected, never stop this function (callers may use ErrorAction Stop).
    $ErrorActionPreference = 'Continue'

    $names = 'SSH_ASKPASS', 'SSH_ASKPASS_REQUIRE', 'NEXUSFLEET_SSH_PASSWORD'
    $saved = @{}
    $askPassFile = $null
    if ($AskPass) {
        foreach ($name in $names) {
            $saved[$name] = [System.Environment]::GetEnvironmentVariable($name)
        }
        $askPassFile = New-NexusAskPassFile
        [System.Environment]::SetEnvironmentVariable('SSH_ASKPASS', $askPassFile)
        [System.Environment]::SetEnvironmentVariable('SSH_ASKPASS_REQUIRE', 'force')
        [System.Environment]::SetEnvironmentVariable('NEXUSFLEET_SSH_PASSWORD', [System.Net.NetworkCredential]::new('', $AskPass).Password)
    }

    try {
        # 2>&1: stderr lines come back as ErrorRecord objects between the stdout strings.
        if ($InputBytes) {
            $output = $InputBytes | & ssh @ArgumentList 2>&1
        }
        else {
            $output = & ssh @ArgumentList 2>&1
        }
        $exitCode = $LASTEXITCODE
    }
    finally {
        if ($AskPass) {
            foreach ($name in $names) {
                [System.Environment]::SetEnvironmentVariable($name, $saved[$name])
            }
            Remove-Item -LiteralPath $askPassFile -Force -ErrorAction SilentlyContinue
        }
    }

    [pscustomobject]@{
        Output   = @($output)
        ExitCode = $exitCode
    }
}
