function Show-NexusServerScreen {
    <#
    .SYNOPSIS
    The servers of Show-NexusFleet: every server on the nodes, and what you can do with them.

    .DESCRIPTION
    Shows the result of Get-NexusServer as a list. Mark one or more servers, press Enter and pick an action: start, stop
    or restart (Invoke-NexusFleetAction), and for a platform that makes backups also a backup now and the list of
    backups. kill is left out on purpose: it can lose data, so it stays a command you type.

    .EXAMPLE
    Show-NexusServerScreen
    #>
    [CmdletBinding()]
    param()

    # What the connected platform can do decides which actions are shown, never its name (K15).
    $connector = Get-NexusConnector -Name (Get-NexusConfig).Platform
    $servers = $null
    while ($true) {
        if ($null -eq $servers) {
            Write-NexusSetupMessage -Message 'Reading the servers ...'
            $servers = @(Get-NexusServer)
        }
        if ($servers.Count -eq 0) {
            Write-NexusSetupMessage -Message 'There are no servers on the nodes. Press a key to go back.'
            $null = Read-NexusKey
            return
        }

        $items = foreach ($server in $servers) {
            @{ Label = $server.Name; Detail = "$($server.Status)  on $($server.Node)"; Bad = $server.Status -in 'failed', 'crashed'; Value = $server.Id }
        }
        $running = @($servers | Where-Object Status -EQ 'running').Count
        $ids = @(Select-NexusItem -FullScreen -Multiple -Title "Servers: $($servers.Count), running: $running", '' -Item $items)
        if ($ids.Count -eq 0) {
            return
        }

        $chosen = @($servers | Where-Object Id -In $ids)
        $actions = @(
            @{ Label = 'Start'; Value = 'start' }
            @{ Label = 'Stop'; Value = 'stop' }
            @{ Label = 'Restart'; Value = 'restart' }
        )
        if ($connector.Operation.ContainsKey('InvokeBackup')) {
            $actions += @(
                @{ Label = 'Backup'; Detail = 'make a backup now'; Value = 'backup' }
                @{ Label = 'List backups'; Value = 'list' }
            )
        }
        $what = Select-NexusItem -FullScreen -Title ($chosen.Name -join ', '), '' -Item $actions

        $from = "Get-NexusServer | Where-Object Id -In '$($ids -join "', '")'"
        switch ($what) {
            { $_ -in 'start', 'stop', 'restart' } {
                Invoke-NexusScreenAction -Command "$from | Invoke-NexusFleetAction -Action $what" -Question "$what $($chosen.Count) server(s) now" `
                    -Plan { $chosen } -Action { Invoke-NexusFleetAction -Action $what -Id $ids -Confirm:$false }
                $servers = $null
            }
            'backup' {
                Invoke-NexusScreenAction -Command "$from | Backup-NexusFleet" -Question "Back up $($chosen.Count) server(s) now" `
                    -Plan { Backup-NexusFleet -Server $chosen -WhatIf } -Action { Backup-NexusFleet -Server $chosen -Confirm:$false }
            }
            'list' {
                Invoke-NexusScreenAction -Command "$from | Get-NexusBackup" -Action { Get-NexusBackup -Server $chosen }
            }
        }
    }
}
