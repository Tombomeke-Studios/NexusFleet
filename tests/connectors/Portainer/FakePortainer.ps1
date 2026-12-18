# Shared by the Portainer tests (not a test file itself): a fake fleet with a fake Portainer, the same pattern as
# tests/core/FakeFleet.ps1. The mocks of Invoke-NexusHostCommand and Invoke-NexusApi call these functions, which read
# and change a plain hashtable ($Fake), so the real Portainer steps and the real step runner can run twice, fail at a
# chosen step, and be checked. Nothing here reaches a network.
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Test data: fake secrets, never real ones.')]
param()

function Get-FakePortainer {
    # Hosts by address: Docker installed? agent running (and its image)? Environments by id, as Portainer stores them.
    # Unreachable: addresses whose agent Portainer cannot reach. FailAt makes one kind of change fail.
    @{
        Hosts        = @{}
        Environments = @{}
        NextId       = 3
        Unreachable  = [System.Collections.Generic.List[string]]::new()
        FailAt       = $null
        # How many more times POST /endpoints finds the agent still starting (it does not answer yet).
        Starting     = 0
        Changes      = [System.Collections.Generic.List[string]]::new()
    }
}

function Add-FakePortainerHost {
    param([hashtable]$Fake, [string]$Address, [switch]$Docker, [switch]$Agent)
    $Fake.Hosts[$Address] = @{ Docker = [bool]$Docker; Agent = [bool]$Agent; Previous = $false }
}

function Get-FakePortainerHostInfo {
    param([string]$Name, [string]$Address)
    [pscustomobject]@{
        PSTypeName = 'NexusFleet.Host'; Name = $Name; Address = $Address; Port = 22; User = 'fleet'
        Location = 'home'; Role = $null; KeyFile = $null; Reach = 'direct'; AgentUrl = "https://${Address}:9001"
    }
}

function Get-FakePortainerSession {
    [pscustomobject]@{
        PSTypeName = 'NexusFleet.Session'; Platform = 'Portainer'; BaseUrl = 'https://portainer.test:9443/api'
        Token = (ConvertTo-SecureString -String 'ptr_fake' -AsPlainText -Force)
        User = 'admin'; PlatformRole = 'administrator'; TimeoutSeconds = 5; RetryCount = 0; AllowUnencryptedHttp = $false
        Features = @(); PublicUrl = 'https://portainer.test:9443/api'; ConnectedAt = [datetime]::UtcNow
    }
}

function Get-FakePortainerCommandResult {
    param([string]$HostName, [int]$ExitCode = 0, [string[]]$StdOut = @(), [string]$StdErr = '')
    [pscustomobject]@{
        PSTypeName = 'NexusFleet.CommandResult'; HostName = $HostName; ExitCode = $ExitCode; StdOut = $StdOut -join "`n"
        StdErr = $StdErr; Succeeded = $ExitCode -eq 0; TransportFailed = $ExitCode -eq 255
    }
}

