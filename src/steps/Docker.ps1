# Step 10: Docker Engine on the host. The agent is a container, so nothing else works without it.
Register-NexusStep -Name 'Docker' -Order 10 -Description 'Docker Engine installed and running' -Test {
    param($Context)
    # Usable means: the command exists and the daemon answers (with sudo, as every later step uses it).
    $answer = Invoke-NexusStepCommand -Context $Context -Purpose 'check Docker' -AllowFailure `
        -Command 'command -v docker >/dev/null 2>&1 && sudo -n docker info >/dev/null 2>&1'
    $answer.Succeeded
} -Apply {
    param($Context)
    $package = ConvertTo-NexusShellArgument -Value $Context.Config.Docker.Package
    $lockTimeout = $Context.Config.Docker.AptLockTimeoutSeconds
    # Remembered for the Rollback before anything changes, so a failure halfway (installed, but the daemon does not
    # answer) is rolled back too: the package is this run's only when there was no docker command before.
    $before = Invoke-NexusStepCommand -Context $Context -Purpose 'look for Docker' -AllowFailure -Command 'command -v docker >/dev/null 2>&1'
    $Context.State.DockerInstalledByRun = -not $before.Succeeded
    # Say in the log what happens, and why this step may wait: on a fresh VM unattended-upgrades often holds the apt
    # lock for minutes.
    if ($Context.RunContext) {
        $what = if ($Context.State.DockerInstalledByRun) {
            "installing $($Context.Config.Docker.Package) with apt; waits up to $lockTimeout s when another apt " +
            'process (often unattended-upgrades on a fresh VM) holds the lock'
        }
        else {
            'Docker is installed but its daemon does not answer: starting it, nothing is installed'
        }
        Write-NexusLog -Context $Context.RunContext -HostName $Context.HostInfo.Name -Step 'Docker' -Message $what
    }
    # Ubuntu's own package: no extra apt repository or key to trust. DEBIAN_FRONTEND keeps apt from asking
    # questions; the lock time-out waits for unattended-upgrades, which often runs on a fresh VM.
    # Docker that is installed but whose daemon does not answer (stopped, or Docker CE from Docker's own repository) is
    # only started: installing docker.io next to Docker CE would make apt replace it (#249).
    # Hosts without systemd (a container, WSL) have no service manager for Docker: Ubuntu's package ships no init
    # script, so the daemon is started in the background directly. A real VM always takes the systemctl line.
    $script = @"
set -e
if ! command -v docker >/dev/null 2>&1; then
    sudo -n env DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=$lockTimeout update -q
    sudo -n env DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=$lockTimeout install -y -q $package
fi
if [ -d /run/systemd/system ]; then sudo -n systemctl enable --now docker
elif ! sudo -n docker info >/dev/null 2>&1; then sudo -n sh -c 'nohup dockerd >/var/log/dockerd.log 2>&1 &'; fi
for i in 1 2 3 4 5 6 7 8 9 10; do sudo -n docker info >/dev/null 2>&1 && exit 0; sleep 1; done
echo 'Docker was installed but the daemon does not answer' >&2; exit 1
"@
    $null = Invoke-NexusStepCommand -Context $Context -Purpose 'install Docker' -Command $script
} -Rollback {
    param($Context)
    # The runner only rolls back a step this run applied. Even then, remove the package only when this run installed
    # it: Docker that was there before (its daemon only started now) stays, with every container on it.
    if (-not $Context.State.DockerInstalledByRun) {
        if ($Context.RunContext) {
            Write-NexusLog -Context $Context.RunContext -HostName $Context.HostInfo.Name -Step 'Docker' `
                -Message 'Docker was installed before this run: it is left as it is'
        }
        return
    }
    $package = ConvertTo-NexusShellArgument -Value $Context.Config.Docker.Package
    $null = Invoke-NexusStepCommand -Context $Context -Purpose 'remove Docker' `
        -Command "sudo -n env DEBIAN_FRONTEND=noninteractive apt-get remove -y -q $package"
}
