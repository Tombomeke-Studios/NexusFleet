function Get-NexusSecretStore {
    <#
    .SYNOPSIS
    Decides where NexusFleet keeps secrets on this machine: 'File' or 'SecretManagement'.

    .DESCRIPTION
    The choice of K20 in docs/ontwerpkeuzes.md, in one place (config Secrets.Store):

      Auto              Windows: File. Linux and macOS: SecretManagement.
      File              a file per secret in the user folder, made with Export-Clixml. On Windows a SecureString in
                        such a file is encrypted for your Windows account (DPAPI), so no extra password is needed.
                        On Linux and macOS Export-Clixml does NOT encrypt it, so File is refused there.
      SecretManagement  the default vault of Microsoft.PowerShell.SecretManagement.

    Get-NexusStoredToken and Save-NexusStoredToken ask this function; nothing else needs to know where a secret lives.

    .PARAMETER Store
    The configured value: Auto, File or SecretManagement.

    .PARAMETER OnWindows
    Whether this machine runs Windows. Default: $IsWindows. A parameter, so the tests can check both answers on any OS.

    .EXAMPLE
    Get-NexusSecretStore -Store (Get-NexusConfig).Secrets.Store
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [ValidateSet('Auto', 'File', 'SecretManagement')]
        [string]$Store,

        [bool]$OnWindows = $IsWindows
    )

    if ($Store -eq 'Auto') {
        if ($OnWindows) {
            return 'File'
        }
        return 'SecretManagement'
    }
    if ($Store -eq 'File' -and -not $OnWindows) {
        $exception = [System.InvalidOperationException]::new(
            "Secrets.Store is 'File', but on Linux and macOS a file made with Export-Clixml is not encrypted, so " +
            "NexusFleet does not keep secrets in it. Set Secrets.Store to 'Auto' or 'SecretManagement', or pass the " +
            'secrets as parameters on every run.')
        $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                $exception, 'NexusFleet.SecretFileUnsupported', 'InvalidOperation', $Store))
    }
    $Store
}
