function Export-NexusOrchestratorTrust {
    <#
    .SYNOPSIS
    Writes the two files that make NexusInfra trust the certificates of the nodes, ready to copy to its server.

    .DESCRIPTION
    With Agent.Proxy.Tls NexusInfra's orchestrator must trust the NexusFleet CA (K34, docs/security.md). It needs
    nexusfleet-ca.pem (the public certificate, no secret) and a docker-compose.override.yml that hands it to the
    orchestrator, both next to NexusInfra's docker-compose.yml. This writes them to the folder for-nexusinfra in the
    user folder and returns that folder. The CA is made when there is none yet.

    .EXAMPLE
    $folder = Export-NexusOrchestratorTrust
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()

    $folder = Join-Path -Path (Get-NexusUserFolder) -ChildPath 'for-nexusinfra'
    $null = New-Item -Path $folder -ItemType Directory -Force
    $null = Export-NexusFleetCertificate -Path (Join-Path -Path $folder -ChildPath 'nexusfleet-ca.pem')

    $override = @'
# NexusFleet: the orchestrator trusts the NexusFleet CA, for TLS to the agent proxies (docs/security.md).
services:
  orchestrator:
    environment:
      - NODE_EXTRA_CA_CERTS=/etc/nexusfleet/nexusfleet-ca.pem
    volumes:
      - ./nexusfleet-ca.pem:/etc/nexusfleet/nexusfleet-ca.pem:ro
'@ -replace "`r", ''
    Set-Content -LiteralPath (Join-Path -Path $folder -ChildPath 'docker-compose.override.yml') -Value "$override`n" -NoNewline
    $folder
}
