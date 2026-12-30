function Export-NexusFleetCertificate {
    <#
    .SYNOPSIS
    Writes the public certificate of the NexusFleet CA to a file, for the orchestrator to trust (TLS to the agent proxy).

    .DESCRIPTION
    With Agent.Proxy.Tls.Enabled (K34) every node's agent proxy serves https with a certificate signed by the NexusFleet
    CA. NexusInfra's orchestrator calls the agents with Node's fetch, which only trusts a CA it is told about: give it
    the file this cmdlet writes, through NODE_EXTRA_CA_CERTS (docs/security.md shows the docker-compose.override.yml).
    Do that before the first installation with TLS, or the orchestrator cannot reach the nodes.

    The CA is made the first time (an ECDSA P-256 key, valid for 10 years), in the folder tls of your NexusFleet user
    folder. Its private key never leaves that folder (K43): the file written here holds only the public certificate
    (PEM), which is no secret. An existing file is replaced. Supports -WhatIf.

    With -ServerFolder it writes everything the NexusInfra server needs, also for TLS on its broker (Broker.Tls, K53):
    the certificate, a docker-compose.override.yml, and the folder broker-tls with the broker's own certificate and
    private key. Copy them next to NexusInfra's docker-compose.yml (docs/security.md); the key is a secret, so delete the
    folder here afterwards. The broker's certificate is valid for five years.

    .PARAMETER Path
    The file to write, e.g. ./nexusfleet-ca.pem. A missing folder is created.

    .PARAMETER ServerFolder
    The folder to write the files for the NexusInfra server in, e.g. ./for-nexusinfra.

    .PARAMETER BrokerHost
    With -ServerFolder: the broker's address as the nodes use it. Default: Broker.Host of the config.

    .EXAMPLE
    Export-NexusFleetCertificate -Path ./nexusfleet-ca.pem

    Makes the CA when there is none yet, and writes its certificate next to you; copy it to the NexusInfra server.

    .EXAMPLE
    Export-NexusFleetCertificate -Path /opt/nexusinfra/community/nexusfleet-ca.pem | Select-Object Thumbprint, NotAfter

    On the NexusInfra server itself: writes the file next to the compose file, and shows the fingerprint (SHA-256) to
    compare with the certificate of a node.

    .EXAMPLE
    Export-NexusFleetCertificate -ServerFolder ./for-nexusinfra

    Writes every file the NexusInfra server needs for TLS to the nodes and to the broker.

    .INPUTS
    None.

    .OUTPUTS
    NexusFleet.CaCertificate
    Path (the file or the folder), Subject, Thumbprint (SHA-256, lower-case hex) and NotAfter (UTC) of the CA.

    .NOTES
    The CA lives in <user folder>/tls: nexusfleet-ca.pem (public) and the key (Windows: nexusfleet-ca.key.clixml,
    DPAPI; Linux and macOS: nexusfleet-ca.key, mode 600). Keep a backup of that folder: a new CA means a new file
    for the orchestrator and a new certificate for every node.
    Logs: logs/<RunId>/run.log in your NexusFleet user folder, a line with the file and the CA's fingerprint.

    .LINK
    https://github.com/Tombomeke-Studios/NexusFleet/blob/dev/docs/user-guide.md#export-nexusfleetcertificate

    .LINK
    about_NexusFleet

    .LINK
    Install-NexusNode
    #>
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Certificate')]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory, ParameterSetName = 'Certificate')]
        [ValidateNotNullOrEmpty()]
        [string]$Path,

        [Parameter(Mandatory, ParameterSetName = 'Server')]
        [ValidateNotNullOrEmpty()]
        [string]$ServerFolder,

        [Parameter(ParameterSetName = 'Server')]
        [ValidatePattern('^[A-Za-z0-9]([A-Za-z0-9.:-]*[A-Za-z0-9])?$')]
        [string]$BrokerHost
    )

    $config = Get-NexusConfig
    $run = Initialize-NexusRunContext -LogRoot $config.Log.Directory -KeepRuns $config.Log.KeepRuns
    $forServer = $PSCmdlet.ParameterSetName -eq 'Server'
    $target = $Path
    $action = 'Write the certificate of the NexusFleet CA (made the first time)'
    if ($forServer) {
        $target = $ServerFolder
        $action = 'Write the TLS files for the NexusInfra server'
        if (-not $BrokerHost) {
            $BrokerHost = $config.Broker.Host
        }
        if (Test-NexusLoopbackHost -Name $BrokerHost) {
            $message = "The broker's certificate must be for the address the nodes reach it on, not $BrokerHost. Fix: pass -BrokerHost, or set Broker.Host in the config."
            $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                    [System.ArgumentException]::new($message), 'NexusFleet.BrokerHostLoopback', 'InvalidArgument', $BrokerHost))
        }
    }
    $fullPath = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($target)
    if (-not $PSCmdlet.ShouldProcess($fullPath, $action)) {
        Write-NexusLog -Context $run -Message "Export of the NexusFleet CA certificate to $fullPath (plan only)"
        return
    }

    $authority = Get-NexusCertificateAuthority -Create
    if ($forServer) {
        $null = Export-NexusServerFile -Folder $fullPath -BrokerHost $BrokerHost
    }
    else {
        $folder = Split-Path -Path $fullPath -Parent
        if ($folder -and -not (Test-Path -Path $folder)) {
            $null = New-Item -Path $folder -ItemType Directory
        }
        Set-Content -LiteralPath $fullPath -Value ($authority.ExportCertificatePem() + "`n") -NoNewline
    }

    $thumbprint = $authority.GetCertHashString([System.Security.Cryptography.HashAlgorithmName]::SHA256).ToLowerInvariant()
    Write-NexusLog -Context $run -Message "Exported the NexusFleet CA certificate ($thumbprint) to $fullPath"
    [pscustomobject]@{
        PSTypeName = 'NexusFleet.CaCertificate'
        Path       = $fullPath
        Subject    = $authority.Subject
        Thumbprint = $thumbprint
        NotAfter   = $authority.NotAfter.ToUniversalTime()
    }
}
