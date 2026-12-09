function Test-NexusInteractive {
    <#
    .SYNOPSIS
    Returns $true when someone can answer a question in this terminal.

    .DESCRIPTION
    Add-NexusNode may ask for the password of a fresh host (K24). In the NexusFleet runner behind the panel, in CI or
    in a script whose input comes from a file or a pipe, nobody can answer, and Read-Host would fail or wait. Then
    the cmdlet does not ask, and says what is missing instead. Interactive means: a user session, and input that is not
    redirected (Test-NexusInputRedirected). Any terminal counts: Windows Terminal, the VS Code PowerShell terminal (#227).

    .EXAMPLE
    if (Test-NexusInteractive) { $password = Read-NexusAnswer -Prompt 'Password' -AsSecureString }
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param()

    [System.Environment]::UserInteractive -and -not (Test-NexusInputRedirected)
}
