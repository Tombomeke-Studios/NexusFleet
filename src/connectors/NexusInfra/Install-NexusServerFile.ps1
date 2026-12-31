function Install-NexusServerFile {
    <#
    .SYNOPSIS
    Puts the TLS files on the NexusInfra server and starts the broker and the orchestrator again with them.

    .DESCRIPTION
    Does over ssh what docs/security.md tells an administrator to do by hand (K55): copies the files of
    Export-NexusServerFile next to NexusInfra's docker-compose.yml, and lets docker compose start only those two services
    again. The guided setup calls it, after the user said yes. It needs ControlPlane in the config: the place of
    NexusInfra's .env, on a server NexusFleet reaches over ssh.

    Nothing is changed when the server is not as expected: no docker-compose.yml there, NexusInfra not running from that
    folder, a docker-compose.override.yml that somebody else made, or a COMPOSE_FILE that leaves the override out.
    When the new files do not work, the old situation is put back and the two services start as they were.

    The files travel over stdin, because one of them is the broker's private key.

    Throws NexusFleet.ServerFilesFailed with a Fix:.

    .PARAMETER Config
    The config (Get-NexusConfig).

    .PARAMETER Folder
    The folder with the files (Export-NexusServerFile).

    .EXAMPLE
    Install-NexusServerFile -Config $config -Folder $folder
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [hashtable]$Config,

        [Parameter(Mandatory)]
        [string]$Folder
    )

    $place = $Config.ControlPlane
    $machine = [pscustomobject]@{ Name = 'control-plane'; Address = $place.Host; Port = $place.Port; User = $place.User; KeyFile = $place.KeyFile }
    $ssh = Get-NexusSshParameter -HostInfo $machine -Config $Config

    # One line of base64 per file, in the order the script reads them.
    $files = foreach ($name in 'nexusfleet-ca.pem', 'docker-compose.override.yml', 'broker-tls/tls.conf', 'broker-tls/broker.crt', 'broker-tls/broker.key') {
        $bytes = [System.IO.File]::ReadAllBytes((Join-Path -Path $Folder -ChildPath $name))
        [System.Net.NetworkCredential]::new('', [Convert]::ToBase64String($bytes)).SecurePassword
    }

    $script = @'
set -eu
IFS= read -r ca; IFS= read -r override; IFS= read -r conf; IFS= read -r crt; IFS= read -r key
if ! cd {Directory} 2>/dev/null; then echo 'that folder does not exist, or this user may not open it' >&2; exit 92; fi
# Without sudo when this user may write here and use docker, else with sudo for everything.
s=''
if [ ! -w . ] || ! docker ps >/dev/null 2>&1; then s='sudo -n'; fi
if ! $s docker compose version >/dev/null 2>&1; then echo 'docker compose cannot be used, not as this user and not with sudo -n' >&2; exit 90; fi
[ -f docker-compose.yml ] || { echo 'there is no docker-compose.yml in that folder' >&2; exit 92; }
[ -n "$($s docker compose ps -q rabbitmq </dev/null)" ] || { echo 'NexusInfra does not run from that folder' >&2; exit 92; }
o=docker-compose.override.yml
if [ -f $o ] && ! grep -q '^# Made by NexusFleet' $o; then echo "there is a $o already, not made by NexusFleet" >&2; exit 93; fi
if $s grep -q '^COMPOSE_FILE=' .env && ! $s grep '^COMPOSE_FILE=' .env | grep -q $o; then echo "COMPOSE_FILE in .env leaves $o out" >&2; exit 93; fi

# What is there now, to put back when it does not work.
old=.nexusfleet-previous
$s rm -rf $old; $s install -d -m 700 $old
for f in $o nexusfleet-ca.pem broker-tls; do if [ -e $f ]; then $s mv $f $old/; fi; done
start() { $s docker compose up -d --no-deps --pull never rabbitmq orchestrator </dev/null; }
undo() {
    trap - EXIT
    # What the broker itself says, now: putting things back makes a new container, and its log starts empty.
    echo 'the last lines of the broker:' >&2
    $s docker compose logs --no-log-prefix --tail 12 rabbitmq </dev/null >&2 || true
    $s rm -rf $o nexusfleet-ca.pem broker-tls
    for f in $o nexusfleet-ca.pem broker-tls; do if [ -e $old/$f ]; then $s mv $old/$f .; fi; done
    $s rm -rf $old
    start >/dev/null 2>&1 || true
    echo 'everything was put back' >&2
    exit 95
}
trap undo EXIT

# The broker's own user in the container must read the key (644); the folder keeps the other users of this server out.
$s install -d -m 700 broker-tls
write() { printf '%s' "$1" | base64 -d | $s tee "$2" >/dev/null; $s chmod 644 "$2"; }
write "$ca" nexusfleet-ca.pem
write "$conf" broker-tls/tls.conf
write "$crt" broker-tls/broker.crt
write "$key" broker-tls/broker.key
write "$override" $o

start >&2
# As the user rabbitmq: this tool makes the file .erlang.cookie when a new broker has none yet, and a file made by root
# would keep the broker itself from starting.
n=0
until $s docker compose exec -T -u rabbitmq rabbitmq rabbitmq-diagnostics -q check_port_listener 5671 </dev/null >/dev/null 2>&1; do
    n=$((n + 1))
    if [ $n -ge {Attempts} ]; then echo 'the broker does not listen on port 5671' >&2; exit 1; fi
    sleep 2
done
trap - EXIT
$s rm -rf $old
'@
    # The .env is on a Linux server: cut its path by hand, because Split-Path writes backslashes on Windows.
    $directory = $place.EnvFile -replace '/[^/]*$', '/'
    $script = $script.Replace('{Directory}', (ConvertTo-NexusShellArgument -Value $directory)).Replace('{Attempts}', '45')

    $result = Invoke-NexusHostCommand @ssh -Command $script.Replace("`r", '') -Secret $files
    if ($result.Succeeded) {
        return
    }

    # Without the progress lines of docker compose (" Container ... Started").
    $reason = ($result.StdErr -split "`n" | Where-Object { $_.Trim() -and $_ -notmatch '^\s*(Container|Network|Volume) ' }) -join "`n"
    $fix = switch ($result.ExitCode) {
        255 { "check that this computer reaches $($place.Host) over ssh as $($place.User)." }
        90 { "let $($place.User) use docker there, or sudo without a password." }
        92 { "ControlPlane.EnvFile ($($place.EnvFile)) must be the .env next to the docker-compose.yml NexusInfra was started with." }
        93 { 'do these steps by hand, so nothing of yours is lost (docs/security.md#tls-to-the-broker).' }
        default { 'the lines above say what docker or the broker did not accept. Solve that and run the setup again.' }
    }
    $message = "The files could not be put on the NexusInfra server $($place.Host): $reason. Fix: $fix"
    $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
            [System.InvalidOperationException]::new($message), 'NexusFleet.ServerFilesFailed', 'InvalidResult', $place.Host))
}
