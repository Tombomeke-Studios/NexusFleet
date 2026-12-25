function Show-NexusFleet {
    <#
    .SYNOPSIS
    Opens NexusFleet as a menu in the terminal: see your machines and servers and manage them with the arrow keys.

    .DESCRIPTION
    The same work as the other cmdlets, for someone who does not want to remember them. You move with the arrow keys,
    choose with Enter and go back with Esc. From the start menu:

      Machines       the status of every node; mark one or more to check, repair, update or remove them, or read their log
      Servers        the servers on the nodes; start, stop, restart, and make, list or check backups
      Add machines   the guided setup (Start-NexusFleetSetup), for NexusInfra
      Add from file  all machines of an inventory file at once (Add-NexusNode -Path), on any platform
      Connect        the panel and the API token

    It has no logic of its own: every action is one of the module's cmdlets, and the screen shows that command, so you can
    use it in a script later. An action that changes something first shows its plan (-WhatIf) and only goes on after a
    yes; the default is no.

    While machines are handled, a live board shows a bar, the step and the time per machine.

    It connects by itself when your address and token were stored before. Nothing refreshes by itself: this is a tool to
    do something, watching the nodes all the time is the panel's job.

    It needs a person at a terminal. For scripts, use the other cmdlets; they ask nothing when every parameter is given.

    .PARAMETER InputObject
    The machines to manage, from Import-NexusInventory. Without it, the machines NexusFleet recorded in your user folder
    (Add-NexusNode and the guided setup do that).

    .EXAMPLE
    Show-NexusFleet

    Opens the menu for the machines you added before.

    .EXAMPLE
    Import-NexusInventory -Path ./inventory.json | Show-NexusFleet

    Opens the menu for the machines of your own inventory file.

    .INPUTS
    NexusFleet.Host
    The machines, as Import-NexusInventory returns them.

    .OUTPUTS
    None. Show-NexusFleet shows its results on the screen; use the command it shows to get them as objects.

    .NOTES
    Error ids: NexusFleet.NoScreen (no person at a terminal: input or output is redirected, or TERM is dumb).
    Set the environment variable NO_COLOR to turn the colours of the menus off.
    Logs: logs/<RunId>/ in your NexusFleet user folder, one run folder from opening to closing the menu: every command
    it ran, and the log of every cmdlet (run.log and one log per machine).

    .LINK
    https://github.com/Tombomeke-Studios/NexusFleet/blob/dev/docs/user-guide.md#show-nexusfleet

    .LINK
    about_NexusFleet

    .LINK
    Start-NexusFleetSetup

    .LINK
    Get-NexusFleetStatus
    #>
    [CmdletBinding()]
    param(
        [Parameter(ValueFromPipeline)]
        [PSTypeName('NexusFleet.Host')]
        [pscustomobject[]]$InputObject
    )

    begin {
        $hosts = [System.Collections.Generic.List[object]]::new()
    }

    process {
        foreach ($item in $InputObject) {
            $hosts.Add($item)
        }
    }

    end {
        if (-not (Test-NexusScreen)) {
            $message = 'Show-NexusFleet needs a person at a terminal, and here the input or output is redirected. ' +
            'In a script, use the other cmdlets, e.g. Connect-NexusFleet and Get-NexusFleetStatus.'
            $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                    [System.InvalidOperationException]::new($message), 'NexusFleet.NoScreen', 'InvalidOperation', $null))
        }

        $config = Get-NexusConfig
        # One run from opening to closing (#245): every cmdlet called from the menu logs into this folder.
        $run = Initialize-NexusRunContext -LogRoot $config.Log.Directory -KeepRuns $config.Log.KeepRuns
        $callerRun = $script:NexusActiveRun
        $script:NexusActiveRun = $run
        try {
            # Connect with the stored token, when there is one. Without one the menu says so; nothing is asked yet.
            $notice = 'Not connected yet. Start with "Add machines" or "Connect".'
            if (-not $script:NexusSession) {
                try {
                    $token = Get-NexusStoredToken -SecretName $config.Api.SecretName
                    Write-NexusSetupMessage -Message "Connecting to $($config.Api.BaseUrl) ..."
                    $null = Connect-NexusFleet -Token $token
                }
                catch {
                    if ($_.FullyQualifiedErrorId -notmatch 'TokenNotStored|SecretManagementMissing') {
                        $notice = "Not connected: $($_.Exception.Message)"
                    }
                }
            }

            $choice = $null
            while ($choice -ne 'quit') {
                $session = $script:NexusSession
                $items = @()
                if ($session) {
                    $notice = "Connected to $($session.BaseUrl) as $($session.User)"
                    $items += @{ Label = 'Machines'; Detail = 'status, check, repair, update, remove'; Value = 'nodes' }
                    $items += @{ Label = 'Servers'; Detail = 'start, stop, restart, backups'; Value = 'servers' }
                }
                # The guided setup is made for NexusInfra's agent.
                if ($config.Platform -eq 'NexusInfra') {
                    $items += @{ Label = 'Add machines'; Detail = 'the guided setup, one question at a time'; Value = 'setup' }
                }
                if ($session) {
                    $items += @{ Label = 'Add from a file'; Detail = 'all machines of an inventory file at once'; Value = 'file' }
                }
                $items += @{ Label = 'Connect'; Detail = 'the address of the panel and the API token'; Value = 'connect' }
                $items += @{ Label = 'Quit'; Value = 'quit' }

                $choice = Select-NexusItem -FullScreen -Title 'NexusFleet', $notice, '' -Item $items -Default $choice
                # Esc on the first menu: nothing was chosen.
                if (-not $choice) { $choice = 'quit' }
                try {
                    switch ($choice) {
                        'nodes' { Show-NexusNodeScreen -HostInfo $hosts.ToArray() }
                        'servers' { Show-NexusServerScreen }
                        'setup' { Invoke-NexusScreenAction -Command 'Start-NexusFleetSetup' -Action { Start-NexusFleetSetup } }
                        'file' {
                            $path = Read-NexusAnswer -Prompt 'Inventory file (JSON; empty: back)'
                            if ($path) {
                                Invoke-NexusScreenAction -Command "Add-NexusNode -Path '$path'" -Question 'Add these machines now' `
                                    -Plan { Add-NexusNode -Path $path -WhatIf } -Action { Add-NexusNode -Path $path -Confirm:$false }
                            }
                        }
                        'connect' { $null = Connect-NexusSetupPanel -Config (Get-NexusConfig) -CanStore:(Test-NexusSecretStorage) }
                    }
                }
                catch {
                    # A panel that went away must not end the menu.
                    Write-NexusSetupMessage -Message "ERROR  $($_.Exception.Message)"
                    Write-NexusSetupMessage -Message 'Press a key to go back to the menu.'
                    $null = Read-NexusKey
                }
            }
            Write-NexusSetupMessage -Message "NexusFleet closed. The log of this session: $($run.LogDirectory)"
        }
        finally {
            $script:NexusActiveRun = $callerRun
        }
    }
}
