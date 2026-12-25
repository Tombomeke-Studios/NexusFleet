function Get-NexusScreenSize {
    <#
    .SYNOPSIS
    Returns the width and height of the terminal, in characters.

    .DESCRIPTION
    Asked again for every drawing, so a menu follows a window that was made smaller or larger. A function of its own, so
    the tests can choose a size. A terminal that reports no size counts as 80 by 24, the classic default.

    .EXAMPLE
    $size = Get-NexusScreenSize
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param()

    $window = $Host.UI.RawUI.WindowSize
    [pscustomobject]@{
        Width  = if ($window.Width -gt 0) { $window.Width } else { 80 }
        Height = if ($window.Height -gt 0) { $window.Height } else { 24 }
    }
}
