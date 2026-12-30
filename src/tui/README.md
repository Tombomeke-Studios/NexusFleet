# src/tui — the menus in the terminal

What `Show-NexusFleet` and every choice of `Read-NexusAnswer` are drawn with. No external library (K47). None is exported.

| File | What it does |
|---|---|
| `Test-NexusScreen.ps1` | Can this terminal show a menu? A person, output not redirected, `TERM` not `dumb` |
| `Read-NexusKey.ps1` | Waits for one key; the only caller of `[Console]::ReadKey`, the seam the tests mock |
| `Get-NexusScreenSize.ps1` | The size of the window, asked again for every drawing |
| `Format-NexusMenu.ps1` | Makes the text of a menu; draws nothing, so every line can be tested |
| `Format-NexusLine.ps1` | Any text as exactly one line that fits: `Write-NexusScreen` counts lines |
| `Write-NexusScreen.ps1` | Draws lines over the previous ones; the only place with cursor escape codes |
| `Select-NexusItem.ps1` | The loop: draw, wait for a key, move or mark, until Enter or Esc |
| `Invoke-NexusScreenAction.ps1` | Runs one action: shows the command, the plan, asks, shows the result or the error |
| `Format-NexusProgress.ps1` | Makes the text of the live progress board; draws nothing |
| `Write-NexusProgressBoard.ps1` | Draws the board from what the hosts noted (`Write-NexusProgress`), or takes it off the screen |
| `Get-NexusHostLog.ps1` | The last log lines of one host, over its latest runs |
| `Show-NexusNodeScreen.ps1` | The list of machines and its actions |
| `Show-NexusServerScreen.ps1` | The list of servers and its actions |

Tests: [`tests/tui/`](../../tests/tui/README.md). The start menu: `src/public/Show-NexusFleet.ps1`.
