function Wait-NexusPanel {
    <#
    .SYNOPSIS
    Waits until NexusInfra answers again after its orchestrator was started again.

    .DESCRIPTION
    Asks GET /config every two seconds, for a minute at most. Returns $true when it answered, $false when it did not.

    .PARAMETER Attempts
    How many times to ask.

    .EXAMPLE
    if (-not (Wait-NexusPanel)) { Write-Warning 'NexusInfra does not answer yet.' }
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [ValidateRange(1, 300)]
        [int]$Attempts = 30
    )

    $api = Get-NexusApiParameter -Session (Get-NexusSession)
    for ($attempt = 1; $attempt -le $Attempts; $attempt++) {
        try {
            $null = Invoke-NexusApi @api -Method GET -Path '/config'
            return $true
        }
        catch {
            Write-Verbose "NexusInfra does not answer yet: $($_.Exception.Message)"
            Start-Sleep -Seconds 2
        }
    }
    $false
}
