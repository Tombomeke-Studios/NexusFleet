# Step 20 for Portainer: the Portainer agent as a container, as Portainer's own "Add environment" wizard starts it
# (Docker Standalone): the port published, the Docker socket and the Docker volumes folder mounted, a restart policy.
# Before the environment is registered: Portainer calls the agent while it creates the environment (step 25).
# The AGENT_SECRET it shares with the Portainer server arrives on stdin and goes into an env file (mode 600), so it
# is never on a command line. The agent itself always listens on 9001 inside its container (the image's port);
# PortainerAgent.Port is the port on the host.
Register-NexusStep -Connector 'Portainer' -Name 'PortainerAgent' -Order 20 -Description 'Portainer agent container running with the right settings' -Test {
    param($Context)
    # The Test never reads the secret back, so a changed AGENT_SECRET looks "in order": -Force recreates the agent.
    if ($Context.Force) {
        $Context.State.Detail = 'recreating the agent was asked (-Force)'
        return $false
    }
    $agent = $Context.Config.PortainerAgent
    $name = ConvertTo-NexusShellArgument -Value $agent.ContainerName

    # Prints key=value lines about the container. Of its environment only whether the secret is set: the value
    # never leaves the host.
    $script = @'
c={Name}
if ! sudo -n docker inspect "$c" >/dev/null 2>&1; then echo "exists=no"; exit 0; fi
echo "exists=yes"
sudo -n docker inspect --format 'image={{.Config.Image}}
running={{.State.Running}}
restart={{.HostConfig.RestartPolicy.Name}}
{{range $p, $b := .HostConfig.PortBindings}}{{range $b}}port={{.HostPort}}->{{$p}}
{{end}}{{end}}{{range .Mounts}}mount={{if .Name}}{{.Name}}{{else}}{{.Source}}{{end}}:{{.Destination}}
{{end}}' "$c"
if sudo -n docker inspect --format '{{range .Config.Env}}{{println .}}{{end}}' "$c" | grep -q '^{SecretName}='; then echo "secret=set"; fi
'@
    $script = $script.Replace('{Name}', $name).Replace('{SecretName}', $agent.SecretEnvName)
    $answer = Invoke-NexusStepCommand -Context $Context -Purpose 'inspect the Portainer agent container' -Command $script -AllowFailure
    $facts = @{}
    foreach ($line in $answer.StdOut -split "`n") {
        $key, $value = $line -split '=', 2
        if ($key) {
            $facts[$key.Trim()] += @("$value".Trim())
        }
    }

    $wanted = [ordered]@{
        'the container exists'                                   = $facts.exists -contains 'yes'
        'it is running'                                          = $facts.running -contains 'true'
        "the image is $($agent.Image)"                           = $facts.image -contains $agent.Image
        "restart policy $($agent.RestartPolicy)"                 = $facts.restart -contains $agent.RestartPolicy
        "port $($agent.Port) is published"                       = $facts.port -contains "$($agent.Port)->9001/tcp"
        'the Docker socket is mounted'                           = $facts.mount -contains "$($agent.DockerSocket):$($agent.DockerSocket)"
        "the Docker volumes ($($agent.VolumesPath)) are mounted" = $facts.mount -contains "$($agent.VolumesPath):/var/lib/docker/volumes"
        "$($agent.SecretEnvName) is set"                         = $facts.secret -contains 'set'
    }
    $missing = @($wanted.Keys | Where-Object { -not $wanted[$_] })
    if ($missing.Count -gt 0) {
        $Context.State.Detail = if ($facts.exists -contains 'yes') { "not as it should be: $($missing -join '; ')" } else { 'there is no Portainer agent container' }
    }
    $missing.Count -eq 0
} -Apply {
    param($Context)
    $agent = $Context.Config.PortainerAgent
    if (-not $Context.Secrets -or -not $Context.Secrets.AgentSecret) {
        throw 'the Portainer agent needs the AGENT_SECRET, and none was given'
    }
    $q = { param($Value) ConvertTo-NexusShellArgument -Value "$Value" }
    $envFile = & $q $agent.EnvFile
    # The folder of the env file. Not Split-Path: on Windows that would turn the Linux path into C:\-style.
    $envDir = & $q $agent.EnvFile.Substring(0, $agent.EnvFile.LastIndexOf('/'))
    $name = & $q $agent.ContainerName
    $previous = & $q "$($agent.ContainerName)-previous"
    $envPrevious = & $q "$($agent.EnvFile).previous"
    $image = & $q $agent.Image

    # First the image, in a command of its own (as #279 for NexusInfra's agent): when it cannot be pulled (a mistyped
    # PortainerAgent.Image, a registry that is down), nothing on the host has changed yet, and the agent that runs now
    # keeps running. A failed pull is fine when the image is already on the host.
    $null = Invoke-NexusStepCommand -Context $Context -Purpose "pull the Portainer agent image $($agent.Image)" `
        -Command "sudo -n docker pull -q $image >/dev/null || sudo -n docker image inspect $image >/dev/null"

    # As for NexusInfra's agent (K26): a running agent is stopped and kept as <name>-previous with its env file,
    # before anything else changes, so a rollback can bring it back; Complete removes both once every step
    # succeeded. The secret is one stdin line.
    $script = @"
set -eu
IFS= read -r agent_secret
sudo -n install -d -m 700 $envDir
if sudo -n docker inspect $name >/dev/null 2>&1; then
    if sudo -n test -f $envFile; then sudo -n cp -p $envFile $envPrevious; fi
    sudo -n docker rm -f $previous >/dev/null 2>&1 || true
    sudo -n docker stop $name >/dev/null
    sudo -n docker rename $name $previous
fi
printf '%s=%s\n' $(& $q $agent.SecretEnvName) "`$agent_secret" | sudo -n tee $envFile >/dev/null
sudo -n chmod 600 $envFile
sudo -n docker run -d --name $name \
    --restart $(& $q $agent.RestartPolicy) \
    --env-file $envFile -p $($agent.Port):9001 \
    -v $(& $q "$($agent.DockerSocket):$($agent.DockerSocket)") \
    -v $(& $q "$($agent.VolumesPath):/var/lib/docker/volumes") \
    $image >/dev/null
"@
    # For VerifyEnvironmentUp: Portainer's status of the environment may still be that of the old agent.
    $Context.State.AgentStarted = $true
    # For the Rollback: from here on the host changes (the agent that runs now is kept, a new one starts).
    $Context.State.AgentChanged = $true
    $null = Invoke-NexusStepCommand -Context $Context -Purpose 'start the Portainer agent container' -Command $script -Secret @($Context.Secrets.AgentSecret)
} -Rollback {
    param($Context)
    # Apply stopped before it touched the agent (the image could not be pulled): the agent that runs now was never
    # stopped, so there is nothing to undo, and removing it would cut a working environment off.
    if (-not $Context.State.AgentChanged) {
        return
    }
    $agent = $Context.Config.PortainerAgent
    $name = ConvertTo-NexusShellArgument -Value $agent.ContainerName
    $previous = ConvertTo-NexusShellArgument -Value "$($agent.ContainerName)-previous"
    $envFile = ConvertTo-NexusShellArgument -Value $agent.EnvFile
    $envPrevious = ConvertTo-NexusShellArgument -Value "$($agent.EnvFile).previous"
    # The new container goes; the agent that ran before comes back with its own env file, or else the new env file
    # (it holds the secret) goes too.
    $script = @"
sudo -n docker rm -f $name >/dev/null 2>&1 || true
if sudo -n docker inspect $previous >/dev/null 2>&1; then
    sudo -n docker rename $previous $name
    if sudo -n test -f $envPrevious; then sudo -n mv -f $envPrevious $envFile; fi
    sudo -n docker start $name >/dev/null
    echo restored=yes
else
    sudo -n rm -f $envFile
fi
"@
    $null = Invoke-NexusStepCommand -Context $Context -Purpose 'bring back the Portainer agent that ran before' -Command $script
} -Complete {
    param($Context)
    $agent = $Context.Config.PortainerAgent
    $previous = ConvertTo-NexusShellArgument -Value "$($agent.ContainerName)-previous"
    $envPrevious = ConvertTo-NexusShellArgument -Value "$($agent.EnvFile).previous"
    $null = Invoke-NexusStepCommand -Context $Context -Purpose 'remove the Portainer agent that ran before' `
        -Command "sudo -n docker rm -f $previous >/dev/null 2>&1 || true; sudo -n rm -f $envPrevious"
}
