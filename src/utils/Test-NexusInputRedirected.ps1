function Test-NexusInputRedirected {
    <#
    .SYNOPSIS
    Returns $true when PowerShell's input comes from a pipe or a file instead of a terminal.

    .DESCRIPTION
    Read-NexusAnswer needs to know: with redirected input Read-Host -AsSecureString ends PowerShell at once, and the end
    of the input makes Read-Host return $null. A function of its own, so the tests can mock it.

    .EXAMPLE
    if (Test-NexusInputRedirected) { 'reading answers from a pipe or a file' }
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param()

    [System.Console]::IsInputRedirected
}
