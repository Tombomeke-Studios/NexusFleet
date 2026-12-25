function Read-NexusKey {
    <#
    .SYNOPSIS
    Waits for one key and returns it.

    .DESCRIPTION
    The only place where NexusFleet reads a single key, so the tests can mock it and press the keys themselves (as
    Read-NexusAnswer is for whole answers). [Console]::ReadKey alone would block PowerShell, and Ctrl+C would only work
    after the next key. Looking first whether a key is ready (KeyAvailable), with a short pause in between, lets
    PowerShell stop at Ctrl+C at once.

    .EXAMPLE
    $key = Read-NexusKey
    if ($key.Key -eq 'Enter') { 'chosen' }
    #>
    [CmdletBinding()]
    [OutputType([System.ConsoleKeyInfo])]
    param()

    while (-not [System.Console]::KeyAvailable) {
        Start-Sleep -Milliseconds 20
    }
    # $true: do not show the key on the screen.
    [System.Console]::ReadKey($true)
}
