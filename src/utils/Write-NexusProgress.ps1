function Write-NexusProgress {
    <#
    .SYNOPSIS
    Notes what one host is busy with, for the live progress board.

    .DESCRIPTION
    The parallel work for a host runs in its own runspace and cannot draw on the screen: ten hosts would draw through
    each other. So it only notes here where it is, in the Progress table of the run context, which all runspaces share.
    The main runspace reads that table and draws the board (Invoke-NexusHostLoop).

    The table is a ConcurrentDictionary: a dictionary that several threads may use at the same time. Every note is a new
    object, so a reader never sees half a change. Without a table (a test's own run context) nothing happens.

    .PARAMETER Context
    The run context (Initialize-NexusRunContext).

    .PARAMETER HostName
    The host this is about.

    .PARAMETER State
    Waiting (not started), Busy, Done or Failed. The time of the host runs from the first Busy to Done or Failed.

    .PARAMETER Step
    What it is doing, for example the name of the step.

    .PARAMETER Done
    How many steps are finished.

    .PARAMETER Total
    How many steps there are; 0 when that is not known.

    .EXAMPLE
    Write-NexusProgress -Context $run -HostName 'node-web01' -Step 'Docker' -Done 0 -Total 6
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [pscustomobject]$Context,

        [Parameter(Mandatory)]
        [string]$HostName,

        [ValidateSet('Waiting', 'Busy', 'Done', 'Failed')]
        [string]$State = 'Busy',

        [string]$Step = '',

        [int]$Done = 0,

        [int]$Total = 0
    )

    # Read once, as a plain property. Not .PSObject.Properties['Progress']: that is not safe when several runspaces do it
    # on the same object at the same time, and now and then gives nothing.
    $progress = $Context.Progress
    if ($null -eq $progress) {
        return
    }
    $now = [datetime]::UtcNow
    $started = $null
    if ($State -ne 'Waiting') {
        $before = $progress[$HostName]
        $started = if ($before -and $before.Started) { $before.Started } else { $now }
    }
    $progress[$HostName] = [pscustomobject]@{
        Host    = $HostName
        State   = $State
        Step    = $Step
        Done    = $Done
        Total   = $Total
        Started = $started
        Ended   = if ($State -in 'Done', 'Failed') { $now } else { $null }
    }

    # One host after the other runs in the main runspace itself: nobody else can draw meanwhile, so draw now. In a
    # parallel runspace this variable does not exist.
    $board = Get-Variable -Name 'NexusProgressBoard' -Scope Script -ValueOnly -ErrorAction SilentlyContinue
    if ($board) {
        Write-NexusProgressBoard -Board $board
    }
}
