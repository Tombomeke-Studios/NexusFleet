# tests/tui — the menus

| File | What it tests |
|---|---|
| `Format-NexusMenu.Tests.ps1` | Every line of a menu: the cursor, marks, scrolling, cutting to the width, `NO_COLOR` |
| `Select-NexusItem.Tests.ps1` | The loop with pressed keys, `Read-NexusAnswer -Choice` as a menu, `Test-NexusScreen` |
| `ScreenKeys.ps1` | Helper: a queue of fake keys; a menu that waits for a key the test did not give fails |

`Show-NexusFleet` and its lists are tested in `tests/public/Show-NexusFleet.Tests.ps1`.
