function Get-NexusServerFileCommand {
    <#
    .SYNOPSIS
    Returns the commands that put the files of Export-NexusFleetCertificate -ServerFolder on the NexusInfra server.

    .DESCRIPTION
    Text for the guided setup to show; NexusFleet does not run it. With ControlPlane (where NexusInfra's .env is, K23)
    Copy is complete: Copy-Item for a .env on this computer, scp for one on the server. Else it is an example to fill in.
    Apply runs on the server, in the folder of docker-compose.yml.

    .PARAMETER Config
    The configuration (Get-NexusConfig).

    .PARAMETER Folder
    The folder with the files.

    .EXAMPLE
    $commands = Get-NexusServerFileCommand -Config $config -Folder $folder
    $commands.Copy
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [hashtable]$Config,

        [Parameter(Mandatory)]
        [string]$Folder
    )

    $place = $Config.ControlPlane
    $files = "'$Folder/nexusfleet-ca.pem' '$Folder/docker-compose.override.yml' '$Folder/broker-tls'"
    if ($place.EnvFile -and -not $place.Host) {
        $copy = "Copy-Item -Recurse '$Folder/*' '$(Split-Path -Path $place.EnvFile -Parent)'"
    }
    elseif ($place.EnvFile) {
        # The path is on a Linux server: cut it by hand, because Split-Path writes backslashes on Windows.
        $target = "$($place.User)@$($place.Host):$($place.EnvFile -replace '/[^/]*$', '/')"
        $key = if ($place.KeyFile) { " -i '$($place.KeyFile)'" } else { '' }
        $copy = "scp -r -P $($place.Port)$key $files '$target'"
    }
    else {
        $copy = "scp -r $files <user>@<NexusInfra server>:<folder of docker-compose.yml>/"
    }
    [pscustomobject]@{
        Copy  = $copy
        Apply = 'chmod 700 broker-tls && chmod 644 broker-tls/* && docker compose up -d'
    }
}
