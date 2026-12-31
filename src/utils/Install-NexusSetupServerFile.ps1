function Install-NexusSetupServerFile {
    <#
    .SYNOPSIS
    Offers, in the guided setup, to put the TLS files on the NexusInfra server, and does it after a yes.

    .DESCRIPTION
    Part of Set-NexusSetupProtection (K55), only when NexusFleet already reaches that server over ssh. It says what will
    happen and asks first: the broker and the panel are gone for a moment. After it worked, the files on this computer
    are deleted, because the broker's private key is one of them.

    Returns 'yes' when the files are in place, 'no' when the user wants to do it by hand or when it failed. A failure is
    shown with its Fix:, and does not stop the setup.

    .PARAMETER Config
    The configuration (Get-NexusConfig).

    .PARAMETER Folder
    The folder with the files.

    .EXAMPLE
    $done = Install-NexusSetupServerFile -Config $config -Folder $folder
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [hashtable]$Config,

        [Parameter(Mandatory)]
        [string]$Folder
    )

    $server = "$($Config.ControlPlane.User)@$($Config.ControlPlane.Host)"
    Write-NexusSetupMessage -Message "  For that, a few files must be on the NexusInfra server. NexusFleet can put them there itself ($server), next to NexusInfra's docker-compose.yml."
    Write-NexusSetupMessage -Message '  The broker and the panel then start again: they are gone for about a minute. The game servers keep running. If it does not work, everything is put back.'
    $answer = Read-NexusAnswer -Prompt 'Let NexusFleet do that now' -Choice 'yes', 'no' -Default 'yes'
    if ($answer -eq 'no') {
        return 'no'
    }

    try {
        Install-NexusServerFile -Config $Config -Folder $Folder
    }
    catch {
        Write-NexusSetupMessage -Message "  $($_.Exception.Message)"
        Write-NexusSetupMessage -Message '  You can also do it by hand:'
        return 'no'
    }
    Remove-Item -LiteralPath $Folder -Recurse -Force
    Write-NexusSetupMessage -Message '  Done. Waiting until NexusInfra answers again...'
    if (-not (Wait-NexusPanel)) {
        Write-NexusSetupMessage -Message "  NexusInfra does not answer yet. Look at it on that server: docker logs nexusinfra-orchestrator"
    }
    'yes'
}
