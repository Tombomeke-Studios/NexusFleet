function Get-NexusHostLog {
    <#
    .SYNOPSIS
    Returns the last log lines of one host, over its latest runs.

    .DESCRIPTION
    Every run has a folder of its own with a file per host. The last thing that went wrong can be in an older run than the
    newest one (which may only be a status check), so the files of the ten newest runs are read, oldest first. The logs
    hold no secrets (Write-NexusLog hides them).

    .PARAMETER LogRoot
    The folder with the run folders.

    .PARAMETER HostName
    The host.

    .PARAMETER Last
    How many lines at most.

    .EXAMPLE
    Get-NexusHostLog -LogRoot ~/.config/nexusfleet/logs -HostName 'node-web01'
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$LogRoot,

        [Parameter(Mandatory)]
        [string]$HostName,

        [int]$Last = 40
    )

    $files = @(Get-ChildItem -Path (Join-Path -Path $LogRoot -ChildPath "*/$HostName.log") -File |
            Sort-Object -Property LastWriteTime | Select-Object -Last 10)
    if ($files.Count -eq 0) {
        return "There is no log of $HostName yet: NexusFleet did nothing on it from this computer."
    }
    $files | Get-Content | Select-Object -Last $Last
}
