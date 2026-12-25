function Write-NexusScreen {
    <#
    .SYNOPSIS
    Draws the lines of a menu over the previous drawing.

    .DESCRIPTION
    The only place that sends escape codes to move the cursor; Format-NexusMenu makes the text. The codes used:

      ESC[<n>A    cursor n lines up             ESC[H       cursor to the top left
      ESC[K       clear the rest of the line    ESC[J       clear everything below
      ESC[?25l/h  hide or show the cursor       ESC[?1049h/l  open or close the second screen of the terminal

    A full-screen menu uses the terminal's second screen: closing it brings back everything that stood there before.
    Lines are overwritten, not cleared first, so the menu does not flicker.

    .PARAMETER Line
    The lines to draw. An empty list only clears the previous drawing.

    .PARAMETER Previous
    How many lines the previous drawing had (not used with -FullScreen).

    .PARAMETER FullScreen
    Draw from the top of the second screen instead of below the text that is there.

    .PARAMETER Open
    Start drawing: hide the cursor and, with -FullScreen, open the second screen.

    .PARAMETER Close
    Stop drawing: show the cursor again and, with -FullScreen, go back to the first screen.

    .EXAMPLE
    Write-NexusScreen -Line 'Pick one', '> yes', '  no' -Previous 3
    #>
    [CmdletBinding()]
    param(
        [AllowEmptyCollection()]
        [AllowEmptyString()]
        [string[]]$Line = @(),

        [int]$Previous = 0,

        [switch]$FullScreen,

        [switch]$Open,

        [switch]$Close
    )

    $esc = [char]27
    if ($Open) {
        $Host.UI.Write("${esc}[?25l$(if ($FullScreen) { "${esc}[?1049h" })")
        return
    }
    if ($Close) {
        $Host.UI.Write("$(if ($FullScreen) { "${esc}[?1049l" })${esc}[?25h")
        return
    }

    $start = if ($FullScreen) { "${esc}[H" } elseif ($Previous -gt 0) { "${esc}[${Previous}A" } else { '' }
    $text = foreach ($item in $Line) { "$item${esc}[K$([System.Environment]::NewLine)" }
    $Host.UI.Write("$start$(-join $text)${esc}[J")
}
