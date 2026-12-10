function Get-NexusSshKey {
    <#
    .SYNOPSIS
    Returns the SSH key NexusFleet logs in with (private key file and public key line), and makes one when needed.

    .DESCRIPTION
    Preparing a fresh host (Invoke-NexusHostBootstrap) puts a public key on it. Which key:
      - with -KeyFile: that key. Its public key comes from <KeyFile>.pub, or else from ssh-keygen -y (only for a
        key without a passphrase: NexusFleet logs in without asking).
      - without: NexusFleet's own key, ssh/nexusfleet_ed25519 in the user folder (Get-NexusUserFolder). It is made
        with ssh-keygen the first time, without a passphrase, and reused after that.

    .PARAMETER KeyFile
    An existing private key file.

    .EXAMPLE
    $key = Get-NexusSshKey
    $key.KeyFile     # ...\NexusFleet\ssh\nexusfleet_ed25519
    $key.PublicKey   # ssh-ed25519 AAAA... nexusfleet

    NexusFleet's own key, made when it did not exist yet.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [ValidateNotNullOrEmpty()]
        [string]$KeyFile
    )

    if (-not $KeyFile) {
        $folder = Join-Path -Path (Get-NexusUserFolder) -ChildPath 'ssh'
        $KeyFile = Join-Path -Path $folder -ChildPath 'nexusfleet_ed25519'
        if (-not (Test-Path -LiteralPath $KeyFile)) {
            $null = New-Item -ItemType Directory -Path $folder -Force
            $output = & ssh-keygen -q -t ed25519 -N '' -C 'nexusfleet' -f $KeyFile 2>&1
            if ($LASTEXITCODE -ne 0) {
                throw "ssh-keygen could not make NexusFleet's key $KeyFile`: $($output -join ' ')"
            }
        }
    }

    $publicFile = "$KeyFile.pub"
    if (Test-Path -LiteralPath $publicFile) {
        $publicKey = (Get-Content -LiteralPath $publicFile -TotalCount 1).Trim()
    }
    else {
        # -P '': never ask for a passphrase; a key with one fails here instead of waiting.
        $output = & ssh-keygen -y -P '' -f $KeyFile 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "Cannot read the public key of $KeyFile (a key with a passphrase cannot be used): $($output -join ' '). Fix: put the public key next to it as $publicFile."
        }
        $publicKey = "$(@($output)[0])".Trim()
    }

    if ($publicKey -notmatch '^(ssh-|ecdsa-)\S+ \S+') {
        throw "$publicFile does not hold an SSH public key."
    }

    [pscustomobject]@{
        KeyFile   = $KeyFile
        PublicKey = $publicKey
    }
}
