function Format-NexusMenu {
    <#
    .SYNOPSIS
    Makes the text lines of a menu: the title, the items that fit, and the keys.

    .DESCRIPTION
    Only makes text, it draws nothing: so the tests can check every line. The current item has a > in front of it and is
    shown inverted; a marked item has [x]. An item with Bad = $true has its detail in red. The meaning never depends on
    the colour alone, and with the environment variable NO_COLOR there is no colour (https://no-color.org).

    When there are more items than lines, the part around the current item is shown, with "4-12 of 50" below it. Every
    line is cut to the width of the terminal, because a line that wraps would break the drawing.

    .PARAMETER Title
    The lines above the items.

    .PARAMETER Item
    The items, each a hashtable: Label (text), and optionally Detail (text next to it) and Bad ($true: a problem).

    .PARAMETER Index
    The number of the current item, from 0.

    .PARAMETER Marked
    The numbers of the marked items; only with -Multiple.

    .PARAMETER Multiple
    Show a box in front of every item.

    .PARAMETER Help
    The last line: which keys do what.

    .PARAMETER Width
    The width of the terminal.

    .PARAMETER Height
    The height of the terminal.

    .EXAMPLE
    Format-NexusMenu -Title 'Continue?' -Item @{ Label = 'yes' }, @{ Label = 'no' } -Index 0 -Width 80 -Height 24
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string[]]$Title,

        [Parameter(Mandatory)]
        [hashtable[]]$Item,

        [int]$Index = 0,

        [int[]]$Marked = @(),

        [switch]$Multiple,

        [string]$Help,

        [Parameter(Mandatory)]
        [int]$Width,

        [Parameter(Mandatory)]
        [int]$Height
    )

    $color = -not $env:NO_COLOR
    # One column stays free: some terminals wrap when the last column is written.
    $room = [math]::Max(10, $Width - 1)
    $cut = { param([string]$Text) if ($Text.Length -gt $room) { $Text.Substring(0, $room - 3) + '...' } else { $Text } }

    foreach ($line in $Title) {
        & $cut $line
    }

    # The items that fit: the title, an empty line, the counter, the keys and the cursor's own line also need room.
    $rows = [math]::Max(1, [math]::Min($Item.Count, $Height - $Title.Count - 4))
    # The current item in the middle, but never past the first or the last item.
    $first = [math]::Max(0, [math]::Min($Index - [math]::Floor($rows / 2), $Item.Count - $rows))
    $last = $first + $rows - 1
    $labelWidth = ($Item | ForEach-Object { "$($_.Label)".Length } | Measure-Object -Maximum).Maximum

    foreach ($number in $first..$last) {
        $entry = $Item[$number]
        $cursor = if ($number -eq $Index) { '> ' } else { '  ' }
        $box = if (-not $Multiple) { '' } elseif ($number -in $Marked) { '[x] ' } else { '[ ] ' }
        $detail = if ($entry.Detail) { "  $($entry.Detail)" } else { '' }
        $line = & $cut "$cursor$box$("$($entry.Label)".PadRight($labelWidth))$detail".TrimEnd()

        # Colour goes on after the cut, so a colour code is never cut in two.
        if ($color -and $number -eq $Index) {
            $line = "$($PSStyle.Reverse)$line$($PSStyle.Reset)"
        }
        elseif ($color -and $entry.Bad) {
            $line = "$($PSStyle.Foreground.BrightRed)$line$($PSStyle.Reset)"
        }
        $line
    }

    if ($rows -lt $Item.Count) {
        "  $($first + 1)-$($last + 1) of $($Item.Count)"
    }
    if ($Help) {
        ''
        & $cut $Help
    }
}
