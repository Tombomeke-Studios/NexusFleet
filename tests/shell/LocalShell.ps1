# Shared by the shell tests (not a test file itself): runs the scripts NexusFleet sends to a host for real, in bash on
# this computer, with a small fake docker and sudo in front of the PATH. A mock only sees the text of a script; here a
# wrong order, a wrong quote or a lost file shows up. Linux only (the hosts are Linux too).
# Every path a script changes must be inside the test's folder: a test sets the config's Linux paths (EnvFile, the
# proxy's files) to it, because the fake sudo runs the command as you.

function Initialize-LocalShell {
    # Makes the folder of one test: bin/ with the fake programs, containers/ with one file per container.
    param([string]$Path)
    $bin = Join-Path -Path $Path -ChildPath 'bin'
    $null = New-Item -Path $bin, (Join-Path -Path $Path -ChildPath 'containers') -ItemType Directory -Force

    # A container is a file: running=<yes|no>, image=, and label lines. The file fail holds a docker command that must
    # fail (stop, rename, run). exec runs the command here, so every "container" shares this computer's /tmp.
    $docker = @'
#!/bin/bash
root='@ROOT@'
all="$root/containers"
if [ -f "$root/fail" ] && [ "$1" = "$(cat "$root/fail")" ]; then echo "fake docker: $1 refused" >&2; exit 1; fi
case "$1" in
    ps|pull|port|image) exit 0 ;;
    compose)
        # Every compose command is a line in compose.log. The files: nocompose = nothing runs from this folder,
        # composefail = "up" refuses once the override is there, notls = the broker never listens with TLS.
        echo "$(ls -A | tr '\n' ' ')| $*" >> "$root/compose.log"
        case "$2" in
            version) exit 0 ;;
            ps) [ -f "$root/nocompose" ] || echo abc123 ;;
            up) if [ -f "$root/composefail" ] && [ -f docker-compose.override.yml ]; then echo 'port 5671 is already allocated' >&2; exit 1; fi ;;
            exec) [ ! -f "$root/notls" ] ;;
            logs) echo 'the broker says why' ;;
        esac ;;
    exec) shift 2; exec "$@" ;;
    inspect)
        shift
        format=''
        if [ "$1" = '--format' ]; then format=$2; shift 2; fi
        [ -f "$all/$1" ] || { echo "Error: No such object: $1" >&2; exit 1; }
        if [[ "$format" =~ Labels\ \"([^\"]+)\" ]]; then sed -n "s/^label=${BASH_REMATCH[1]}=//p" "$all/$1"; fi ;;
    rm)
        shift 2
        code=0
        for name in "$@"; do
            if [ -f "$all/$name" ]; then rm "${all:?}/${name:?}"; else code=1; fi
        done
        exit $code ;;
    stop) sed -i 's/^running=.*/running=no/' "$all/$2" ;;
    start) sed -i 's/^running=.*/running=yes/' "$all/$2" ;;
    rename) [ ! -e "$all/$3" ] && mv "$all/$2" "$all/$3" ;;
    run)
        shift
        labels=''
        while [ $# -gt 0 ]; do
            case "$1" in
                --name) name=$2; shift 2 ;;
                --label) labels+="label=$2"$'\n'; shift 2 ;;
                --restart|--env-file|--network|-p|-v) shift 2 ;;
                -d|--add-host=*) shift ;;
                *) image=$1; shift ;;
            esac
        done
        printf 'running=yes\nimage=%s\n%s' "$image" "$labels" > "$all/$name" ;;
    *) echo "the fake docker does not know: $*" >&2; exit 64 ;;
esac
'@

    # sudo -n <command>: just the command. The file nosudo makes it refuse, as for a user who needs a password.
    $sudo = @'
#!/bin/bash
if [ -f '@ROOT@/nosudo' ]; then echo 'sudo: a password is required' >&2; exit 1; fi
if [ "$1" = '-n' ]; then shift; fi
exec "$@"
'@
    foreach ($program in @{ Name = 'docker'; Text = $docker }, @{ Name = 'sudo'; Text = $sudo }) {
        Add-LocalProgram -Path $Path -Name $program.Name -Text $program.Text.Replace('@ROOT@', $Path)
    }
}

function Add-LocalProgram {
    # An executable script in the test's bin/, found before the real program of that name.
    param([string]$Path, [string]$Name, [string]$Text)
    $file = Join-Path -Path $Path -ChildPath "bin/$Name"
    [System.IO.File]::WriteAllText($file, $Text.Replace("`r`n", "`n"))
    [System.IO.File]::SetUnixFileMode($file, [System.IO.UnixFileMode]'UserRead, UserWrite, UserExecute')
}

function Add-LocalContainer {
    param([string]$Path, [string]$Name)
    Set-Content -LiteralPath (Join-Path -Path $Path -ChildPath "containers/$Name") -Value "running=yes`nimage=old"
}

function Get-LocalContainer {
    # The lines of a container's file, or nothing when it does not exist.
    param([string]$Path, [string]$Name)
    $file = Join-Path -Path $Path -ChildPath "containers/$Name"
    if (Test-Path -LiteralPath $file) { Get-Content -LiteralPath $file }
}

function Get-LocalConfig {
    # The module's config, with every path on the host inside the test's folder.
    param([object]$Module, [string]$Path)
    $config = & $Module { Get-NexusConfig }
    $config.Agent.EnvFile = "$Path/etc/agent.env"
    $config.Agent.CaFile = "$Path/etc/nexusfleet-ca.pem"
    $config.PortainerAgent.EnvFile = "$Path/etc/portainer.env"
    $config.Agent.Proxy.ConfigFile = "$Path/etc/Caddyfile"
    $config.Agent.Proxy.Tls.CertificateFile = "$Path/etc/agent.crt"
    $config.Agent.Proxy.Tls.KeyFile = "$Path/etc/agent.key"
    $config.ControlPlane.Host = 'cp.example.com'
    $config.ControlPlane.User = 'admin'
    $config
}

function Invoke-LocalShellCommand {
    # What Invoke-NexusHostCommand does over ssh, here: bash runs the command, -Secret arrives as lines on stdin. HOME
    # is the test's folder, so ~/.ssh is never your own.
    param([string]$Path, [string]$Command, [securestring[]]$Secret)
    $lines = foreach ($item in $Secret) { [System.Net.NetworkCredential]::new('', $item).Password + "`n" }
    $bytes = [System.Text.Encoding]::UTF8.GetBytes(-join $lines)
    $output = $bytes | & env "PATH=$Path/bin:$env:PATH" "HOME=$Path" bash -c $Command 2>&1
    $code = $LASTEXITCODE
    [pscustomobject]@{
        PSTypeName = 'NexusFleet.CommandResult'; HostName = 'local'; ExitCode = $code
        StdOut = @($output | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] }) -join "`n"
        StdErr = @($output | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] }) -join "`n"
        Succeeded = $code -eq 0; TransportFailed = $code -eq 255
    }
}
