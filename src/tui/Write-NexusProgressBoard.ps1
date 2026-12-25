function Write-NexusProgressBoard {
    <#
    .SYNOPSIS
    Draws the live progress board, or takes it off the screen.

    .DESCRIPTION
    Reads what the hosts noted (Write-NexusProgress), makes the text (Format-NexusProgress) and draws it over the previous
    drawing (Write-NexusScreen). When nothing changed since then, nothing is drawn.

    .PARAMETER Board
    The board Invoke-NexusHostLoop made: a hashtable with Activity, Names (the hosts, in order), Context (the run),
    Started, and what was drawn last (Lines). This function keeps Lines up to date.

    .PARAMETER Clear
    Take the board off the screen, for example to let a warning through.

    .EXAMPLE
    Write-NexusProgressBoard -Board $board
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [hashtable]$Board,

        [switch]$Clear
    )

    $lines = @()
    if (-not $Clear) {
        $size = Get-NexusScreenSize
        $entries = @(foreach ($name in $Board.Names) { $Board.Context.Progress[$name] })
        $lines = @(Format-NexusProgress -Activity $Board.Activity -Entry $entries -Started $Board.Started -Width $size.Width -Height $size.Height)
    }
    if (($lines -join "`n") -ne ($Board.Lines -join "`n")) {
        Write-NexusScreen -Line $lines -Previous $Board.Lines.Count
        $Board.Lines = $lines
    }
}
