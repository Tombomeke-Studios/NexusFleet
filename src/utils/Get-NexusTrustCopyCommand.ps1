function Get-NexusTrustCopyCommand {
    <#
    .SYNOPSIS
    Returns the command that copies the files of Export-NexusOrchestratorTrust to the NexusInfra server.

    .DESCRIPTION
    Text for the guided setup to show; NexusFleet does not run it. With ControlPlane (where NexusInfra's .env is, K23)
    it is complete: Copy-Item for a .env on this computer, scp for one on the server. Else it is an example to fill in.

    .PARAMETER Config
    The configuration (Get-NexusConfig).

    .PARAMETER Folder
    The folder with the two files.

    .EXAMPLE
    Get-NexusTrustCopyCommand -Config $config -Folder $folder
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [hashtable]$Config,

        [Parameter(Mandatory)]
        [string]$Folder
    )

    $place = $Config.ControlPlane
    if ($place.EnvFile -and -not $place.Host) {
        return "Copy-Item '$Folder/*' '$(Split-Path -Path $place.EnvFile -Parent)'"
    }
    if ($place.EnvFile) {
        # The path is on a Linux server: cut it by hand, because Split-Path writes backslashes on Windows.
        $target = "$($place.User)@$($place.Host):$($place.EnvFile -replace '/[^/]*$', '/')"
        $key = if ($place.KeyFile) { " -i '$($place.KeyFile)'" } else { '' }
        return "scp -P $($place.Port)$key '$Folder/nexusfleet-ca.pem' '$Folder/docker-compose.override.yml' '$target'"
    }
    "scp '$Folder/nexusfleet-ca.pem' '$Folder/docker-compose.override.yml' <user>@<NexusInfra server>:<folder of docker-compose.yml>/"
}
