function Read-NexusInputLine {
    <#
    .SYNOPSIS
    Reads one line of redirected input, without showing it; $null at the end of the input.

    .DESCRIPTION
    For a secret asked while the input comes from a pipe or a file (Read-NexusAnswer). Read-Host would end PowerShell
    with -AsSecureString, and without it PowerShell shows the line it read, so a token would land in the output (a CI
    log). [Console]::In.ReadLine() shows nothing. A function of its own, so the tests can mock it.

    .EXAMPLE
    $line = Read-NexusInputLine
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()

    [System.Console]::In.ReadLine()
}
