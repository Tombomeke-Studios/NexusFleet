function Copy-NexusHashtable {
    <#
    .SYNOPSIS
    A copy of a table whose keys can be found in any upper and lower case.

    .DESCRIPTION
    ConvertFrom-Json -AsHashtable gives a table that keeps "keyfile" and "keyFile" apart, unlike every other hashtable in
    PowerShell. A field written in another case was then not found, and not reported either (#321).

    .PARAMETER Table
    The table to copy. $null, or anything that is not a table, gives an empty one.

    .EXAMPLE
    $inventory = Copy-NexusHashtable -Table ($text | ConvertFrom-Json -AsHashtable)
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [AllowNull()]
        [object]$Table
    )

    $copy = @{}
    if ($Table -is [hashtable]) {
        foreach ($key in $Table.Keys) {
            $copy[$key] = $Table[$key]
        }
    }
    $copy
}
