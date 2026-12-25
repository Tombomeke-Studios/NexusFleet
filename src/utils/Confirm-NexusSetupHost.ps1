function Confirm-NexusSetupHost {
    <#
    .SYNOPSIS
    Checks one machine for the guided setup until it passes, preparing a fresh one when the user wants that.

    .DESCRIPTION
    Part of step 4 of Start-NexusFleetSetup. Runs Test-NexusHost and shows every failed check with its Fix: sentence;
    the user can try again or skip the machine. When only the key or sudo is missing, the machine is freshly installed
    and NexusFleet can prepare it with the user's password (K24). Not with -WhatIf (inherited from the setup, #280).

    Returns the NexusFleet.Host when it passed, or nothing when it was skipped.

    .PARAMETER Entry
    The machine's answers (Read-NexusSetupHost). When NexusFleet's own key is used, its keyFile is filled in.

    .PARAMETER Config
    The configuration (Get-NexusConfig).

    .PARAMETER RunContext
    The run of the setup, whose log must never show the password.

    .PARAMETER Login
    A hashtable that keeps the login password under Password between machines, so it is asked once. The caller starts
    with an empty one; it only lives as long as the setup.

    .EXAMPLE
    $login = @{}
    $hostInfo = Confirm-NexusSetupHost -Entry $entry -Config $config -RunContext $run -Login $login
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [hashtable]$Entry,

        [Parameter(Mandatory)]
        [hashtable]$Config,

        [Parameter(Mandatory)]
        [PSTypeName('NexusFleet.RunContext')]
        [pscustomobject]$RunContext,

        [Parameter(Mandatory)]
        [hashtable]$Login
    )

    $hostInfo = (ConvertTo-NexusHostList -Entry @($Entry) -AgentPort (Get-NexusAgentPort -Config $Config) -AgentScheme (Get-NexusAgentScheme -Config $Config)).Hosts[0]

    # A machine prepared before took NexusFleet's own key: use it when no key file was given.
    if (-not $hostInfo.KeyFile) {
        $readiness = Get-NexusHostReadiness -HostInfo $hostInfo -Config $Config
        if ($readiness.KeyFile) {
            $hostInfo.KeyFile = $readiness.KeyFile
            $Entry.keyFile = $readiness.KeyFile
        }
    }

    $next = 'retry'
    while ($next -in 'retry', 'prepare') {
        if ($next -eq 'prepare') {
            # Preparing changes the machine (its authorized_keys, a sudoers file): not under -WhatIf (#280).
            if (-not $PSCmdlet.ShouldProcess($hostInfo.Name, "Prepare for NexusFleet: add the key, sudo without a password for $($hostInfo.User)")) {
                Write-NexusSetupMessage -Message "  $($hostInfo.Name) is not prepared (-WhatIf), so it cannot pass the checks and is left out."
                return
            }
            if (-not $Login.Password) {
                $Login.Password = Read-NexusAnswer -Prompt "Password of $($hostInfo.User) on $($hostInfo.Address)" -AsSecureString
                if ($Login.Password) { Add-NexusLogSecret -Context $RunContext -Secret ([System.Net.NetworkCredential]::new('', $Login.Password).Password) }
            }
            $key = if ($hostInfo.KeyFile) { Get-NexusSshKey -KeyFile $hostInfo.KeyFile } else { Get-NexusSshKey }
            $hostInfo.KeyFile = $key.KeyFile
            $Entry.keyFile = $key.KeyFile
            Write-NexusSetupMessage -Message "  Preparing $($hostInfo.Name) ..."
            $prepared = Invoke-NexusHostBootstrap -HostInfo $hostInfo -Config $Config -Password $Login.Password -PublicKey $key.PublicKey
            if ($prepared.Success) {
                Write-NexusSetupMessage -Message "  Prepared: $($prepared.Detail)."
            }
            else {
                Write-NexusSetupMessage -Message "  Could not prepare it: $($prepared.Error)"
                # A wrong password is asked again the next time.
                $Login.Password = $null
            }
        }
        Write-NexusSetupMessage -Message "  Checking $($hostInfo.Name) ($($hostInfo.Address)) ..."
        $check = Test-NexusHost -InputObject $hostInfo
        if ($check.Success) {
            Write-NexusSetupMessage -Message '  All checks passed.'
            return $hostInfo
        }
        $failed = @($check.Checks | Where-Object Status -EQ 'Fail')
        foreach ($item in $failed) {
            Write-NexusSetupMessage -Message "  FAILED  $($item.Name): $($item.Detail)"
        }
        if ($failed.Count -eq 0) {
            Write-NexusSetupMessage -Message "  FAILED  $($check.Error)"
        }
        # Only the key or sudo missing: a freshly installed machine, which NexusFleet can prepare itself.
        $fresh = $failed.Count -gt 0 -and -not @($failed | Where-Object Name -NotIn 'SshAuth', 'Sudo')
        if ($fresh) {
            Write-NexusSetupMessage -Message "  This looks like a freshly installed machine. NexusFleet can prepare it with the password of $($hostInfo.User): it puts its key on it and lets $($hostInfo.User) use sudo without a password. The password is not stored."
            $next = Read-NexusAnswer -Prompt 'Prepare it now, try again, or skip this machine' -Choice 'prepare', 'retry', 'skip' -Default 'prepare'
        }
        else {
            $next = Read-NexusAnswer -Prompt 'Fix it and try again, or skip this machine' -Choice 'retry', 'skip' -Default 'retry'
        }
    }
}
