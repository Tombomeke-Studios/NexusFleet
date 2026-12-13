function Get-NexusControlPlaneSecret {
    <#
    .SYNOPSIS
    Reads the agent's secrets from NexusInfra's own .env file, on this computer or on the control plane over ssh.

    .DESCRIPTION
    The three values every node's agent needs (RABBITMQ_USER, RABBITMQ_PASS, INTERNAL_API_TOKEN) are always in
    the file .env of the NexusInfra installation. Reading them there means nobody has to copy, type or store them (K23).

    Where the file is comes from the config section ControlPlane (or -ControlPlane): EnvFile is its path; Host empty
    means it is on this computer, otherwise it is read over ssh with User, Port and KeyFile, like a node. Over ssh the
    file is read with cat, and with sudo -n cat when the user may not read it.

    Returns the broker URL as the nodes reach the broker (Broker.Host, and BROKER_PORT from the .env or Broker.Port)
    and the INTERNAL_API_TOKEN, both as SecureString. Nothing is logged here, and the values never go on a command
    line: they come back as the output of cat.

    .PARAMETER Config
    The config (Get-NexusConfig): Broker, Ssh, and ControlPlane when -ControlPlane is not given.

    .PARAMETER ControlPlane
    Where the .env is, instead of Config.ControlPlane: the guided setup tries a place before it remembers it.

    .EXAMPLE
    $secrets = Get-NexusControlPlaneSecret -Config (Get-NexusConfig)

    .NOTES
    Error ids: NexusFleet.EnvFileNotSet, NexusFleet.EnvFileUnreadable, NexusFleet.EnvFileIncomplete. Each message ends
    with a Fix: sentence.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [hashtable]$Config,

        [hashtable]$ControlPlane
    )

    if (-not $ControlPlane) {
        $ControlPlane = $Config.ControlPlane
    }
    $path = $ControlPlane.EnvFile
    if (-not $path) {
        $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                [System.InvalidOperationException]::new(
                    "NexusFleet does not know where NexusInfra's .env is. Fix: set ControlPlane.EnvFile (Start-NexusFleetSetup asks for it), or store the secrets with Set-NexusAgentSecret."),
                'NexusFleet.EnvFileNotSet', 'ObjectNotFound', $null))
    }

    # 1. The text of the file.
    if (-not $ControlPlane.Host) {
        $where = "$path on this computer"
        # On the control plane itself the installer's .env is root's: Read-NexusLocalFile then tries sudo -n cat.
        $text = Read-NexusLocalFile -Path $path
        $fix = "Fix: check the path (ControlPlane.EnvFile); it is the .env in the folder where NexusInfra's installer put the stack. " +
        'Only root may read it there: run NexusFleet as a user that may use sudo without a password, or let your user read the file.'
    }
    else {
        $where = "$path on $($ControlPlane.Host)"
        $machine = [pscustomobject]@{
            Name    = 'control-plane'
            Address = $ControlPlane.Host
            Port    = $ControlPlane.Port
            User    = $ControlPlane.User
            KeyFile = $ControlPlane.KeyFile
        }
        $ssh = Get-NexusSshParameter -HostInfo $machine -Config $Config
        $quoted = ConvertTo-NexusShellArgument -Value $path
        # cat first; sudo -n only when the user may not read the file itself (the installer's .env is not world-readable).
        $result = Invoke-NexusHostCommand @ssh -Command "cat -- $quoted 2>/dev/null || sudo -n cat -- $quoted"
        $text = if ($result.Succeeded) { $result.StdOut } else { $null }
        $fix = if ($result.TransportFailed) {
            "Fix: check that this computer reaches $($ControlPlane.Host) over ssh as $($ControlPlane.User) (ControlPlane.Host, User, Port, KeyFile)."
        }
        else {
            "Fix: check the path (ControlPlane.EnvFile), and that $($ControlPlane.User) may read it, or may use sudo without a password."
        }
    }
    if (-not $text) {
        $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                [System.IO.IOException]::new("NexusInfra's .env could not be read ($where). $fix"),
                'NexusFleet.EnvFileUnreadable', 'ReadError', $path))
    }

    # 2. The three values the agent needs.
    $values = ConvertFrom-NexusEnvFile -Text $text
    $missing = @('RABBITMQ_USER', 'RABBITMQ_PASS', 'INTERNAL_API_TOKEN' | Where-Object { -not $values[$_] })
    if ($missing.Count -gt 0) {
        $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                [System.InvalidOperationException]::new(
                    "NexusInfra's .env ($where) has no value for $($missing -join ', '). Fix: run NexusInfra's installer once more, which adds them, or store the secrets with Set-NexusAgentSecret."),
                'NexusFleet.EnvFileIncomplete', 'InvalidData', $path))
    }

    # The port the broker is published on, as NexusInfra's compose files read it; else the config's. With Broker.Tls
    # always the config's: BROKER_PORT is the broker's plain port, the TLS port is one the administrator set up (K35).
    $tls = $Config.Broker.Tls -eq $true
    $port = $Config.Broker.Port
    if (-not $tls -and $values['BROKER_PORT'] -match '^\d{1,5}$') {
        $port = [int]$values['BROKER_PORT']
    }
    $password = [System.Net.NetworkCredential]::new('', $values['RABBITMQ_PASS']).SecurePassword
    @{
        RabbitMqUrl      = ConvertTo-NexusBrokerUrl -User $values['RABBITMQ_USER'] -Password $password -BrokerHost $Config.Broker.Host -Port $port -Tls:$tls
        InternalApiToken = [System.Net.NetworkCredential]::new('', $values['INTERNAL_API_TOKEN']).SecurePassword
    }
}
