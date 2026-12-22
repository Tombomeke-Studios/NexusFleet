function Invoke-NexusBrokerCommand {
    <#
    .SYNOPSIS
    Runs rabbitmqctl in NexusInfra's broker container, over ssh on the control plane.

    .DESCRIPTION
    The only place that manages the broker's users (K45). It logs in on the control plane with the ControlPlane
    settings (Host, User, Port, KeyFile, like a node) and runs a short script there. The script first finds out how
    this user may run docker: as itself (group docker), else with sudo -n (sudo without a password, never a prompt).
    Then it checks that the broker container (Broker.ContainerName) exists, and runs the lines of -Script. Those use two
    shell functions: rmq runs rabbitmqctl in the container; rmq_import gives rabbitmqctl import_definitions one JSON
    text (a user with only its password hash, never the password itself; ConvertTo-NexusBrokerPasswordHash), written
    to a file of mode 600 inside the container for that one call and removed right after.

    Why not rabbitmqctl add_user with the password on stdin: in the broker image of the node lab (RabbitMQ 3.x in
    Docker) add_user waited for that input until the time-out (exit 124), also with the line piped inside the
    container. A password hash needs no stdin at all, and the password never reaches the control plane.

    Returns the command result (NexusFleet.CommandResult). Throws with a Fix: sentence when the control plane cannot be
    reached, when docker may not be used there, when the broker container is missing, or when the script fails.

    .PARAMETER Config
    The config (Get-NexusConfig): ControlPlane, Broker.ContainerName and Ssh.

    .PARAMETER Script
    The lines to run after the preparation, using rmq and rmq_import. Values in it must be quoted with
    ConvertTo-NexusShellArgument.

    .PARAMETER Purpose
    What the script does, in a few words, for the error message ("create the broker user nexusfleet-node1").

    .PARAMETER TimeoutSeconds
    How long one rabbitmqctl call may take before it is stopped (timeout, exit 124), so a broker that does not answer
    gives an error instead of a run that never ends. Default: 60.

    .EXAMPLE
    Invoke-NexusBrokerCommand -Config $config -Purpose 'list the broker users' -Script 'rmq list_users --formatter json'

    Returns the users of the broker as JSON in StdOut.

    .NOTES
    Error ids: NexusFleet.ControlPlaneUnreachable, NexusFleet.ControlPlaneDockerDenied, NexusFleet.BrokerContainerNotFound,
    NexusFleet.BrokerCommandFailed. Each message ends with a Fix: sentence.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [hashtable]$Config,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Script,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Purpose,

        [ValidateRange(1, 600)]
        [int]$TimeoutSeconds = 60
    )

    $controlPlane = $Config.ControlPlane
    $machine = [pscustomobject]@{
        Name    = 'control-plane'
        Address = $controlPlane.Host
        Port    = $controlPlane.Port
        User    = $controlPlane.User
        KeyFile = $controlPlane.KeyFile
    }
    $ssh = Get-NexusSshParameter -HostInfo $machine -Config $Config
    $container = ConvertTo-NexusShellArgument -Value $Config.Broker.ContainerName

    # Exit 90 and 91 are this script's own: they tell PowerShell which Fix: to give.
    $full = @"
set -u
c=$container
if docker ps >/dev/null 2>&1; then d='docker'
elif sudo -n docker ps >/dev/null 2>&1; then d='sudo -n docker'
else echo 'docker cannot be used, not as this user and not with sudo -n' >&2; exit 90
fi
if ! `$d inspect "`$c" >/dev/null 2>&1; then echo "there is no container `$c" >&2; exit 91; fi
rmq() { timeout $TimeoutSeconds `$d exec "`$c" rabbitmqctl -q "`$@"; }
rmq_import() { timeout $TimeoutSeconds `$d exec "`$c" sh -c 'f=/tmp/nexusfleet-definitions.json; umask 077; printf "%s" "`$1" > "`$f"; rabbitmqctl -q import_definitions "`$f"; r=`$?; rm -f "`$f"; exit `$r' rmq_import "`$1"; }
$Script
"@
    $result = Invoke-NexusHostCommand @ssh -Command $full
    if ($result.Succeeded) {
        return $result
    }

    $where = "the control plane $($controlPlane.Host)"
    $reason = ($result.StdErr -split "`n" | Where-Object { $_ } | Select-Object -Last 3) -join ' '
    if ($result.TransportFailed) {
        $id = 'NexusFleet.ControlPlaneUnreachable'
        $message = "Could not $Purpose`: cannot reach $where over ssh ($reason). Fix: check that this computer reaches $($controlPlane.Host) over ssh as $($controlPlane.User) (ControlPlane.Host, User, Port, KeyFile)."
    }
    elseif ($result.ExitCode -eq 90) {
        $id = 'NexusFleet.ControlPlaneDockerDenied'
        $message = "Could not $Purpose`: $($controlPlane.User) may not use docker on $where. Fix: add $($controlPlane.User) to the group docker there, or let it use sudo without a password."
    }
    elseif ($result.ExitCode -eq 91) {
        $id = 'NexusFleet.BrokerContainerNotFound'
        $message = "Could not $Purpose`: there is no container $($Config.Broker.ContainerName) on $where. Fix: set Broker.ContainerName to the broker's container (docker ps on the control plane shows it)."
    }
    else {
        $id = 'NexusFleet.BrokerCommandFailed'
        $message = "Could not $Purpose on $where (exit $($result.ExitCode)): $reason. Fix: read the broker's log there (docker logs $($Config.Broker.ContainerName))."
    }
    $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
            [System.InvalidOperationException]::new($message), $id, 'ConnectionError', $controlPlane.Host))
}
