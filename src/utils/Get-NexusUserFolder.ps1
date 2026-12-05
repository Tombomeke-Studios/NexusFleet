function Get-NexusUserFolder {
    <#
    .SYNOPSIS
    Returns the folder of the current user where NexusFleet keeps its settings, inventory, secrets and logs.

    .DESCRIPTION
    A module installed from the PowerShell Gallery has no repository clone to keep your own files in, so they live in
    a folder of your user account (K18 in docs/ontwerpkeuzes.md):

      Windows        %APPDATA%\NexusFleet               e.g. C:\Users\tom\AppData\Roaming\NexusFleet
      Linux, macOS   $XDG_CONFIG_HOME/nexusfleet        or ~/.config/nexusfleet when XDG_CONFIG_HOME is not set

    The environment variable NEXUSFLEET_HOME names another folder; the tests use it, so they never touch your own files.
    The folder is not created here: the function that writes the first file creates it.

    .EXAMPLE
    Join-Path -Path (Get-NexusUserFolder) -ChildPath 'config.psd1'
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()

    if ($env:NEXUSFLEET_HOME) {
        return $env:NEXUSFLEET_HOME
    }
    if ($IsWindows) {
        return Join-Path -Path $env:APPDATA -ChildPath 'NexusFleet'
    }
    # The usual place for settings on Linux and macOS (the XDG base directory rule).
    $base = if ($env:XDG_CONFIG_HOME) { $env:XDG_CONFIG_HOME } else { Join-Path -Path $HOME -ChildPath '.config' }
    Join-Path -Path $base -ChildPath 'nexusfleet'
}
