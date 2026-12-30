function Format-NexusLine {
    <#
    .SYNOPSIS
    Text as exactly one line that fits the terminal.

    .DESCRIPTION
    Write-NexusScreen counts lines to know where the next drawing starts. A line break inside a text (an error of docker
    often has several lines), a tab, or a line that wraps would move everything after it. So line breaks, tabs and other
    control characters become one space, and a line that is too long is cut and ends in "...".

    .PARAMETER Text
    The text.

    .PARAMETER Width
    The width of the terminal. One column stays free: some terminals wrap when the last column is written.

    .EXAMPLE
    Format-NexusLine -Text $result.Error -Width 80
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Text,

        [Parameter(Mandatory)]
        [int]$Width
    )

    $room = [math]::Max(10, $Width - 1)
    $line = $Text -replace '\s*[\x00-\x1F\x7F]+\s*', ' '
    if ($line.Length -gt $room) {
        return $line.Substring(0, $room - 3) + '...'
    }
    $line
}
