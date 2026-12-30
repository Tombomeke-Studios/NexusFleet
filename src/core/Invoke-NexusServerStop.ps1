function Invoke-NexusServerStop {
    <#
    .SYNOPSIS
    Stops servers of one node and waits until the platform reports every one of them stopped.

    .DESCRIPTION
    Used by Update-NexusNode, before an upgrade (-Servers Stop) and before a move (-Servers Move). Asking for a stop is
    not enough: the platform answers at once and the server stops a moment later. So this asks again every
    Health.PollIntervalSeconds, for at most Maintenance.StopTimeoutSeconds.

    Throws when a server cannot be stopped, or does not stop in time. Returns nothing.

    .PARAMETER Id
    The ids of the servers to stop.

    .PARAMETER Node
    The name of the node they run on.

    .PARAMETER Config
    The NexusFleet config (Get-NexusConfig).

    .EXAMPLE
    Invoke-NexusServerStop -Id 'srv-1', 'srv-2' -Node 'node-web01' -Config (Get-NexusConfig)
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string[]]$Id,

        [Parameter(Mandatory)]
        [string]$Node,

        [Parameter(Mandatory)]
        [hashtable]$Config
    )

    $stops = @(Invoke-NexusFleetAction -Action stop -Id $Id -Confirm:$false -WhatIf:$false)
    $notStopped = @($stops | Where-Object { -not $_.Success })
    if ($notStopped.Count -gt 0) {
        throw "could not stop server(s) $(($notStopped | ForEach-Object { "$($_.Id) ($($_.Error))" }) -join ', ')"
    }

    $attempts = [math]::Max(1, [math]::Ceiling($Config.Maintenance.StopTimeoutSeconds / $Config.Health.PollIntervalSeconds))
    for ($attempt = 1; $attempt -le $attempts; $attempt++) {
        $still = @(Get-NexusServer -Node $Node | Where-Object { $_.Id -in $Id -and $_.Status -in 'running', 'pending' })
        if ($still.Count -eq 0) {
            return
        }
        if ($attempt -lt $attempts) {
            Start-Sleep -Seconds $Config.Health.PollIntervalSeconds
        }
    }
    throw "server(s) $(($still | ForEach-Object Id) -join ', ') did not stop within $($Config.Maintenance.StopTimeoutSeconds) s"
}
