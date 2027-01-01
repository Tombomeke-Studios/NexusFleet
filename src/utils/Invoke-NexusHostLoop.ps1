function Invoke-NexusHostLoop {
    <#
    .SYNOPSIS
    Runs one per-host function for many hosts, a number at a time, with live progress. One result per host, always.

    .DESCRIPTION
    Test-NexusHost, Install-NexusNode and Get-NexusFleetStatus do the same thing with a different function: run it
    for every host, in parallel, and never let one host stop the others. This is that loop, written once.

    Every item of -InputObject is a hashtable with the parameters for one host (at least HostInfo). The shared
    parameters of -Parameter are added to it, and the function -FunctionName is called with the result.

    - -ThrottleLimit 1 runs the hosts one after the other in this runspace. Pester mocks work there (E3), so the unit
      tests of the cmdlets use it.
    - A higher -ThrottleLimit uses ForEach-Object -Parallel. A runspace starts empty: the module is imported there by
      path, and the function runs in the module's scope (& $module { }), because it is internal.

    When the function throws for a host, or the module cannot even be loaded in its runspace, that host still gets a
    result: -FailureFunction is called with -Message (the error) and those of the host's parameters it declares. It
    runs in this runspace, after the parallel work, so it always exists.

    Progress. The hosts note in the run context which step they are on (Write-NexusProgress). In a terminal
    (Test-NexusScreen) a live board shows a line per host; it goes away at the end. Then the parallel work runs as a job
    (-AsJob), because this runspace must draw while the hosts work. Without a terminal, or without a RunContext in
    -Parameter, it is PowerShell's own Write-Progress.

    .PARAMETER InputObject
    One hashtable per host, with that host's parameters for -FunctionName (at least HostInfo).

    .PARAMETER FunctionName
    The per-host function, for example Invoke-NexusHostPreflight. It may be internal to the module.

    .PARAMETER Parameter
    Parameters that are the same for every host (Config, RunContext, ...).

    .PARAMETER FailureFunction
    Builds the result of a host whose work failed, for example ConvertTo-NexusPreflightFailure. It is called with
    -Message and with the host's own parameters (from -InputObject) that it declares.

    .PARAMETER ThrottleLimit
    How many hosts at the same time. 1 means one after the other, in this runspace.

    .PARAMETER Activity
    The title of the progress, for example 'NexusFleet preflight'.

    .EXAMPLE
    $items = $hosts | ForEach-Object { @{ HostInfo = $_ } }
    Invoke-NexusHostLoop -InputObject $items -FunctionName Invoke-NexusHostPreflight -Parameter @{ Config = $config } `
        -FailureFunction ConvertTo-NexusPreflightFailure -ThrottleLimit 10 -Activity 'NexusFleet preflight'

    Checks ten hosts at a time and returns one NexusFleet.PreflightResult per host.
    #>
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', '',
        Justification = 'FunctionName, Parameter and ThrottleLimit are used inside the & { } block; the analyzer does not look there.')]
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [hashtable[]]$InputObject,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$FunctionName,

        [hashtable]$Parameter = @{},

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$FailureFunction,

        [Parameter(Mandatory)]
        [ValidateRange(1, 256)]
        [int]$ThrottleLimit,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Activity
    )

    $total = $InputObject.Count
    if ($total -eq 0) {
        return
    }

    # Both paths return, per host, either the function's result or a failure marker with the error. They are wrapped
    # in & { } and piped on (not assigned to a variable first), so every answer reaches the progress below as soon as its
    # host is done.
    $manifest = Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1'
    $failureParameters = @((Get-Command -Name $FailureFunction).Parameters.Keys)
    $done = 0

    # The work for one host in its own runspace.
    $oneHost = {
        $item = $_
        try {
            $module = Import-Module -Name $using:manifest -PassThru -ErrorAction Stop
            $splat = $using:Parameter + $item
            & $module {
                param($Name, $Splat)
                if ($Splat.RunContext) { Write-NexusProgress -Context $Splat.RunContext -HostName $Splat.HostInfo.Name -Step 'busy' }
                & $Name @Splat
            } $using:FunctionName $splat
        }
        catch {
            [pscustomobject]@{ PSTypeName = 'NexusFleet.HostLoopFailure'; Item = $item; Message = $_.Exception.Message }
        }
    }

    # In a terminal: a live board with a line per host. Elsewhere (CI, a script, the runner): PowerShell's own progress.
    $run = $Parameter.RunContext
    $board = $null
    if ($run -and (Test-NexusScreen)) {
        $board = @{ Activity = $Activity; Names = @($InputObject.HostInfo.Name); Context = $run; Started = [datetime]::UtcNow; Lines = @() }
        foreach ($name in $board.Names) {
            Write-NexusProgress -Context $run -HostName $name -State Waiting
        }
        Write-NexusScreen -Open
    }
    $callerBoard = $script:NexusProgressBoard
    # In a hashtable, so the block below can fill it in for the finally: a plain variable set in & { } stays in there.
    $parallel = @{ Job = $null }
    try {
        & {
            if ($ThrottleLimit -eq 1) {
                # In this runspace: every note of a host draws the board itself (Write-NexusProgress).
                $script:NexusProgressBoard = $board
                foreach ($item in $InputObject) {
                    try {
                        $splat = $Parameter + $item
                        if ($run) { Write-NexusProgress -Context $run -HostName $item.HostInfo.Name -Step 'busy' }
                        & $FunctionName @splat
                    }
                    catch {
                        [pscustomobject]@{ PSTypeName = 'NexusFleet.HostLoopFailure'; Item = $item; Message = $_.Exception.Message }
                    }
                }
            }
            elseif ($board) {
                # As a job, so this runspace is free to draw while the hosts work.
                $job = $InputObject | ForEach-Object -ThrottleLimit $ThrottleLimit -Parallel $oneHost -AsJob
                $parallel.Job = $job
                do {
                    $running = $job.State -in 'NotStarted', 'Running'
                    # A warning or error of a host is written by Receive-Job: the board must not stand in its way.
                    if (@($job.ChildJobs | Where-Object { $_.Warning.Count -gt 0 -or $_.Error.Count -gt 0 }).Count -gt 0) {
                        Write-NexusProgressBoard -Board $board -Clear
                    }
                    Receive-Job -Job $job
                    Write-NexusProgressBoard -Board $board
                    if ($running) { Start-Sleep -Milliseconds 150 }
                } while ($running)
            }
            else {
                $InputObject | ForEach-Object -ThrottleLimit $ThrottleLimit -Parallel $oneHost
            }
        } | ForEach-Object {
            $result = $_
            if ($result.PSObject.TypeNames -contains 'NexusFleet.HostLoopFailure') {
                # A marker becomes a real result here, in this runspace, where the failure function always exists. It gets
                # only the host parameters it declares (HostInfo, and PlanOnly for an install), and the error.
                $failed = @{}
                foreach ($key in $result.Item.Keys) {
                    if ($failureParameters -contains $key) { $failed[$key] = $result.Item[$key] }
                }
                $result = & $FailureFunction @failed -Message $result.Message
            }
            $done++
            if ($board) {
                # A host status has no Success but Reachable.
                $ok = if ($result.PSObject.Properties['Success']) { $result.Success } else { $result.Reachable }
                $state = if ($ok) { 'Done' } else { 'Failed' }
                Write-NexusProgress -Context $run -HostName $result.Host -State $state -Step "$($result.Error)"
            }
            else {
                Write-Progress -Activity $Activity -Status "$done of $total hosts done" -PercentComplete ([math]::Floor(100 * $done / $total))
            }
            $result
        }
    }
    finally {
        # Also after Ctrl+C: stop the hosts that still work, and leave a clean screen.
        $script:NexusProgressBoard = $callerBoard
        # Also in a dry run (-WhatIf is inherited): the job is NexusFleet's own, not something of a host (#354).
        if ($parallel.Job) { Remove-Job -Job $parallel.Job -Force -WhatIf:$false }
        if ($board) {
            Write-NexusProgressBoard -Board $board -Clear
            Write-NexusScreen -Close
        }
        else {
            Write-Progress -Activity $Activity -Completed
        }
    }
}
