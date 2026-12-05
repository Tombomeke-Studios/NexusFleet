function ConvertTo-NexusPsd1 {
    <#
    .SYNOPSIS
    Writes a value (a hashtable of settings) as the text of a .psd1 data file, so Import-PowerShellDataFile reads it back.

    .DESCRIPTION
    PowerShell can read a .psd1 file (Import-PowerShellDataFile) but has no command to write one. NexusFleet only writes
    simple settings (config.psd1 in the user folder), so this handles only what a config holds: hashtables (one key per
    line, sorted, indented by four spaces per level), arrays, strings (in single quotes, a quote doubled), whole
    numbers and $true/$false. It calls itself for a nested hashtable or an array (recursion).

    .PARAMETER Value
    The value to write.

    .PARAMETER Indent
    The nesting level, for the indentation. Used when the function calls itself.

    .EXAMPLE
    ConvertTo-NexusPsd1 -Value @{ Api = @{ BaseUrl = 'https://panel.example.com'; AllowUnencryptedHttp = $false } }
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowNull()]
        [object]$Value,

        [int]$Indent = 0
    )

    if ($Value -is [hashtable]) {
        $padding = ' ' * (4 * ($Indent + 1))
        $lines = foreach ($key in $Value.Keys | Sort-Object) {
            "$padding$key = $(ConvertTo-NexusPsd1 -Value $Value[$key] -Indent ($Indent + 1))"
        }
        return "@{`n" + ($lines -join "`n") + "`n" + (' ' * (4 * $Indent)) + '}'
    }
    if ($Value -is [array]) {
        $items = foreach ($item in $Value) { ConvertTo-NexusPsd1 -Value $item -Indent $Indent }
        return '@(' + ($items -join ', ') + ')'
    }
    if ($Value -is [bool]) {
        return '$' + $Value.ToString().ToLowerInvariant()
    }
    if ($Value -is [int] -or $Value -is [long]) {
        return "$Value"
    }
    "'" + "$Value".Replace("'", "''") + "'"
}
