# Step 35: the agent proxy (K33, docs/security.md). Docker-published ports bypass ufw, so a firewall on the host cannot
# keep the rest of the network away from the agent's port. With Agent.Proxy.Enabled the agent publishes its port on
# 127.0.0.1 only (step AgentContainer, 30), and this step runs Caddy in front of it, on the host's own network, on
# Agent.Proxy.Port: a connection from an address in Agent.Proxy.AllowFrom goes through, every other one is closed.
# Off (the default), or for a host with reach "outbound" (it publishes nothing), the step makes sure no proxy runs.
# Like AgentContainer (K26), Apply keeps a proxy that runs now as <name>-previous until the whole installation succeeded.
Register-NexusStep -Connector 'NexusInfra' -Name 'AgentProxy' -Order 35 -Description 'Agent proxy (Caddy with an allowlist) as the config asks' -Test {
    param($Context)
    $proxy = $Context.Config.Agent.Proxy
    $wanted = $proxy.Enabled -and $Context.HostInfo.Reach -ne 'outbound'
    $name = ConvertTo-NexusShellArgument -Value $proxy.ContainerName
    $file = ConvertTo-NexusShellArgument -Value $proxy.ConfigFile

    # Prints key=value lines: the container's settings, the hash of the Caddyfile it was started with (a label), and
    # the hash of the Caddyfile on the host now.
    $script = @"
if ! sudo -n docker inspect $name >/dev/null 2>&1; then echo exists=no; exit 0; fi
echo exists=yes
sudo -n docker inspect --format 'image={{.Config.Image}}
running={{.State.Running}}
restart={{.HostConfig.RestartPolicy.Name}}
network={{.HostConfig.NetworkMode}}
label={{index .Config.Labels "nexusfleet.caddyfile"}}' $name
echo "file=`$(sudo -n sha256sum $file 2>/dev/null | cut -d ' ' -f 1)"
"@
    $answer = Invoke-NexusStepCommand -Context $Context -Purpose 'inspect the agent proxy' -Command $script -AllowFailure
    $facts = ConvertFrom-NexusFactLine -Text $answer.StdOut

    if (-not $wanted) {
        if ($facts.exists -eq 'yes') {
            $Context.State.Detail = 'an agent proxy runs, but the config does not ask for one: it is removed'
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
    $file = & $q $proxy.ConfigFile
    $filePrevious = & $q "$($proxy.ConfigFile).previous"

    # A proxy that runs now is stopped and kept as <name>-previous, with its Caddyfile as <file>.previous: the Rollback
    # brings both back when a later step fails, Complete removes them once all went well.
    $script = @"
set -eu
if sudo -n docker inspect $name >/dev/null 2>&1; then
    sudo -n docker rm -f $previous >/dev/null 2>&1 || true
    sudo -n docker stop $name >/dev/null
    sudo -n docker rename $name $previous
fi
if sudo -n test -f $file; then sudo -n mv -f $file $filePrevious; fi
"@
    if ($wanted) {
        $caddyfile = ConvertTo-NexusCaddyfile -Port $proxy.Port -TargetPort $agent.Port -AllowFrom $proxy.AllowFrom
        $hash = Get-NexusAgentProxyHash -Config $Context.Config
        # The folder of the Caddyfile. Not Split-Path: on Windows that would turn the Linux path into C:\-style.
        $folder = & $q $proxy.ConfigFile.Substring(0, $proxy.ConfigFile.LastIndexOf('/'))
        $image = & $q $proxy.Image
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
sudo -n docker run -d --name $name --restart $(& $q $agent.RestartPolicy) --network host --label $(& $q "nexusfleet.caddyfile=$hash") -v $(& $q "$($proxy.ConfigFile):/etc/caddy/Caddyfile:ro") $image >/dev/null
"@
    }
    $purpose = if ($wanted) { 'start the agent proxy' } else { 'remove the agent proxy' }
    $null = Invoke-NexusStepCommand -Context $Context -Purpose $purpose -Command $script
} -Rollback {
    param($Context)
    $proxy = $Context.Config.Agent.Proxy
    $name = ConvertTo-NexusShellArgument -Value $proxy.ContainerName
    $previous = ConvertTo-NexusShellArgument -Value "$($proxy.ContainerName)-previous"
    $file = ConvertTo-NexusShellArgument -Value $proxy.ConfigFile
    $filePrevious = ConvertTo-NexusShellArgument -Value "$($proxy.ConfigFile).previous"
    # The new proxy goes; the Caddyfile and the proxy that were there before this run come back.
    $script = @"
sudo -n docker rm -f $name >/dev/null 2>&1 || true
if sudo -n test -f $filePrevious; then sudo -n mv -f $filePrevious $file; else sudo -n rm -f $file; fi
if sudo -n docker inspect $previous >/dev/null 2>&1; then
    sudo -n docker rename $previous $name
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
    $filePrevious = ConvertTo-NexusShellArgument -Value "$($proxy.ConfigFile).previous"
    $null = Invoke-NexusStepCommand -Context $Context -Purpose 'remove the agent proxy that ran before' `
        -Command "sudo -n docker rm -f $previous >/dev/null 2>&1 || true; sudo -n rm -f $filePrevious"
}
