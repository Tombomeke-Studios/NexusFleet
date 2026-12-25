function Format-NexusProgress {
    <#
    .SYNOPSIS
    Makes the text of the live progress board: one bar for everything, and one line per host.

    .DESCRIPTION
    Only makes text, it draws nothing: so the tests can check every line. A bar shows finished steps, never an estimate: it
    stands still during a long step (an image that is downloaded), while the time next to it goes on.

    The bar at the top is the average of the hosts. A host that is done or failed counts as finished, because nothing more
    happens there. When not every host fits, those that are busy come first, then the failed, the waiting and the done.

    .PARAMETER Activity
    What is being done, for example 'NexusFleet install'.

    .PARAMETER Entry
    The hosts, as Write-NexusProgress notes them.

    .PARAMETER Started
    When the whole work started (UTC).

    .PARAMETER Now
    The current time (UTC); a parameter, so the tests can choose it.

    .PARAMETER Width
    The width of the terminal.

    .PARAMETER Height
    The height of the terminal.

    .EXAMPLE
    Format-NexusProgress -Activity 'NexusFleet install' -Entry @($run.Progress.Values) -Started $started -Width 80 -Height 24
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$Activity,

        [Parameter(Mandatory)]
        [object[]]$Entry,

        [Parameter(Mandatory)]
        [datetime]$Started,

        [datetime]$Now = [datetime]::UtcNow,

        [Parameter(Mandatory)]
        [int]$Width,

        [Parameter(Mandatory)]
        [int]$Height
    )

    $color = -not $env:NO_COLOR
    $room = [math]::Max(10, $Width - 1)
    $cut = { param([string]$Text) if ($Text.Length -gt $room) { $Text.Substring(0, $room - 3) + '...' } else { $Text } }
    $bar = {
        param([double]$Part, [int]$Size, [char]$Mark = '#')
        $full = [int][math]::Floor($Part * $Size)
        '[' + ([string]$Mark * $full) + ('-' * ($Size - $full)) + ']'
    }
    $time = { param([timespan]$Span) '{0}:{1:d2}' -f [int][math]::Floor($Span.TotalMinutes), $Span.Seconds }
    # How far a host is, from 0 to 1.
    $part = {
        param($Item)
        if ($Item.State -in 'Done', 'Failed') { 1 } elseif ($Item.Total -gt 0) { $Item.Done / $Item.Total } else { 0 }
    }

    $finished = @($Entry | Where-Object State -In 'Done', 'Failed').Count
    $failed = @($Entry | Where-Object State -EQ 'Failed').Count
    $average = ($Entry | ForEach-Object { & $part $_ } | Measure-Object -Average).Average
    $summary = "$finished of $($Entry.Count) done"
    if ($failed -gt 0) { $summary += ", $failed failed" }

    & $cut "$Activity  $summary  $(& $time ($Now - $Started))"
    & $cut "$(& $bar $average 40) $([math]::Floor(100 * $average))%"
    ''

    # The lines that fit: the three above, "and more", and the cursor's own line also need room.
    $rows = [math]::Max(1, $Height - 5)
    $shown = $Entry
    if ($Entry.Count -gt $rows) {
        $order = @{ Busy = 0; Failed = 1; Waiting = 2; Done = 3 }
        $shown = @($Entry | Sort-Object -Stable -Property { $order[$_.State] } | Select-Object -First $rows)
    }
    $nameWidth = ($shown | ForEach-Object { $_.Host.Length } | Measure-Object -Maximum).Maximum

    foreach ($item in $shown) {
        $text = switch ($item.State) {
            'Waiting' { 'waiting' }
            'Done' { 'done' }
            'Failed' { "FAILED  $($item.Step)" }
            'Busy' { if ($item.Total -gt 0) { "$($item.Done + 1)/$($item.Total) $($item.Step)" } else { $item.Step } }
        }
        $spent = ''
        if ($item.Started) {
            $until = if ($item.Ended) { $item.Ended } else { $Now }
            $spent = & $time ($until - $item.Started)
        }
        # A failed host gets x, so a full bar never looks like a success.
        $mark = if ($item.State -eq 'Failed') { 'x' } else { '#' }
        $line = & $cut "  $($item.Host.PadRight($nameWidth))  $(& $bar (& $part $item) 20 $mark)  $($spent.PadLeft(5))  $text"
        if ($color -and $item.State -eq 'Failed') {
            $line = "$($PSStyle.Foreground.BrightRed)$line$($PSStyle.Reset)"
        }
        elseif ($color -and $item.State -eq 'Done') {
            $line = "$($PSStyle.Foreground.BrightGreen)$line$($PSStyle.Reset)"
        }
        $line
    }
    if ($shown.Count -lt $Entry.Count) {
        "  and $($Entry.Count - $shown.Count) more"
    }
}
