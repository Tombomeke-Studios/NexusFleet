function Show-NexusNodeScreen {
    <#
    .SYNOPSIS
    The machines of Show-NexusFleet: the status of every node, and what you can do with them.

    .DESCRIPTION
    Shows the result of Get-NexusFleetStatus as a list. Mark one or more machines, press Enter and pick an action; each
    is one of the module's own cmdlets. The status is read when the list opens, after a change and with F5, never by itself:
    watching the nodes all the time is the panel's job.

    A node that is not in the inventory can only be looked at: NexusFleet does not know how to log in to it.

    .PARAMETER HostInfo
    The hosts of the inventory. Without it, the hosts recorded in the user folder (Add-NexusNode, the guided setup).

    .EXAMPLE
    Show-NexusNodeScreen
    #>
    [CmdletBinding()]
    param(
        [AllowEmptyCollection()]
        [object[]]$HostInfo = @()
    )

    $status = $null
    while ($true) {
        if ($null -eq $status) {
            Write-NexusSetupMessage -Message 'Reading the status of the machines ...'
            $known = $HostInfo
            if ($known.Count -eq 0 -and (Test-Path -LiteralPath (Join-Path -Path (Get-NexusUserFolder) -ChildPath 'inventory.json'))) {
                $known = @(Import-NexusInventory)
            }
            $status = if ($known.Count -gt 0) { @(Get-NexusFleetStatus -InputObject $known) } else { @(Get-NexusFleetStatus) }
        }
        if ($status.Count -eq 0) {
            Write-NexusSetupMessage -Message 'There are no machines yet. Press a key to go back, then choose "Add machines".'
            $null = Read-NexusKey
            return
        }

        $problems = @($status | Where-Object { -not $_.Ok }).Count
        $items = foreach ($node in $status) {
            $detail = if ($node.Ok) { "$($node.Health)  $($node.Location)" } else { "PROBLEM: $($node.Problem)" }
            @{ Label = $node.Name; Detail = $detail; Bad = -not $node.Ok; Value = $node.Name }
        }
        $names = @(Select-NexusItem -FullScreen -Multiple -Refresh -Title "Machines: $($status.Count), with a problem: $problems", '' -Item $items)
        if ($names.Count -eq 0) {
            return
        }
        if ($names[0] -eq '(refresh)') {
            $status = $null
            continue
        }

        $nodes = @($status | Where-Object Name -In $names)
        $chosen = @($known | Where-Object Name -In $names)
        $actions = @(
            @{ Label = 'Details'; Detail = 'everything NexusFleet knows about it' }
            @{ Label = 'Log'; Detail = 'what NexusFleet did on it lately, and why something failed' }
        )
        if ($chosen.Count -eq $names.Count) {
            $actions += @(
                @{ Label = 'Check'; Detail = 'can NexusFleet log in, and is the machine ready; changes nothing' }
                @{ Label = 'Repair'; Detail = 'compare with the inventory, and put right what differs' }
                @{ Label = 'Update'; Detail = 'install the newest agent, one machine after the other' }
                @{ Label = 'Remove'; Detail = 'take it out of the platform and remove the agent' }
            )
        }
        $title = @($names -join ', ')
        if ($chosen.Count -lt $names.Count) {
            $title += 'Not every one of these is in your inventory, so NexusFleet can only show them.'
        }
        $what = Select-NexusItem -FullScreen -Title ($title + '') -Item $actions

        # The same command for a script: the hosts from the inventory, filtered by name.
        $from = "Import-NexusInventory | Where-Object Name -In '$($names -join "', '")'"
        switch ($what) {
            'Details' {
                Invoke-NexusScreenAction -Command "Get-NexusFleetStatus | Where-Object Name -In '$($names -join "', '")' | Format-List" -Action { $nodes | Format-List -Property * }
            }
            'Log' {
                $logRoot = Split-Path -Path $script:NexusActiveRun.LogDirectory -Parent
                Invoke-NexusScreenAction -Command "Get-ChildItem -Path '$logRoot/*/$($names[0]).log' | Sort-Object -Property LastWriteTime | Get-Content -Tail 40" -Action {
                    foreach ($name in $names) { Get-NexusHostLog -LogRoot $logRoot -HostName $name }
                }
            }
            'Check' {
                Invoke-NexusScreenAction -Command "$from | Test-NexusHost" -Action { Test-NexusHost -InputObject $chosen }
            }
            'Repair' {
                Invoke-NexusScreenAction -Command "$from | Sync-NexusFleet" -Question "Repair $($names.Count) machine(s) now" `
                    -Plan { Sync-NexusFleet -InputObject $chosen -WhatIf } -Action { Sync-NexusFleet -InputObject $chosen -Confirm:$false }
                $status = $null
            }
            'Update' {
                Invoke-NexusScreenAction -Command "$from | Update-NexusNode" -Question "Update $($names.Count) machine(s) now" `
                    -Plan { Update-NexusNode -InputObject $chosen -WhatIf } -Action { Update-NexusNode -InputObject $chosen -Confirm:$false }
                $status = $null
            }
            'Remove' {
                Invoke-NexusScreenAction -Command "$from | Remove-NexusNode" -Question "Remove $($names -join ', ') now" `
                    -Plan { Remove-NexusNode -InputObject $chosen -WhatIf } -Action { Remove-NexusNode -InputObject $chosen -Confirm:$false }
                $status = $null
            }
        }
    }
}
