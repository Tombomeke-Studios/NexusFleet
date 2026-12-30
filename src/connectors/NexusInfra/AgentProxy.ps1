# Step 35: the agent proxy (K33, docs/security.md). Docker-published ports bypass ufw, so a firewall on the host cannot
# keep the rest of the network away from the agent's port. With Agent.Proxy.Enabled the agent publishes its port on
# 127.0.0.1 only (step AgentContainer, 30), and this step runs Caddy in front of it, on the host's own network, on
# Agent.Proxy.Port: a connection from an address in Agent.Proxy.AllowFrom goes through, every other one is closed.
# On by default (K54). Off, or for a host with reach "outbound" (it publishes nothing), the step makes sure no proxy runs.
# Like AgentContainer (K26), Apply keeps a proxy that runs now as <name>-previous until the whole installation succeeded.
# With Agent.Proxy.Tls.Enabled (K34) the proxy speaks https only, with a certificate of the NexusFleet CA for the address
# of the node's agentUrl. The certificate and its key go to the host over stdin, into files with mode 600; Test reads the
# certificate back and checks it as the orchestrator would (Test-NexusNodeCertificate), so a second run changes nothing
# and a certificate close to its end is renewed.
Register-NexusStep -Connector 'NexusInfra' -Name 'AgentProxy' -Order 35 -Description 'Agent proxy (Caddy with an allowlist) as the config asks' -Test {
    param($Context)
    $proxy = $Context.Config.Agent.Proxy
    $wanted = $proxy.Enabled -and $Context.HostInfo.Reach -ne 'outbound'
    $tls = $wanted -and $proxy.Tls.Enabled
    $name = ConvertTo-NexusShellArgument -Value $proxy.ContainerName
    $file = ConvertTo-NexusShellArgument -Value $proxy.ConfigFile
    $certificateFile = ConvertTo-NexusShellArgument -Value $proxy.Tls.CertificateFile
    $keyFile = ConvertTo-NexusShellArgument -Value $proxy.Tls.KeyFile

    # Prints key=value lines: the TLS certificate on the host (base64 on one line; it is public) and whether its key is
    # there, the container's settings, the hash of the Caddyfile it was started with and the fingerprint of the
    # certificate it serves (labels), and the hash of the Caddyfile on the host now.
    $script = @"
echo "certfile=`$(sudo -n base64 -w 0 $certificateFile 2>/dev/null)"
if sudo -n test -s $keyFile; then echo keyfile=yes; else echo keyfile=no; fi
if ! sudo -n docker inspect $name >/dev/null 2>&1; then echo exists=no; exit 0; fi
echo exists=yes
sudo -n docker inspect --format 'image={{.Config.Image}}
running={{.State.Running}}
restart={{.HostConfig.RestartPolicy.Name}}
network={{.HostConfig.NetworkMode}}
label={{index .Config.Labels "nexusfleet.caddyfile"}}
certificate={{index .Config.Labels "nexusfleet.certificate"}}' $name
echo "file=`$(sudo -n sha256sum $file 2>/dev/null | cut -d ' ' -f 1)"
"@
    $answer = Invoke-NexusStepCommand -Context $Context -Purpose 'inspect the agent proxy' -Command $script -AllowFailure
    $facts = ConvertFrom-NexusFactLine -Text $answer.StdOut

    if (-not $wanted) {
        if ($facts.exists -eq 'yes') {
            $Context.State.Detail = 'an agent proxy runs, but the config does not ask for one: it is removed'
            return $false
        }
        if ($facts.certfile) {
            $Context.State.Detail = 'a TLS certificate of the agent proxy is still on the host: it is removed'
            return $false
        }
        return $true
    }

    $hash = Get-NexusAgentProxyHash -Config $Context.Config
    $restart = $Context.Config.Agent.RestartPolicy
    $checks = [ordered]@{
        'the proxy container exists'                   = $facts.exists -eq 'yes'
        'it is running'                                = $facts.running -eq 'true'
        "the image is $($proxy.Image)"                 = $facts.image -eq $proxy.Image
        "restart policy $restart"                      = $facts.restart -eq $restart
        'it uses the host network'                     = $facts.network -eq 'host'
        'it runs with the current allowlist'           = $facts.label -eq $hash
        'its Caddyfile on the host is the current one' = $facts.file -eq $hash
    }
    if ($tls) {
        # The certificate on the host, checked as the orchestrator checks it: signed by the NexusFleet CA, for the
        # address of the agentUrl, and not too close to its end. And the proxy must serve exactly that one.
        $address = ([uri]$Context.HostInfo.AgentUrl).DnsSafeHost
        $pem = ''
        $thumbprint = ''
        if ($facts.certfile) {
            try {
                $pem = [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($facts.certfile))
                $read = [System.Security.Cryptography.X509Certificates.X509Certificate2]::CreateFromPem($pem)
                $thumbprint = $read.GetCertHashString([System.Security.Cryptography.HashAlgorithmName]::SHA256).ToLowerInvariant()
            }
            catch {
                # Damaged, e.g. by a full disk: no fingerprint, so not in order, and Apply writes a new one (#325).
                Write-Verbose "The certificate on $($Context.HostInfo.Name) cannot be read: $($_.Exception.Message)"
            }
        }
        try {
            $authority = Get-NexusCertificateAuthority
            $problems = @(Test-NexusNodeCertificate -CertificatePem $pem -Address $address -Authority $authority -RenewDays $proxy.Tls.RenewDays)
        }
        catch {
            $problems = @('there is no NexusFleet CA yet')
        }
        $checks["a valid certificate for $address ($($problems -join ', '))"] = $problems.Count -eq 0
        $checks['the key of the certificate is on the host'] = $facts.keyfile -eq 'yes'
        $checks['it serves the certificate on the host'] = $thumbprint -and $facts.certificate -eq $thumbprint
    }
    elseif ($facts.certfile) {
        $checks['no TLS certificate is left on the host'] = $false
    }
    $missing = @($checks.Keys | Where-Object { -not $checks[$_] })
    if ($missing.Count -gt 0) {
        $Context.State.Detail = if ($facts.exists -eq 'yes') { "not as it should be: $($missing -join '; ')" } else { 'there is no agent proxy' }
    }
    $missing.Count -eq 0
} -Apply {
    param($Context)
    $agent = $Context.Config.Agent
    $proxy = $agent.Proxy
    $wanted = $proxy.Enabled -and $Context.HostInfo.Reach -ne 'outbound'
    $q = { param($Value) ConvertTo-NexusShellArgument -Value "$Value" }
    $name = & $q $proxy.ContainerName
    $previous = & $q "$($proxy.ContainerName)-previous"
    $tls = $wanted -and $proxy.Tls.Enabled
    $file = & $q $proxy.ConfigFile
    $certificateFile = & $q $proxy.Tls.CertificateFile
    $keyFile = & $q $proxy.Tls.KeyFile

    # With TLS the certificate and key come on stdin, one base64 line each: read them first, before anything else runs.
    $script = "set -eu`n"
    $secrets = @()
    if ($tls) {
        $address = ([uri]$Context.HostInfo.AgentUrl).DnsSafeHost
        $made = New-NexusNodeCertificate -Address $address -ValidDays $proxy.Tls.ValidDays
        if ($Context.RunContext) {
            Add-NexusLogSecret -Context $Context.RunContext -Secret $made.KeyPem
        }
        $toLine = { param($Text) [System.Net.NetworkCredential]::new('', [System.Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($Text))).SecurePassword }
        $secrets = @((& $toLine $made.CertificatePem), (& $toLine $made.KeyPem))
        $script += "IFS= read -r certificate`nIFS= read -r key`n"
    }

    # A proxy that runs now is stopped and kept as <name>-previous, with its Caddyfile, certificate and key as
    # <file>.previous: the Rollback brings them back when a later step fails, Complete removes them once all went well.
    $script += @"
if sudo -n docker inspect $name >/dev/null 2>&1; then
    sudo -n docker rm -f $previous >/dev/null 2>&1 || true
    sudo -n docker stop $name >/dev/null
    sudo -n docker rename $name $previous
fi
for f in $file $certificateFile $keyFile; do
    if sudo -n test -f "`$f"; then sudo -n mv -f "`$f" "`$f.previous"; fi
done
"@
    if ($tls) {
        # An empty file with mode 600 first (install), then the content: the key is never readable by others. The
        # values are in bash variables (printf is part of bash), never on a command line.
        # Their folders (one, unless the config puts them apart). Not Split-Path: on Windows it changes a Linux path.
        $folders = @($proxy.Tls.CertificateFile, $proxy.Tls.KeyFile | ForEach-Object { $_.Substring(0, $_.LastIndexOf('/')) } |
                Select-Object -Unique | ForEach-Object { & $q $_ }) -join ' '
        $script += @"

sudo -n install -d -m 755 $folders
sudo -n install -m 600 /dev/null $certificateFile
printf '%s' "`$certificate" | base64 -d | sudo -n tee $certificateFile >/dev/null
sudo -n install -m 600 /dev/null $keyFile
printf '%s' "`$key" | base64 -d | sudo -n tee $keyFile >/dev/null
"@
    }
    if ($wanted) {
        $caddyfile = ConvertTo-NexusCaddyfile -Port $proxy.Port -TargetPort $agent.Port -AllowFrom $proxy.AllowFrom -Tls:$tls
        $hash = Get-NexusAgentProxyHash -Config $Context.Config
        # The folder of the Caddyfile. Not Split-Path: on Windows that would turn the Linux path into C:\-style.
        $folder = & $q $proxy.ConfigFile.Substring(0, $proxy.ConfigFile.LastIndexOf('/'))
        $image = & $q $proxy.Image
        # With TLS: the certificate and key read-only in the container, where the Caddyfile names them, and the
        # certificate's fingerprint as a label, so the Test knows which certificate this proxy serves.
        $tlsOptions = ''
        if ($tls) {
            $tlsOptions = "--label $(& $q "nexusfleet.certificate=$($made.Thumbprint)") " +
            "-v $(& $q "$($proxy.Tls.CertificateFile):/etc/caddy/agent.crt:ro") -v $(& $q "$($proxy.Tls.KeyFile):/etc/caddy/agent.key:ro") "
        }
        # The Caddyfile holds no secret (addresses and ports), so it is part of the script. The quoted end word stops
        # bash from changing anything in it. Caddy runs on the host's network: its port is not published by Docker,
        # so ufw sees it too, and Caddy sees the real address of whoever connects. The label records which Caddyfile
        # this container was started with.
        $script += @"

sudo -n install -d -m 755 $folder
sudo -n tee $file >/dev/null <<'NEXUSFLEET_CADDYFILE'
$($caddyfile.TrimEnd("`n"))
NEXUSFLEET_CADDYFILE
sudo -n docker pull -q $image >/dev/null || sudo -n docker image inspect $image >/dev/null
sudo -n docker run -d --name $name --label nexusfleet.install=$($Context.State.InstallId) --restart $(& $q $agent.RestartPolicy) --log-opt max-size=1m --log-opt max-file=1 --network host --label $(& $q "nexusfleet.caddyfile=$hash") $tlsOptions-v $(& $q "$($proxy.ConfigFile):/etc/caddy/Caddyfile:ro") $image >/dev/null
"@
    }
    $purpose = if ($wanted) { 'start the agent proxy' } else { 'remove the agent proxy' }
    if ($secrets) {
        $null = Invoke-NexusStepCommand -Context $Context -Purpose $purpose -Command $script -Secret $secrets
    }
    else {
        $null = Invoke-NexusStepCommand -Context $Context -Purpose $purpose -Command $script
    }
} -Rollback {
    param($Context)
    $proxy = $Context.Config.Agent.Proxy
    $name = ConvertTo-NexusShellArgument -Value $proxy.ContainerName
    $undo = Get-NexusContainerUndoScript -ContainerName $proxy.ContainerName -InstallId $Context.State.InstallId
    $files = @($proxy.ConfigFile, $proxy.Tls.CertificateFile, $proxy.Tls.KeyFile | ForEach-Object { ConvertTo-NexusShellArgument -Value $_ }) -join ' '
    # The new proxy goes; the Caddyfile, certificate, key and proxy that were there before this run come back. A file
    # without a .previous is a new one, unless the old proxy was never moved: then its files were not either (#322).
    $script = @"
$undo
for f in $files; do
    if sudo -n test -f "`$f.previous"; then sudo -n mv -f "`$f.previous" "`$f"
    elif [ "`$old" != kept ]; then sudo -n rm -f "`$f"; fi
done
if [ "`$old" != none ]; then
    sudo -n docker start $name >/dev/null
    echo restored=yes
fi
"@
    $answer = Invoke-NexusStepCommand -Context $Context -Purpose 'bring back the agent proxy that ran before' -Command $script
    if ($answer.StdOut -match 'restored=yes' -and $Context.RunContext) {
        Write-NexusLog -Context $Context.RunContext -HostName $Context.HostInfo.Name -Step 'AgentProxy' `
            -Message 'the agent proxy that ran before this installation runs again'
    }
} -Complete {
    param($Context)
    $proxy = $Context.Config.Agent.Proxy
    $previous = ConvertTo-NexusShellArgument -Value "$($proxy.ContainerName)-previous"
    $kept = @($proxy.ConfigFile, $proxy.Tls.CertificateFile, $proxy.Tls.KeyFile | ForEach-Object { ConvertTo-NexusShellArgument -Value "$_.previous" }) -join ' '
    $null = Invoke-NexusStepCommand -Context $Context -Purpose 'remove the agent proxy that ran before' `
        -Command "sudo -n docker rm -f $previous >/dev/null 2>&1 || true; sudo -n rm -f $kept"
}
