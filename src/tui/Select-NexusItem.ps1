function Select-NexusItem {
    <#
    .SYNOPSIS
    Shows a menu and returns the value of the item (or items) the user chose.

    .DESCRIPTION
    One loop: draw the menu, wait for a key, change what is current or marked, draw again. The keys:

      Up, Down, PageUp, PageDown, Home, End   move
      typing the start of a name              jump to it ("no" jumps to node-web01)
      Space, Ctrl+A                           mark one, mark all or none (only with -Multiple)
      Enter                                   choose; with -Multiple the marked items, or else the current one
      Esc                                     back, without choosing (not with -Required)
      F5                                      only with -Refresh: returns '(refresh)', so the caller reads the list again

    Without -FullScreen the menu is drawn below the text that is there, and disappears after the choice.

    .PARAMETER Title
    The lines above the items.

    .PARAMETER Item
    The items, each a hashtable: Label, Value (what is returned; without it the Label), and optionally Detail and Bad
    (see Format-NexusMenu).

    .PARAMETER Default
    The Value of the item to start on. Without it, the first.

    .PARAMETER Multiple
    Several items can be marked.

    .PARAMETER Required
    Esc does nothing: a choice must be made.

    .PARAMETER Refresh
    F5 is allowed. The menu cannot read the list again itself: it returns the text (refresh), which no machine can be called, and the caller does it.

    .PARAMETER FullScreen
    Use the whole terminal, and bring back what was there afterwards.

    .EXAMPLE
    Select-NexusItem -Title 'Continue?' -Item @{ Label = 'yes' }, @{ Label = 'no' } -Default 'no'

    .OUTPUTS
    The Value of every chosen item; nothing after Esc.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string[]]$Title,

        [Parameter(Mandatory)]
        [hashtable[]]$Item,

        [object]$Default,

        [switch]$Multiple,

        [switch]$Required,

        [switch]$Refresh,

        [switch]$FullScreen
    )

    $values = @(foreach ($entry in $Item) { if ($entry.ContainsKey('Value')) { $entry.Value } else { $entry.Label } })
    # IndexOf gives -1 when there is no default, or it is not in the list: then the first item.
    $index = [math]::Max(0, [array]::IndexOf($values, $Default))
    $marked = [System.Collections.Generic.HashSet[int]]::new()
    $typed = ''
    $drawn = 0

    $help = 'Up/Down: move   Enter: choose'
    if ($Multiple) { $help += '   Space: mark   Ctrl+A: all' }
    if ($Refresh) { $help += '   F5: refresh' }
    if (-not $Required) { $help += '   Esc: back' }

    Write-NexusScreen -Open -FullScreen:$FullScreen
    try {
        while ($true) {
            $size = Get-NexusScreenSize
            $lines = @(Format-NexusMenu -Title $Title -Item $Item -Index $index -Marked @($marked) -Multiple:$Multiple -Help $help -Width $size.Width -Height $size.Height)
            Write-NexusScreen -Line $lines -Previous $drawn -FullScreen:$FullScreen
            $drawn = $lines.Count
            $page = [math]::Max(1, $size.Height - $Title.Count - 5)

            $key = Read-NexusKey
            $isText = $false
            switch ($key.Key) {
                'UpArrow' { $index-- }
                'DownArrow' { $index++ }
                'PageUp' { $index -= $page }
                'PageDown' { $index += $page }
                'Home' { $index = 0 }
                'End' { $index = $Item.Count - 1 }
                'F5' { if ($Refresh) { return '(refresh)' } }
                'Escape' { if (-not $Required) { return } }
                'Enter' {
                    if ($marked.Count -eq 0) { return $values[$index] }
                    return $values[@($marked | Sort-Object)]
                }
                default { $isText = $true }
            }

            if ($isText -and $Multiple -and $key.Key -eq 'Spacebar') {
                # Add gives $false when the item was marked already: then the mark goes away.
                if (-not $marked.Add($index)) { $null = $marked.Remove($index) }
                $index++
            }
            elseif ($isText -and $Multiple -and $key.Key -eq 'A' -and $key.Modifiers -eq 'Control') {
                if ($marked.Count -eq $Item.Count) { $marked.Clear() } else { $marked.UnionWith([int[]](0..($Item.Count - 1))) }
            }
            elseif ($isText -and -not [char]::IsControl($key.KeyChar)) {
                # Typing: what was typed so far plus this letter, or else this letter as a new start.
                foreach ($start in "$typed$($key.KeyChar)", "$($key.KeyChar)") {
                    $found = 0..($Item.Count - 1) | Where-Object { "$($Item[$_].Label)".StartsWith($start, [System.StringComparison]::OrdinalIgnoreCase) }
                    if ($null -ne $found) {
                        $index = @($found)[0]
                        $typed = $start
                        break
                    }
                }
            }
            if (-not $isText) { $typed = '' }

            # Never past the first or the last item.
            $index = [math]::Max(0, [math]::Min($index, $Item.Count - 1))
        }
    }
    finally {
        # Also after Ctrl+C: the menu goes away and the cursor comes back.
        if (-not $FullScreen) { Write-NexusScreen -Previous $drawn }
        Write-NexusScreen -Close -FullScreen:$FullScreen
    }
}
