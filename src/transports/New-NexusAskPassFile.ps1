function New-NexusAskPassFile {
    <#
    .SYNOPSIS
    Writes the small program ssh runs to get a password, and returns its path.

    .DESCRIPTION
    ssh never reads a password from stdin: it asks on the terminal, or runs the program named in SSH_ASKPASS and
    reads the password from that program's output. NexusFleet uses the second way for a password login
    (Invoke-NexusSshClient -AskPass), so the password is typed once in PowerShell and is never put on a command line.

    The program holds no password itself: it prints the environment variable NEXUSFLEET_SSH_PASSWORD, which
    Invoke-NexusSshClient sets only while ssh runs. On Linux and macOS it is a sh script with mode 700; on Windows a
    .cmd file that starts this PowerShell to print the variable (cmd itself would mangle characters such as & and %).
    The file gets a random name in the temporary folder; the caller removes it.

    .PARAMETER Folder
    Where to write the file. Default: the temporary folder.

    .EXAMPLE
    $askPass = New-NexusAskPassFile

    Returns e.g. /tmp/nexusfleet-askpass-x2k4.sh.
    #>
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Writes a temporary helper file for one ssh call, not the user''s system; it only runs where a host is really prepared, never under -WhatIf.')]
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [ValidateNotNullOrEmpty()]
        [string]$Folder = [System.IO.Path]::GetTempPath()
    )

    $name = 'nexusfleet-askpass-' + [System.IO.Path]::GetFileNameWithoutExtension([System.IO.Path]::GetRandomFileName())
    if ($IsWindows) {
        $path = Join-Path -Path $Folder -ChildPath "$name.cmd"
        # The PowerShell that runs NexusFleet, by its full path: pwsh need not be on the PATH.
        $pwsh = (Get-Process -Id $PID).Path
        $content = "@`"$pwsh`" -NoProfile -NonInteractive -Command `"[Console]::Out.Write(`$env:NEXUSFLEET_SSH_PASSWORD)`"`r`n"
        [System.IO.File]::WriteAllText($path, $content)
    }
    else {
        $path = Join-Path -Path $Folder -ChildPath "$name.sh"
        $content = "#!/bin/sh`nprintf '%s\n' `"`$NEXUSFLEET_SSH_PASSWORD`"`n"
        [System.IO.File]::WriteAllText($path, $content)
        # Only this user may read or run it (ssh refuses nothing here, but no one else needs it).
        [System.IO.File]::SetUnixFileMode($path, [System.IO.UnixFileMode]'UserRead, UserWrite, UserExecute')
    }
    $path
}
