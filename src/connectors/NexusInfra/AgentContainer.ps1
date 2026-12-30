# Step 30: the NexusInfra node agent as a container (docs/images.md, "Adding a machine" in NexusInfra).
# Three options fail silently when they are forgotten: the restart policy, the port publication and the backups
# volume. Test checks each of them on the running container, so a container made by hand without them is fixed.
# A host with reach "outbound" (docs/agent-link.md) publishes no port at all: its agent connects to the control
# plane over the agent link (AGENT_LINK_URL, with a link token minted for this node), so nothing on it is open.
# With the agent proxy on (Agent.Proxy, K33) a direct host publishes the port on 127.0.0.1 only: the step AgentProxy
# (35) puts Caddy in front of it, and the host's AGENT_URL names the proxy's port.
Register-NexusStep -Connector 'NexusInfra' -Name 'AgentContainer' -Order 30 -Description 'Node agent container running with the right settings' -Test {
    param($Context)
    # The Test never sees the secrets, so a changed RABBITMQ_URL or INTERNAL_API_TOKEN looks "in order".
    # Install-NexusNode -Force recreates the container to apply it.
    if ($Context.Force) {
        $Context.State.Detail = 'recreating the agent was asked (-Force)'
        return $false
    }
    # The step BrokerUser (26, K45) gives this agent a broker user of its own: a new URL, so a new container.
    if ($Context.State.BrokerUrlChanging) {
        $Context.State.Detail = 'the agent gets its own broker user'
        return $false
    }
    # The step AgentToken (27, K50) changes the token NexusInfra calls this agent with.
    if ($Context.State.AgentTokenChanging) {
        $Context.State.Detail = 'the token of the agent changes'
        return $false
    }
    $agent = $Context.Config.Agent
    $hostInfo = $Context.HostInfo
    $outbound = $hostInfo.Reach -eq 'outbound'
    $name = ConvertTo-NexusShellArgument -Value $agent.ContainerName

    # Prints key=value lines about the container. Where a port is published (all addresses, or 127.0.0.1 only for the
    # agent proxy, K33) comes from 'docker port' ("9100/tcp -> 127.0.0.1:9100"): the address field of the inspect
    # template has another name in Docker's types than in its JSON, and a template error loses every line.
    # Of the environment only NODE_ID, AGENT_URL and AGENT_LINK_URL:
    # the secrets (RABBITMQ_URL, INTERNAL_API_TOKEN, AGENT_LINK_TOKEN) never leave the host.
    $script = @'
c={Name}
if ! sudo -n docker inspect "$c" >/dev/null 2>&1; then echo "exists=no"; exit 0; fi
echo "exists=yes"
sudo -n docker inspect --format 'image={{.Config.Image}}
running={{.State.Running}}
restart={{.HostConfig.RestartPolicy.Name}}
{{range $p, $b := .HostConfig.PortBindings}}{{range $b}}port={{.HostPort}}->{{$p}}
{{end}}{{end}}{{range .Mounts}}mount={{if .Name}}{{.Name}}{{else}}{{.Source}}{{end}}:{{.Destination}}
{{end}}{{range .HostConfig.ExtraHosts}}host={{.}}
{{end}}' "$c"
sudo -n docker port "$c" | sed 's/^/published=/'
echo "ca=$(sudo -n sha256sum {CaFile} 2>/dev/null | cut -d ' ' -f 1)"
sudo -n docker inspect --format '{{range .Config.Env}}{{println .}}{{end}}' "$c" | grep -E '^({NodeIdName}|{AgentUrlName}|{LinkUrlName}|{ReportName}|{CaName})=' | sed 's/^/env=/'
'@
    $script = $script.Replace('{Name}', $name).Replace('{NodeIdName}', $agent.EnvNames.NodeId).
    Replace('{AgentUrlName}', $agent.EnvNames.AgentUrl).Replace('{LinkUrlName}', $agent.EnvNames.LinkUrl).
    Replace('{ReportName}', $agent.EnvNames.ReportKeys).Replace('{CaName}', $agent.EnvNames.ExtraCa).
    Replace('{CaFile}', (ConvertTo-NexusShellArgument -Value $agent.CaFile))
    $answer = Invoke-NexusStepCommand -Context $Context -Purpose 'inspect the agent container' -Command $script -AllowFailure

    # Every key can appear more than once (ports, mounts, ...), so every key holds a list.
    $facts = @{}
    foreach ($line in $answer.StdOut -split "`n") {
        $key, $value = $line -split '=', 2
        if ($key) {
            $facts[$key.Trim()] += @("$value".Trim())
        }
    }

    $wanted = [ordered]@{
        'the container exists'                        = $facts.exists -contains 'yes'
        'it is running'                               = $facts.running -contains 'true'
        "the image is $($agent.Image)"                = $facts.image -contains $agent.Image
        "restart policy $($agent.RestartPolicy)"      = $facts.restart -contains $agent.RestartPolicy
        "volume $($agent.BackupVolume) is mounted"    = $facts.mount -contains "$($agent.BackupVolume):$($agent.BackupMountPath)"
        'the Docker socket is mounted'                = $facts.mount -contains "$($agent.DockerSocket):$($agent.DockerSocket)"
        "host mapping $($agent.HostGateway)"          = $facts.host -contains $agent.HostGateway
        "$($agent.EnvNames.NodeId)=$($hostInfo.Name)" = $facts.env -contains "$($agent.EnvNames.NodeId)=$($hostInfo.Name)"
    }
    # Rights on its own keys only (step BrokerUser, K51): then the agent must report under those keys, and else not.
    $reportEnv = "$($agent.EnvNames.ReportKeys)=node"
    if ($Context.State.NodeRouting) {
        $wanted[$reportEnv] = $facts.env -contains $reportEnv
    }
    else {
        $wanted["no $reportEnv"] = $facts.env -notcontains $reportEnv
    }
    # TLS to the broker (K53): the agent trusts the NexusFleet CA, the one this computer has now.
    $caEnv = "$($agent.EnvNames.ExtraCa)=$($agent.CaFile)"
    if ($Context.Config.Broker.Tls) {
        $wanted['it connects to the broker with TLS'] = $facts.env -contains $caEnv -and $facts.ca -contains (Get-NexusAuthorityFile).Hash
    }
    else {
        $wanted['it connects to the broker without TLS'] = $facts.env -notcontains $caEnv
    }
    if ($outbound) {
        # Nothing may be open on an outbound host: the agent connects to the control plane itself.
        $wanted['no port is published'] = -not $facts.port
        $linkEnv = "$($agent.EnvNames.LinkUrl)=$($Context.LinkUrl)"
        $wanted[$linkEnv] = $facts.env -contains $linkEnv
    }
    else {
        # Published on 127.0.0.1 only: every line of 'docker port' names that address.
        $onLoopback = "$($agent.Port)/tcp -> 127.0.0.1:$($agent.Port)"
        $loopbackOnly = @($facts.published).Count -gt 0 -and @($facts.published | Where-Object { $_ -ne $onLoopback }).Count -eq 0
        $wanted["port $($agent.Port) is published"] = $facts.port -contains "$($agent.Port)->$($agent.Port)/tcp"
        if ($agent.Proxy.Enabled) {
            # Only the proxy on this host reaches the agent (K33); Docker-published ports would bypass ufw.
            $wanted["port $($agent.Port) is published on 127.0.0.1 only"] = $loopbackOnly
        }
        else {
            $wanted["port $($agent.Port) is published on every address"] = -not $loopbackOnly
        }
        $urlEnv = "$($agent.EnvNames.AgentUrl)=$($hostInfo.AgentUrl)"
        $wanted[$urlEnv] = $facts.env -contains $urlEnv
    }
    $missing = @($wanted.Keys | Where-Object { -not $wanted[$_] })
    if ($missing.Count -gt 0 -and $facts.exists -contains 'yes' -and $Context.RunContext) {
        Write-NexusLog -Context $Context.RunContext -HostName $hostInfo.Name -Step 'AgentContainer' -Level Warning `
            -Message "the existing agent container is not as it should be: $($missing -join '; ')"
    }
    if ($missing.Count -gt 0) {
        # For the plan: what is not in order.
        $Context.State.Detail = if ($facts.exists -contains 'yes') { "not as it should be: $($missing -join '; ')" } else { 'there is no agent container' }
    }
    $missing.Count -eq 0
} -Apply {
    param($Context)
    $agent = $Context.Config.Agent
    $hostInfo = $Context.HostInfo
    if (-not $Context.Secrets) {
        throw 'the agent needs RABBITMQ_URL and INTERNAL_API_TOKEN, and none were given'
    }
    $outbound = $hostInfo.Reach -eq 'outbound'
    # ws:// is the link without TLS: the link token and every call to the agent would cross the network readable.
    $insecureLink = $outbound -and $Context.LinkUrl -like 'ws://*'
    if ($insecureLink -and -not $Context.Config.Api.AllowUnencryptedHttp) {
        throw "the agent link $($Context.LinkUrl) is ws://, so not encrypted. Put TLS in front of the gateway (wss://), " +
        'or set Api.AllowUnencryptedHttp in a lab (the same switch that allows the API token over http://).'
    }
    $q = { param($Value) ConvertTo-NexusShellArgument -Value "$Value" }
    $envFile = & $q $agent.EnvFile
    # The folder of the env file. Not Split-Path: on Windows that would turn the Linux path into C:\-style.
    $envDir = & $q $agent.EnvFile.Substring(0, $agent.EnvFile.LastIndexOf('/'))
    $name = & $q $agent.ContainerName
    # What runs now is kept until the installation succeeded, so a rollback can bring it back (#243).
    $previous = & $q "$($agent.ContainerName)-previous"
    $envPrevious = & $q "$($agent.EnvFile).previous"
    $image = & $q $agent.Image

    # First the image, in a command of its own (#279): when it cannot be pulled (a mistyped Agent.Image, a registry that
    # is down), nothing on the host has changed yet, and the agent that runs now keeps running. A failed pull is fine
    # when the image is already on the host (offline, or a lab image).
    $null = Invoke-NexusStepCommand -Context $Context -Purpose "pull the agent image $($agent.Image)" `
        -Command "sudo -n docker pull -q $image >/dev/null || sudo -n docker image inspect $image >/dev/null"

    # The two secrets arrive on stdin (one line each) and go straight into the env file (mode 600, root only).
    # docker run reads them from there: they never appear on a command line, so not in 'ps' on the host either.
    # The backups volume is kept, so no backup is lost.
    # A container that runs now is not removed but stopped and renamed to <name>-previous, with its env file copied
    # to <file>.previous, before anything else changes: the Rollback starts it again when anything after this fails,
    # Complete removes both once all went well. A <name>-previous without a container next to it is the agent an
    # interrupted run left: it is kept.
    # How the control plane reaches this agent. Direct: on its own address, so the port is published and AGENT_URL
    # says where. Outbound: the agent dials the link with a link token, the third line on stdin.
    # With Broker.PerNodeUser the URL of the node's own broker user (step BrokerUser, K45), else the shared one.
    $brokerUrl = $Context.Secrets.RabbitMqUrl
    if ($Context.State.BrokerUrl) {
        $brokerUrl = $Context.State.BrokerUrl
    }
    # The node's own token (step AgentToken, K50) takes the place of the shared one, so the shared one never reaches this
    # host. It is written under both names: an agent image from before AGENT_TOKEN then accepts it too.
    $internalToken = $Context.Secrets.InternalApiToken
    $ownTokenEnv = ''
    if ($Context.State.AgentToken) {
        $internalToken = $Context.State.AgentToken
        $ownTokenEnv = "$(& $q $agent.EnvNames.AgentToken) " + '"$internal_token"'
    }
    $secrets = @($brokerUrl, $internalToken)
    $keepToken = ''
    if ($outbound) {
        # A new link token cuts the link of the agent that runs now (NexusInfra keeps only the newest), so a rollback
        # could not bring that agent back. While its link is up, its own token is kept: read on the host from that
        # agent (by then kept as <name>-previous), it never leaves the host. Only a node without a working link gets a
        # new one.
        $node = @(Invoke-NexusStepApi -Context $Context -Method GET -Path '/nodes') | Where-Object { $_.id -eq $hostInfo.Name }
        if ($node -and $node.linked -eq $true) {
            $secrets += [securestring]::new()
            $tokenName = & $q $agent.EnvNames.LinkToken
            $keepToken = @"
if [ -z "`$link_token" ]; then
    link_token=`$(sudo -n docker inspect --format '{{range .Config.Env}}{{println .}}{{end}}' $previous 2>/dev/null | sed -n "s/^$($agent.EnvNames.LinkToken)=//p" | head -n 1)
fi
[ -n "`$link_token" ] || { echo "the agent link is up, but container $name has no $tokenName to keep; remove the agent that holds the link, then install again" >&2; exit 3; }
"@
        }
        else {
            $minted = Invoke-NexusStepApi -Context $Context -Method POST -Path "/nodes/$($hostInfo.Name)/link-token"
            $secrets += [System.Net.NetworkCredential]::new('', $minted.token).SecurePassword
            if ($Context.RunContext) {
                # The log hides it too, should it ever appear in a message. The run context is shared by every host.
                Add-NexusLogSecret -Context $Context.RunContext -Secret $minted.token
            }
        }
        $readLink = 'IFS= read -r link_token'
        $reachEnv = "$(& $q $agent.EnvNames.LinkUrl) $(& $q $Context.LinkUrl) $(& $q $agent.EnvNames.LinkToken) " + '"$link_token"'
        if ($insecureLink) {
            $reachEnv += " $(& $q $agent.EnvNames.LinkInsecure) 'true'"
        }
        $publish = ''
    }
    else {
        $readLink = ''
        $reachEnv = "$(& $q $agent.EnvNames.AgentUrl) $(& $q $hostInfo.AgentUrl)"
        $publish = "-p $($agent.Port):$($agent.Port)"
        if ($agent.Proxy.Enabled) {
            # The agent proxy (K33) is the only way in: the port is published on this host's loopback address only.
            $publish = "-p 127.0.0.1:$($agent.Port):$($agent.Port)"
        }
    }

    if ($Context.State.NodeRouting) {
        $reachEnv += " $(& $q $agent.EnvNames.ReportKeys) 'node'"
    }
    # TLS to the broker (K53). Node reads NODE_EXTRA_CA_CERTS when the agent starts. The certificate is public, so it may
    # be in the script; base64 keeps its line breaks.
    $writeCa = ''
    $mountCa = ''
    if ($Context.Config.Broker.Tls) {
        $caFile = & $q $agent.CaFile
        $writeCa = "printf '%s' '$((Get-NexusAuthorityFile).Base64)' | base64 -d | sudo -n tee $caFile >/dev/null; sudo -n chmod 644 $caFile"
        $mountCa = "-v $(& $q "$($agent.CaFile):$($agent.CaFile):ro")"
        $reachEnv += " $(& $q $agent.EnvNames.ExtraCa) $caFile"
    }

    $script = @"
set -eu
IFS= read -r rabbitmq_url
IFS= read -r internal_token
$readLink
sudo -n install -d -m 700 $envDir
$writeCa
if sudo -n docker inspect $name >/dev/null 2>&1; then
    if sudo -n test -f $envFile; then sudo -n cp -p $envFile $envPrevious; fi
    sudo -n docker rm -f $previous >/dev/null 2>&1 || true
    sudo -n docker stop $name >/dev/null
    sudo -n docker rename $name $previous
fi
$keepToken
printf '%s=%s\n' $(& $q $agent.EnvNames.NodeId) $(& $q $hostInfo.Name) \
    $(& $q $agent.EnvNames.RabbitMqUrl) "`$rabbitmq_url" \
    $(& $q $agent.EnvNames.InternalApiToken) "`$internal_token" \
    $ownTokenEnv $reachEnv | sudo -n tee $envFile >/dev/null
sudo -n chmod 600 $envFile
sudo -n docker run -d --name $name --label nexusfleet.install=$($Context.State.InstallId) \
    --restart $(& $q $agent.RestartPolicy) \
    --env-file $envFile $publish $mountCa \
    -v $(& $q "$($agent.DockerSocket):$($agent.DockerSocket)") \
    -v $(& $q "$($agent.BackupVolume):$($agent.BackupMountPath)") \
    --add-host=$(& $q $agent.HostGateway) \
    $image >/dev/null
"@
    # For VerifyHealthy: a new agent started in this run, so the node's health must come from its heartbeats.
    $Context.State.AgentStarted = $true
    # For the Rollback: from here on the host changes (the agent that runs now is kept, a new one starts).
    $Context.State.AgentChanged = $true
    $null = Invoke-NexusStepCommand -Context $Context -Purpose 'start the agent container' -Command $script -Secret $secrets
} -Rollback {
    param($Context)
    # Apply stopped before it touched the agent (the image could not be pulled, no link token): the agent that runs
    # now was never stopped, so there is nothing to undo, and removing it would take a working node offline (#279).
    if (-not $Context.State.AgentChanged) {
        return
    }
    $agent = $Context.Config.Agent
    $name = ConvertTo-NexusShellArgument -Value $agent.ContainerName
    $undo = Get-NexusContainerUndoScript -ContainerName $agent.ContainerName -InstallId $Context.State.InstallId
    $envFile = ConvertTo-NexusShellArgument -Value $agent.EnvFile
    $envPrevious = ConvertTo-NexusShellArgument -Value "$($agent.EnvFile).previous"
    # The new container goes. The agent that ran before comes back with its own env file, and starts again; without one
    # the new env file goes too (it holds the secrets). Never the backups volume: that is data.
    $script = @"
$undo
if [ "`$old" != none ]; then
    if sudo -n test -f $envPrevious; then sudo -n mv -f $envPrevious $envFile; fi
    sudo -n docker start $name >/dev/null
    echo restored=yes
else
    sudo -n rm -f $envFile
fi
"@
    $answer = Invoke-NexusStepCommand -Context $Context -Purpose 'bring back the agent that ran before' -Command $script
    if ($answer.StdOut -match 'restored=yes' -and $Context.RunContext) {
        Write-NexusLog -Context $Context.RunContext -HostName $Context.HostInfo.Name -Step 'AgentContainer' `
            -Message 'the agent that ran before this installation runs again'
    }
} -Complete {
    param($Context)
    $agent = $Context.Config.Agent
    $previous = ConvertTo-NexusShellArgument -Value "$($agent.ContainerName)-previous"
    $envPrevious = ConvertTo-NexusShellArgument -Value "$($agent.EnvFile).previous"
    # The new agent is healthy: the old one and its env file (old secrets) are no longer needed.
    $null = Invoke-NexusStepCommand -Context $Context -Purpose 'remove the agent that ran before' `
        -Command "sudo -n docker rm -f $previous >/dev/null 2>&1 || true; sudo -n rm -f $envPrevious"
}
