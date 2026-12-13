# Step 45 for Portainer: the proof. Portainer reports the environment up (Status 1) only after it reached the agent.
# Portainer looks at its environments on its own only every few minutes, so Apply asks it to look now
# (POST /endpoints/<id>/snapshot, which only refreshes what Portainer knows) and then reads the status.
# When this run started a new agent, the status may still be that of the old one: then the Test is never "in order".
Register-NexusStep -Connector 'Portainer' -Name 'VerifyEnvironmentUp' -Order 45 -Description 'Environment reported up by Portainer' -Test {
    param($Context)
    if ($Context.State.AgentStarted) {
        $Context.State.Detail = 'a new agent was started in this run'
        return $false
    }
    $environment = @(Invoke-NexusPortainerApi -Api $Context.Api -Config $Context.Config -Method GET -Path '/endpoints?excludeSnapshots=true') |
        Where-Object Name -EQ $Context.HostInfo.Name | Select-Object -First 1
    $up = [bool]$environment -and $environment.Status -eq 1
    if (-not $up) {
        $Context.State.Detail = if ($environment) { 'Portainer reports the environment down' } else { 'the environment is not registered' }
    }
    $up
} -Apply {
    param($Context)
    $config = $Context.Config
    $portainer = $config.Portainer
    $environment = @(Invoke-NexusPortainerApi -Api $Context.Api -Config $config -Method GET -Path '/endpoints?excludeSnapshots=true') |
        Where-Object Name -EQ $Context.HostInfo.Name | Select-Object -First 1
    if (-not $environment) {
        throw "Portainer has no environment named $($Context.HostInfo.Name)"
    }
    # A count of attempts instead of a clock, as in NexusInfra's VerifyHealthy: time-out / interval.
    $attempts = [math]::Max(1, [math]::Ceiling($portainer.VerifyTimeoutSeconds / $portainer.PollIntervalSeconds))
    for ($attempt = 1; $attempt -le $attempts; $attempt++) {
        $null = Invoke-NexusPortainerApi -Api $Context.Api -Config $config -Method POST -Path "/endpoints/$($environment.Id)/snapshot"
        $now = Invoke-NexusPortainerApi -Api $Context.Api -Config $config -Method GET -Path "/endpoints/$($environment.Id)"
        if ($now.Status -eq 1) {
            return
        }
        if ($attempt -lt $attempts) {
            Start-Sleep -Seconds $portainer.PollIntervalSeconds
        }
    }
    throw "environment $($Context.HostInfo.Name) is not up in Portainer within $($portainer.VerifyTimeoutSeconds) s. " +
    "Does the Portainer server reach $($environment.URL), and do the server and the agent have the same AGENT_SECRET? " +
    "See: sudo docker logs $($config.PortainerAgent.ContainerName)"
}
