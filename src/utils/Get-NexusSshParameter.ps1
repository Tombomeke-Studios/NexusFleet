function Get-NexusSshParameter {
    <#
    .SYNOPSIS
    Returns the parameters for Invoke-NexusHostCommand that reach one host, as a hashtable to splat.

    .DESCRIPTION
    Preflight, install and status all talk to a host the same way: the address, port and user come from the inventory
    host, the time-out and the known_hosts file from the config. Building that hashtable in one place keeps the three
    in step: a new ssh setting is added here once.

    A host with a JumpHost (a private network, reached through a bastion) also gets JumpHostName, JumpPort,
    JumpUserName and JumpKeyFile (its JumpKeyFile, else its own KeyFile).

    KeyFile and KnownHostsFile are only added when they are set. Left out, ssh uses its own defaults
    (~/.ssh/id_* and ~/.ssh/known_hosts) instead of an empty path.

    .PARAMETER HostInfo
    A NexusFleet.Host from Import-NexusInventory.

    .PARAMETER Config
    The NexusFleet config (Get-NexusConfig); only Ssh is read.

    .EXAMPLE
    $ssh = Get-NexusSshParameter -HostInfo $hostInfo -Config (Get-NexusConfig)
    Invoke-NexusHostCommand @ssh -Command 'uptime'

    Runs uptime on the host with the settings of the inventory and the config.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [pscustomobject]$HostInfo,

        [Parameter(Mandatory)]
        [hashtable]$Config
    )

    $ssh = @{
        HostName              = $HostInfo.Address
        Port                  = $HostInfo.Port
        UserName              = $HostInfo.User
        ConnectTimeoutSeconds = $Config.Ssh.ConnectTimeoutSeconds
    }
    if ($HostInfo.KeyFile) { $ssh.KeyFile = $HostInfo.KeyFile }
    # A host on a private network, through a jump host. Its key: jumpKeyFile, else the host's own key file.
    $jumpText = if ($HostInfo.PSObject.Properties['JumpHost']) { $HostInfo.JumpHost }
    if ($jumpText) {
        $jump = ConvertFrom-NexusJumpHost -Text $jumpText -DefaultUser $HostInfo.User
        $ssh.JumpHostName = $jump.Address
        $ssh.JumpPort = $jump.Port
        $ssh.JumpUserName = $jump.User
        $jumpKey = if ($HostInfo.PSObject.Properties['JumpKeyFile'] -and $HostInfo.JumpKeyFile) { $HostInfo.JumpKeyFile } else { $HostInfo.KeyFile }
        if ($jumpKey) { $ssh.JumpKeyFile = $jumpKey }
    }
    if ($Config.Ssh.KnownHostsFile) { $ssh.KnownHostsFile = $Config.Ssh.KnownHostsFile }
    if ($Config.Ssh.ServerAliveIntervalSeconds) {
        $ssh.ServerAliveIntervalSeconds = $Config.Ssh.ServerAliveIntervalSeconds
        $ssh.ServerAliveCountMax = $Config.Ssh.ServerAliveCountMax
    }
    $ssh
}
