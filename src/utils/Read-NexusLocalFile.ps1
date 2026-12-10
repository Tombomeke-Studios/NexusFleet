function Read-NexusLocalFile {
    <#
    .SYNOPSIS
    Reads a text file on this computer, and on Linux or macOS with sudo when this user may not read it.

    .DESCRIPTION
    When NexusFleet runs on the control plane itself, it reads NexusInfra's .env there (K23). NexusInfra's installer
    makes that file readable for root only, so a plain read by an ordinary user fails. Then, like the read over ssh
    (cat, else sudo -n cat), this tries sudo -n cat: sudo without a password, never a prompt. Returns the text, or
    $null when the file cannot be read either way. Windows has no sudo: only the plain read.

    .PARAMETER Path
    The file.

    .EXAMPLE
    Read-NexusLocalFile -Path /opt/nexusinfra/.env

    Returns the text of the file, also when only root may read it and this user may use sudo without a password.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Path
    )

    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        $text = Get-Content -LiteralPath $Path -Raw -ErrorAction SilentlyContinue
        if ($text) {
            return $text
        }
    }
    if ($IsWindows -or -not (Get-Command -Name 'sudo' -CommandType Application -ErrorAction SilentlyContinue)) {
        return $null
    }
    # -n: fail instead of asking for a password. The path is an argument of its own, never part of a shell line.
    $lines = & sudo -n cat -- $Path 2>$null
    if ($LASTEXITCODE -ne 0 -or -not $lines) {
        return $null
    }
    ($lines -join "`n") + "`n"
}
