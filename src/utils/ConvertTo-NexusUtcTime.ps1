function ConvertTo-NexusUtcTime {
    <#
    .SYNOPSIS
    Turns a time from the platform's API into a [datetime] in UTC, or $null when there is none.

    .DESCRIPTION
    Invoke-RestMethod already turns an ISO-8601 text such as 2026-12-01T10:30:00.000Z into a [datetime] (in local
    time); a mock in a test may give the text itself. Both become the same UTC time, so a time can be compared and
    shown the same way everywhere.

    .PARAMETER Value
    The time as the API gave it: a [datetime], an ISO-8601 text, or nothing.

    .EXAMPLE
    ConvertTo-NexusUtcTime -Value '2026-12-01T10:30:00.000Z'
    #>
    [CmdletBinding()]
    [OutputType([datetime])]
    param(
        [AllowNull()]
        [object]$Value
    )

    if (-not $Value) {
        return $null
    }
    if ($Value -is [datetime]) {
        return $Value.ToUniversalTime()
    }
    $styles = [System.Globalization.DateTimeStyles]::AdjustToUniversal -bor [System.Globalization.DateTimeStyles]::AssumeUniversal
    [datetime]::Parse("$Value", [cultureinfo]::InvariantCulture, $styles)
}