function Invoke-FakePortainerHostCommand {
    param([hashtable]$Fake, [string]$HostName, [string]$Command)
    $state = $Fake.Hosts[$HostName]
    if (-not $state) {
        return Get-FakePortainerCommandResult -HostName $HostName -ExitCode 255 -StdErr 'Connection timed out'
    }
    switch -Regex ($Command) {
        '^sudo -n docker pull ' {
            # The agent image, pulled in a command of its own before anything changes (#279). FailAt 'Pull': a
            # mistyped PortainerAgent.Image or a registry that is down, and the image is not on the host either.
            if ($Fake.FailAt -eq 'Pull') { return Get-FakePortainerCommandResult -HostName $HostName -ExitCode 1 -StdErr 'Error response from daemon: manifest unknown' }
            return Get-FakePortainerCommandResult -HostName $HostName
        }
        'apt-get .*install' {
            $Fake.Changes.Add("$HostName install docker")
            $state.Docker = $true
            return Get-FakePortainerCommandResult -HostName $HostName
        }
        'apt-get remove' {
            $Fake.Changes.Add("$HostName remove docker")
            $state.Docker = $false
            return Get-FakePortainerCommandResult -HostName $HostName
        }
        'command -v docker' {
            return Get-FakePortainerCommandResult -HostName $HostName -ExitCode $(if ($state.Docker) { 0 } else { 1 })
        }
        'docker run' {
            if ($state.Agent) {
                $Fake.Changes.Add("$HostName keep previous agent")
                $state.Previous = $true
            }
            $Fake.Changes.Add("$HostName start agent")
            if ($Fake.FailAt -eq 'PortainerAgent') { return Get-FakePortainerCommandResult -HostName $HostName -ExitCode 125 -StdErr 'docker: port is already allocated.' }
            $state.Agent = $true
            return Get-FakePortainerCommandResult -HostName $HostName
        }
        'docker start' {
            # The rollback: the new agent goes, the one kept as <name>-previous comes back.
            $Fake.Changes.Add("$HostName remove agent")
            $state.Agent = $false
            if ($state.Previous) {
                $Fake.Changes.Add("$HostName restore previous agent")
                $state.Agent = $true
                $state.Previous = $false
                return Get-FakePortainerCommandResult -HostName $HostName -StdOut 'restored=yes'
            }
            return Get-FakePortainerCommandResult -HostName $HostName
        }
        '^sudo -n docker rm -f \S*-previous' {
            if ($state.Previous) { $Fake.Changes.Add("$HostName remove previous agent") }
            $state.Previous = $false
            return Get-FakePortainerCommandResult -HostName $HostName
        }
        'echo envfile=' {
            # Remove-NexusNode's look at the host (Invoke-NexusHostRemoval): the agent and its env file.
            $there = if ($state.Agent) { 'yes' } else { 'no' }
            return Get-FakePortainerCommandResult -HostName $HostName -StdOut "exists=$there", "envfile=$there", 'previous=no'
        }
        '^sudo -n (docker rm -f|rm -f)' {
            # Remove-NexusNode: the agent container and its env file go.
            $Fake.Changes.Add("$HostName remove agent")
            $state.Agent = $false
            return Get-FakePortainerCommandResult -HostName $HostName
        }
        'docker inspect' {
            if (-not $state.Agent) { return Get-FakePortainerCommandResult -HostName $HostName -StdOut 'exists=no' }
            return Get-FakePortainerCommandResult -HostName $HostName -StdOut @(
                'exists=yes', 'image=portainer/agent:lts', 'running=true', 'restart=always', 'port=9001->9001/tcp',
                'mount=/var/run/docker.sock:/var/run/docker.sock', 'mount=/var/lib/docker/volumes:/var/lib/docker/volumes', 'secret=set')
        }
    }
    throw "the fake host does not know this command: $Command"
}

function Invoke-FakePortainerApi {
    param([hashtable]$Fake, [string]$Method, [string]$Path, [object]$Body, [hashtable]$Form)
    # Portainer reaches an agent when the host runs one and is not listed as unreachable.
    $reaches = {
        param($Url)
        $address = ([uri]($Url -replace '^tcp://', 'https://')).Host
        $Fake.Hosts[$address] -and $Fake.Hosts[$address].Agent -and $Fake.Unreachable -notcontains $address
    }
    switch -Regex ("$Method $Path") {
        '^GET /endpoints\?' {
            return @($Fake.Environments.Values | ForEach-Object { [pscustomobject]$_.Clone() })
        }
        '^GET /endpoints/(\d+)$' {
            return [pscustomobject]$Fake.Environments[[int]$Matches[1]].Clone()
        }
        '^POST /endpoints$' {
            $Fake.Changes.Add("POST /endpoints $($Form.Name)")
            $starting = $Fake.Starting -gt 0
            if ($starting) { $Fake.Starting-- }
            if ($Fake.FailAt -eq 'RegisterEnvironment' -or $starting -or -not (& $reaches $Form.URL)) {
                # As Invoke-NexusApi reports a 500 that it has no own id for.
                $exception = [System.InvalidOperationException]::new('Portainer API POST /endpoints failed 500: unexpected answer from the panel. Portainer says: Unable to get environment type')
                throw [System.Management.Automation.ErrorRecord]::new($exception, 'NexusApi.HttpError', 'InvalidResult', $null)
            }
            $id = $Fake.NextId++
            $Fake.Environments[$id] = @{ Id = $id; Name = $Form.Name; Type = 2; URL = $Form.URL; GroupId = [int]$Form.GroupID; Status = 1 }
            return [pscustomobject]$Fake.Environments[$id].Clone()
        }
        '^PUT /endpoints/(\d+)$' {
            $id = [int]$Matches[1]
            $Fake.Changes.Add("PUT /endpoints/$id")
            $Fake.Environments[$id].URL = $Body.URL
            $Fake.Environments[$id].GroupId = $Body.GroupID
            return [pscustomobject]$Fake.Environments[$id].Clone()
        }
        '^POST /endpoints/(\d+)/snapshot$' {
            $environment = $Fake.Environments[[int]$Matches[1]]
            $environment.Status = if (& $reaches $environment.URL) { 1 } else { 2 }
            return
        }
        '^DELETE /endpoints/(\d+)$' {
            $Fake.Changes.Add("DELETE /endpoints/$($Matches[1])")
            $Fake.Environments.Remove([int]$Matches[1])
            return
        }
    }
    throw "the fake Portainer does not know: $Method $Path"
}
