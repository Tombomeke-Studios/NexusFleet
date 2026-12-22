function Save-NexusCaKey {
    <#
    .SYNOPSIS
    Stores the private key of the NexusFleet CA in the user folder, protected (K43).

    .DESCRIPTION
    One of the two functions that know where the CA key lives (the other is Get-NexusCaKey). The key never leaves the
    user folder (Get-NexusUserFolder), folder tls:

      Windows        tls/nexusfleet-ca.key.clixml   the key as a SecureString, written with Export-Clixml, so it is
                                                     encrypted with DPAPI: only your Windows account on this computer
                                                     can read it back.
      Linux, macOS   tls/nexusfleet-ca.key          the key as PEM text in a file with mode 600 (only you may read
                                                     it), in a folder with mode 700. The same protection as
                                                     NexusFleet's own SSH key (K24) and every SSH key in ~/.ssh.

    The file is made empty first and gets its mode before the key is written into it, so the key is never readable
    by anyone else, not even for a moment. An existing key is never overwritten.

    .PARAMETER KeyPem
    The private key in PEM form (PKCS#8), as a SecureString.

    .EXAMPLE
    Save-NexusCaKey -KeyPem ([System.Net.NetworkCredential]::new('', $key.ExportPkcs8PrivateKeyPem()).SecurePassword)

    Stores a new CA key; only New-NexusCertificateAuthority does this.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [securestring]$KeyPem
    )

    $folder = Join-Path -Path (Get-NexusUserFolder) -ChildPath 'tls'
    if ($IsWindows) {
        $file = Join-Path -Path $folder -ChildPath 'nexusfleet-ca.key.clixml'
        if (Test-Path -LiteralPath $file) {
            throw "The NexusFleet CA key already exists ($file); it is never overwritten."
        }
        $null = New-Item -Path $folder -ItemType Directory -Force
        # Export-Clixml writes a SecureString encrypted with DPAPI on Windows, never as plain text.
        $KeyPem | Export-Clixml -LiteralPath $file
        return
    }

    $file = Join-Path -Path $folder -ChildPath 'nexusfleet-ca.key'
    if (Test-Path -LiteralPath $file) {
        throw "The NexusFleet CA key already exists ($file); it is never overwritten."
    }
    # A folder only you can open (700), then an empty file only you can read and write (600), then the key.
    $null = New-Item -Path $folder -ItemType Directory -Force
    [System.IO.File]::SetUnixFileMode($folder, [System.IO.UnixFileMode]'UserRead, UserWrite, UserExecute')
    $null = New-Item -Path $file -ItemType File
    [System.IO.File]::SetUnixFileMode($file, [System.IO.UnixFileMode]'UserRead, UserWrite')
    Set-Content -LiteralPath $file -Value ([System.Net.NetworkCredential]::new('', $KeyPem).Password) -NoNewline
}
