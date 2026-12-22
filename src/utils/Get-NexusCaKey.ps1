function Get-NexusCaKey {
    <#
    .SYNOPSIS
    Reads the private key of the NexusFleet CA from the user folder (K43).

    .DESCRIPTION
    The other function that knows where the CA key lives (see Save-NexusCaKey). On Windows it reads the DPAPI file
    tls/nexusfleet-ca.key.clixml; on Linux and macOS the PEM file tls/nexusfleet-ca.key, and refuses it when anyone
    but you may read or change it (as ssh refuses a private key that others can read): the error
    NexusFleet.CaKeyUnprotected. A missing key is the error NexusFleet.CaMissing.

    Returns the key as an ECDsa object, used only to sign node certificates (New-NexusNodeCertificate).

    .EXAMPLE
    $caKey = Get-NexusCaKey

    The key that signs node certificates.
    #>
    [CmdletBinding()]
    [OutputType([System.Security.Cryptography.ECDsa])]
    param()

    $folder = Join-Path -Path (Get-NexusUserFolder) -ChildPath 'tls'
    $file = if ($IsWindows) { Join-Path -Path $folder -ChildPath 'nexusfleet-ca.key.clixml' } else { Join-Path -Path $folder -ChildPath 'nexusfleet-ca.key' }
    if (-not (Test-Path -LiteralPath $file)) {
        $exception = [System.IO.FileNotFoundException]::new(
            "The NexusFleet CA has no key ($file). Fix: run Export-NexusFleetCertificate once to make the CA, then give the orchestrator its certificate (docs/security.md).")
        $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                $exception, 'NexusFleet.CaMissing', 'ObjectNotFound', $file))
    }

    if ($IsWindows) {
        $pem = [System.Net.NetworkCredential]::new('', (Import-Clixml -LiteralPath $file)).Password
    }
    else {
        # Only the owner may read or write the key: no bit for the group or for others.
        $mode = [System.IO.File]::GetUnixFileMode($file)
        $others = [System.IO.UnixFileMode]'GroupRead, GroupWrite, GroupExecute, OtherRead, OtherWrite, OtherExecute'
        if (($mode -band $others) -ne 0) {
            $exception = [System.UnauthorizedAccessException]::new(
                "The NexusFleet CA key $file may be read or changed by other users (mode $mode). Fix: chmod 600 '$file'.")
            $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                    $exception, 'NexusFleet.CaKeyUnprotected', 'SecurityError', $file))
        }
        $pem = Get-Content -LiteralPath $file -Raw
    }

    $key = [System.Security.Cryptography.ECDsa]::Create()
    $key.ImportFromPem($pem)
    $key
}
