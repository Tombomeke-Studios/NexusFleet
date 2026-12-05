function Get-NexusHostReadiness {
    <#
    .SYNOPSIS
    Asks one host, in one quick ssh call, whether NexusFleet can work on it already, or whether it must be prepared
    first (Invoke-NexusHostBootstrap). Never throws.

    .DESCRIPTION
    Add-NexusNode and the guided setup call this before the installation, to see a fresh host (K24). One ssh call,
    sudo -n true, with the key, and the answer is one of:

      Ready        the key works and sudo needs no password: nothing to prepare.
      NeedsKey     the host answered but refused the key: it does not know NexusFleet's key yet.
      NeedsSudo    the key works, but sudo asks for a password (or is missing).
      Unreachable  no answer at all; preparing cannot help, the preflight of Install-NexusNode reports it.

    A host without a KeyFile is first tried with ssh's own keys. When it refuses those and NexusFleet's own key
    (Get-NexusSshKey, in the user folder) exists, that key is tried too: a host prepared before took that one. The
    key that worked is returned as KeyFile, so the caller can use it for the installation.

    .PARAMETER HostInfo
    A NexusFleet.Host.

    .PARAMETER Config
    The NexusFleet config (Get-NexusConfig); only Ssh is read.

    .EXAMPLE
    (Get-NexusHostReadiness -HostInfo $hostInfo -Config (Get-NexusConfig)).State

    Returns e.g. NeedsSudo for a freshly installed Ubuntu whose user has NexusFleet's key but no sudo rule yet.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [PSTypeName('NexusFleet.Host')]
        [pscustomobject]$HostInfo,

        [Parameter(Mandatory)]
        [hashtable]$Config
    )

    $ask = {
        param([pscustomobject]$Target, [hashtable]$Settings)
        $ssh = Get-NexusSshParameter -HostInfo $Target -Config $Settings
        $result = Invoke-NexusHostCommand @ssh -Command 'sudo -n true'
        if ($result.Succeeded) { 'Ready' }
        elseif ($result.TransportFailed -and "$($result.StdErr)" -match 'Permission denied') { 'NeedsKey' }
        elseif ($result.TransportFailed) { 'Unreachable' }
        else { 'NeedsSudo' }
    }

    $keyFile = $HostInfo.KeyFile
    $state = 'Unreachable'
    try {
        $state = & $ask $HostInfo $Config
        if ($state -eq 'NeedsKey' -and -not $HostInfo.KeyFile) {
            $ownKey = Join-Path -Path (Join-Path -Path (Get-NexusUserFolder) -ChildPath 'ssh') -ChildPath 'nexusfleet_ed25519'
            if (Test-Path -LiteralPath $ownKey) {
                $withOwnKey = $HostInfo.PSObject.Copy()
                $withOwnKey.KeyFile = $ownKey
                $second = & $ask $withOwnKey $Config
                if ($second -ne 'NeedsKey') {
                    $state = $second
                    $keyFile = $ownKey
                }
            }
        }
    }
    catch {
        Write-Verbose "Could not ask $($HostInfo.Name) whether it is ready: $($_.Exception.Message)"
    }

    [pscustomobject]@{
        Host    = $HostInfo.Name
        State   = $state
        KeyFile = $keyFile
    }
}
