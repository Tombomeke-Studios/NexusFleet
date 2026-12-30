function Invoke-NexusHostBootstrap {
    <#
    .SYNOPSIS
    Prepares one fresh host for NexusFleet over a password login: the key in authorized_keys, sudo without a password.
    Returns one NexusFleet.BootstrapResult. Never throws.

    .DESCRIPTION
    A freshly installed Ubuntu with SSH on has a user who logs in with a password and may use sudo only with a
    password. Everything else in NexusFleet needs a key and sudo -n. This function closes that gap once per host
    (K24 in docs/ontwerpkeuzes.md), in one ssh connection with the login password (Invoke-NexusHostCommand -Password):

      1. The public key is added to ~/.ssh/authorized_keys of the user (not twice).
      2. sudo without a password:
         - root: nothing to do; when sudo is missing (some minimal images) it is installed with apt-get, because
           every step runs its commands with sudo -n.
         - a user who already may (sudo -n true works): nothing to do.
         - else: the line '<user> ALL=(ALL) NOPASSWD:ALL' goes to /etc/sudoers.d/nexusfleet-<user>, after visudo
           checked it (a broken sudoers file would lock sudo for everyone). The sudo password goes over stdin to
           sudo -S, never on a command line.

    The public key and the sudo password travel as two stdin lines. No password is stored or logged. After this, the
    host passes the SshAuth and Sudo checks of the preflight with the key, and Install-NexusNode can run.

    .PARAMETER HostInfo
    A NexusFleet.Host (Import-NexusInventory, Add-NexusNode). Its KeyFile is the key that is put on the host.

    .PARAMETER Config
    The NexusFleet config (Get-NexusConfig); only Ssh is read.

    .PARAMETER Password
    The login password of the user on the host.

    .PARAMETER SudoPassword
    The user's sudo password. Default: the login password (on Ubuntu they are the same).

    .PARAMETER PublicKey
    The public key line to put on the host, e.g. from Get-NexusSshKey.

    .PARAMETER RunContext
    Optional run context: the outcome is logged in the host's log.

    .EXAMPLE
    $key = Get-NexusSshKey
    Invoke-NexusHostBootstrap -HostInfo $hostInfo -Config (Get-NexusConfig) -Password $password -PublicKey $key.PublicKey
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [PSTypeName('NexusFleet.Host')]
        [pscustomobject]$HostInfo,

        [Parameter(Mandatory)]
        [hashtable]$Config,

        [Parameter(Mandatory)]
        [securestring]$Password,

        [securestring]$SudoPassword,

        [Parameter(Mandatory)]
        [ValidatePattern('^(ssh-|ecdsa-)\S+ \S+')]
        [string]$PublicKey,

        [PSTypeName('NexusFleet.RunContext')]
        [pscustomobject]$RunContext
    )

    if (-not $SudoPassword) {
        $SudoPassword = $Password
    }

    # POSIX sh: the login shell of the user runs it. Line 1 of stdin is the key, line 2 the sudo password. It prints
    # key=... and sudo=... facts; a problem goes to stderr with an exit code of its own.
    $script = @'
IFS= read -r key || exit 90
IFS= read -r pw || pw=''
umask 077
mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh" && touch "$HOME/.ssh/authorized_keys" && chmod 600 "$HOME/.ssh/authorized_keys" || { echo "cannot write $HOME/.ssh/authorized_keys" >&2; exit 91; }
if grep -qxF "$key" "$HOME/.ssh/authorized_keys"; then echo "key=present"
else
  # A last line without a line break would become one line with the new key, and both keys would stop working (#323).
  if [ -n "$(tail -c 1 "$HOME/.ssh/authorized_keys")" ]; then echo >> "$HOME/.ssh/authorized_keys"; fi
  printf '%s\n' "$key" >> "$HOME/.ssh/authorized_keys" && echo "key=added"
fi
if [ "$(id -u)" = 0 ]; then
  if command -v sudo >/dev/null 2>&1; then echo "sudo=present"; exit 0; fi
  export DEBIAN_FRONTEND=noninteractive
  if apt-get -o DPkg::Lock::Timeout=120 update -q >/dev/null 2>&1 && apt-get -o DPkg::Lock::Timeout=120 install -y -q sudo >/dev/null 2>&1; then echo "sudo=installed"; exit 0; fi
  echo "sudo is not installed and apt-get could not install it" >&2; exit 92
fi
if sudo -n true 2>/dev/null; then echo "sudo=present"; exit 0; fi
command -v sudo >/dev/null 2>&1 || { echo "sudo is not installed; log in as root once to prepare this host" >&2; exit 93; }
user=$(id -un)
tmp=$(mktemp) || exit 94
printf '%s ALL=(ALL) NOPASSWD:ALL\n' "$user" > "$tmp"
if printf '%s\n' "$pw" | sudo -S -p '' sh -c "visudo -cqf '$tmp' && install -m 440 -o root -g root '$tmp' /etc/sudoers.d/nexusfleet-$user" 2>/dev/null; then
  rm -f "$tmp"; echo "sudo=configured"; exit 0
fi
rm -f "$tmp"
echo "sudo refused: the sudo password is wrong, or $user may not use sudo at all" >&2; exit 95
'@

    $ssh = Get-NexusSshParameter -HostInfo $HostInfo -Config $Config
    $keyLine = [System.Net.NetworkCredential]::new('', $PublicKey).SecurePassword

    $outcome = $null
    $problem = $null
    try {
        $result = Invoke-NexusHostCommand @ssh -Command $script -Secret $keyLine, $SudoPassword -Password $Password
        $facts = ConvertFrom-NexusFactLine -Text $result.StdOut
        if ($result.TransportFailed) {
            $problem = if ($result.StdErr -match 'Permission denied') {
                "the host refused the password for $($HostInfo.User). Fix: check the user name and the password; the host must allow password logins (PasswordAuthentication yes in /etc/ssh/sshd_config, the default on Ubuntu Server)."
            }
            else {
                "cannot reach $($HostInfo.Address):$($HostInfo.Port) over ssh: $($result.StdErr)"
            }
        }
        elseif (-not $result.Succeeded) {
            $problem = "could not prepare $($HostInfo.Name) (exit $($result.ExitCode)): $(($result.StdErr | Select-Object -Last 2) -join ' ')"
        }
        else {
            $outcome = $facts
        }
    }
    catch {
        $problem = "preparing $($HostInfo.Name) failed unexpectedly: $($_.Exception.Message)"
    }

    $changed = $outcome -and ($outcome.key -eq 'added' -or $outcome.sudo -in 'configured', 'installed')
    $detail = if ($outcome) {
        $keyText = if ($outcome.key -eq 'added') { 'key added' } else { 'key was already there' }
        $sudoText = switch ($outcome.sudo) {
            'configured' { "sudo without a password set up (/etc/sudoers.d/nexusfleet-$($HostInfo.User))" }
            'installed' { 'sudo installed' }
            default { 'sudo without a password was already possible' }
        }
        "$keyText; $sudoText"
    }

    if ($RunContext) {
        $level = if ($problem) { 'Error' } else { 'Info' }
        $message = if ($problem) { $problem } else { $detail }
        Write-NexusLog -Context $RunContext -HostName $HostInfo.Name -Step 'Bootstrap' -Level $level -Message $message
    }

    [pscustomobject]@{
        PSTypeName = 'NexusFleet.BootstrapResult'
        Host       = $HostInfo.Name
        Address    = $HostInfo.Address
        Success    = -not $problem
        Changed    = [bool]$changed
        Detail     = $detail
        Error      = $problem
    }
}
