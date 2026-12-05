function ConvertFrom-NexusEnvFile {
    <#
    .SYNOPSIS
    Turns the text of a .env file into a hashtable of its values.

    .DESCRIPTION
    NexusInfra keeps its settings and secrets in a .env file of KEY=value lines (K23). This reads one the way Docker
    Compose does for the cases that occur there:

    - empty lines and lines starting with # are skipped;
    - an "export " in front of the key is ignored;
    - only the first = separates key and value, so a value may contain = itself;
    - one pair of matching quotes around the value ("..." or '...') is taken off;
    - Windows line endings are fine (the carriage return is trimmed).

    A key that appears twice keeps its last value, as in Docker Compose.

    .PARAMETER Text
    The content of the file. Empty or $null gives an empty hashtable.

    .EXAMPLE
    $values = ConvertFrom-NexusEnvFile -Text (Get-Content -Raw ./.env)
    $values.RABBITMQ_USER
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [AllowNull()]
        [AllowEmptyString()]
        [string]$Text
    )

    $values = @{}
    foreach ($line in $Text -split "`n") {
        $line = $line.Trim()
        if (-not $line -or $line.StartsWith('#') -or -not $line.Contains('=')) {
            continue
        }
        $key, $value = $line -split '=', 2
        $key = ($key -replace '^export\s+', '').Trim()
        $value = $value.Trim()
        if ($value.Length -ge 2 -and ($value[0] -eq '"' -or $value[0] -eq "'") -and $value[-1] -eq $value[0]) {
            $value = $value.Substring(1, $value.Length - 2)
        }
        if ($key) {
            $values[$key] = $value
        }
    }
    $values
}
