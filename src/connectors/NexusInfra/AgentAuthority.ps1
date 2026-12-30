# Step 28: NexusInfra trusts the certificate of this node's agent (K54, NexusInfra #608). With TLS (Agent.Proxy.Tls) the
# agent proxy serves a certificate of the NexusFleet CA. This step gives NexusInfra that CA through its API, for this node
# only: no file on its server and no restart. Before the steps that start the agent and its proxy, so the first call that
# goes over https is trusted at once. The certificate of a CA is public, no secret.
# A NexusInfra without this (0.4, no agent-ca in GET /config) has nothing to do here: there an administrator gives it the
# CA by hand (docs/security.md).
Register-NexusStep -Connector 'NexusInfra' -Name 'AgentAuthority' -Order 28 -Description 'NexusInfra trusts the certificate of this node' -Test {
    param($Context)
    $tls = $Context.Config.Agent.Proxy.Enabled -and $Context.Config.Agent.Proxy.Tls.Enabled
    if (-not $tls -or $Context.HostInfo.Reach -eq 'outbound' -or 'agent-ca' -notin $Context.Features) {
        return $true
    }
    $node = @(Invoke-NexusStepApi -Context $Context -Method GET -Path '/nodes') | Where-Object id -EQ $Context.HostInfo.Name
    $Context.State.PreviousCaKnown = [bool]$node.agentCa
    $fingerprint = $null
    try {
        $authority = Get-NexusCertificateAuthority
        $fingerprint = $authority.GetCertHashString([System.Security.Cryptography.HashAlgorithmName]::SHA256)
    }
    catch {
        Write-Verbose "There is no NexusFleet CA yet: $($_.Exception.Message)"
    }
    if ($fingerprint -and $node.agentCa -eq $fingerprint) {
        return $true
    }
    $Context.State.Detail = 'NexusInfra does not trust the certificates of this NexusFleet yet'
    $false
} -Apply {
    param($Context)
    $certificate = (Get-NexusCertificateAuthority).ExportCertificatePem()
    $answer = Invoke-NexusStepApi -Context $Context -Method PUT -Path "/nodes/$($Context.HostInfo.Name)/agent-ca" -Body @{ certificate = $certificate }
    # For the Rollback: the CA it replaced (another computer's NexusFleet), or nothing.
    $Context.State.PreviousCa = $answer.previous
} -Rollback {
    param($Context)
    $path = "/nodes/$($Context.HostInfo.Name)/agent-ca"
    if ($Context.State.PreviousCa) {
        $null = Invoke-NexusStepApi -Context $Context -Method PUT -Path $path -Body @{ certificate = $Context.State.PreviousCa }
    }
    elseif (-not $Context.State.PreviousCaKnown) {
        $null = Invoke-NexusStepApi -Context $Context -Method DELETE -Path $path
    }
}
