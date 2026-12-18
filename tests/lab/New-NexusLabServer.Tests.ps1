# Tests for lab/node-lab/New-NexusLabServer.ps1 against a fake NexusInfra: Invoke-RestMethod is mocked, so nothing
# leaves this machine. The fake answers GET /deployments/<id> from a list of states, one per call (the last one
# repeats), the way NexusInfra moves a new server from pending to running.
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll and It are used in mocks; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    $script = Join-Path -Path $PSScriptRoot -ChildPath '../../lab/node-lab/New-NexusLabServer.ps1'
    $token = [System.Net.NetworkCredential]::new('', 'lab-token').SecurePassword
    $state = @{}

    # A fake NexusInfra for one server. States: the answers of GET /deployments/<id>, in order.
    # FilesFailures: how many GET .../files calls fail first (the container a backup would read is not there).
    $useFakeNexusInfra = {
        param([object[]]$States, [int]$FilesFailures = 0, [object[]]$Existing = @())
        $state.States = $States
        $state.Polls = 0
        $state.FilesFailures = $FilesFailures
        $state.FilesCalls = 0
        $state.Existing = $Existing
        $state.Posted = $null
        $state.Deleted = $null
        Mock Start-Sleep { }
        Mock Invoke-RestMethod {
            switch -Regex ("$Method $Uri") {
                '^Get .*/deployments\?q=' {
                    return [pscustomobject]@{ items = @($state.Existing); total = @($state.Existing).Count }
                }
                '^Post .*/deployments$' {
                    $state.Posted = $Body | ConvertFrom-Json
                    return [pscustomobject]@{ id = 'dep-1'; name = $state.Posted.name }
                }
                '^Get .*/deployments/dep-1/files\?path=' {
                    $state.FilesCalls++
                    $state.FilesPath = [uri]::UnescapeDataString(($Uri -split 'path=')[1])
                    if ($state.FilesCalls -le $state.FilesFailures) {
                        throw 'Response status code does not indicate success: 404 (Not Found).'
                    }
                    return @()
                }
                '^Get .*/deployments/dep-1$' {
                    $index = [math]::Min($state.Polls, $state.States.Count - 1)
                    $state.Polls++
                    return $state.States[$index]
                }
                '^Delete .*/deployments/dep-1$' {
                    $state.Deleted = 'dep-1'
                    return $null
                }
                default { throw "The fake NexusInfra does not know: $Method $Uri" }
            }
        }
    }
    $server = {
        param([string]$Status, [string]$ContainerId)
        [pscustomobject]@{
            id = 'dep-1'; name = 'backup-demo'; nodeId = 'node-lab1'; status = $Status; containerId = $ContainerId
            events = @([pscustomobject]@{ event = 'created'; message = 'placed on node node-lab1' })
        }
    }
}

Describe 'New-NexusLabServer.ps1' {
    It 'asks NexusInfra for the server with its data directory and autoRestart' {
        & $useFakeNexusInfra -States @((& $server 'running' 'c1'))

        $null = & $script -Node 'node-lab1' -Token $token

        $state.Posted.name | Should -Be 'backup-demo'
        $state.Posted.nodeId | Should -Be 'node-lab1'
        $state.Posted.persistPaths | Should -Be @('/var/lib/registry')
        $state.Posted.autoRestart | Should -BeTrue
        $state.Posted.dockerImage | Should -Match '^registry:3@sha256:[0-9a-f]{64}$'
    }

    It 'waits until the server runs in the container that stays, not the one NexusInfra replaces (#307)' {
        # Reconcile's restart: running in c1, then the agent removes c1 and starts c2.
        & $useFakeNexusInfra -States @(
            (& $server 'pending' $null)
            (& $server 'running' 'c1')
            (& $server 'running' 'c2')
        )

        $result = & $script -Node 'node-lab1' -Token $token

        $result.Status | Should -Be 'running'
        $result.ContainerId | Should -Be 'c2'
    }

    It 'returns only once the data directory can be read in that container' {
        & $useFakeNexusInfra -States @((& $server 'running' 'c1')) -FilesFailures 2

        $result = & $script -Node 'node-lab1' -Token $token

        $result.ContainerId | Should -Be 'c1'
        $state.FilesCalls | Should -Be 3
        $state.FilesPath | Should -Be '/var/lib/registry'
    }

    It 'gives up after the time-out, saying the data directory cannot be read' {
        & $useFakeNexusInfra -States @((& $server 'running' 'c1')) -FilesFailures 1000

        { & $script -Node 'node-lab1' -Token $token -TimeoutSeconds 10 } |
            Should -Throw '*cannot read /var/lib/registry*'
    }

    It 'stops at once on a server that failed, with its events' {
        & $useFakeNexusInfra -States @((& $server 'failed' $null))

        { & $script -Node 'node-lab1' -Token $token } | Should -Throw '*is failed, not running*created: placed on node node-lab1*'
    }

    It 'uses a server with the same name again instead of making a second one' {
        & $useFakeNexusInfra -States @((& $server 'running' 'c1')) -Existing @([pscustomobject]@{ id = 'dep-1'; name = 'backup-demo' })

        $result = & $script -Node 'node-lab1' -Token $token

        $state.Posted | Should -BeNullOrEmpty
        $result.Id | Should -Be 'dep-1'
    }

    It 'deletes the server with -Remove' {
        & $useFakeNexusInfra -States @((& $server 'running' 'c1')) -Existing @([pscustomobject]@{ id = 'dep-1'; name = 'backup-demo' })

        & $script -Node 'node-lab1' -Token $token -Remove

        $state.Deleted | Should -Be 'dep-1'
    }
}
