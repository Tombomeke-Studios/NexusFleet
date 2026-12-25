function Test-NexusScreen {
    <#
    .SYNOPSIS
    Returns $true when this terminal can show NexusFleet's menus.

    .DESCRIPTION
    A menu needs a person at the keyboard (Test-NexusInteractive), output that goes to a terminal and not to a file or a
    pipe, and a terminal that understands cursor movements (TERM=dumb does not). In CI, in the runner behind the panel
    and in a script this is $false, and Read-NexusAnswer asks its question as plain text.

    .EXAMPLE
    if (Test-NexusScreen) { Select-NexusItem -Title 'Pick one' -Item $items }
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param()

    (Test-NexusInteractive) -and -not [System.Console]::IsOutputRedirected -and $env:TERM -ne 'dumb'
}
