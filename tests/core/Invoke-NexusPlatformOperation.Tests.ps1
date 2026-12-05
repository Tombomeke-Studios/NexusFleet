# Invoke-NexusPlatformOperation with a test connector registered in the module: which connector it asks, what the
# operation gets, and the errors for a missing operation or platform.
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll are used in It blocks; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force -PassThru
    & $module {
        Register-NexusConnector -Name 'TestPlatform' -Operation @{
            # Gives back what it got, so the test can see it.
            GetNodes   = { param([hashtable]$Context) $Context }
            RemoveNode = {
                param([hashtable]$Context)
                $refused = [System.InvalidOperationException]::new("node $($Context.Id) is busy")
                throw [System.Management.Automation.ErrorRecord]::new($refused, 'NexusFleet.NodeInUse', 'ResourceBusy', $Context.Id)
            }
        }
    }
    $config = @{ Platform = 'TestPlatform'; Api = @{ BaseUrl = 'http://localhost:9400' } }

    $invoke = {
        param([string]$Name, [hashtable]$Config, [hashtable]$Context)
        & $module { param($Name, $Config, $Context) Invoke-NexusPlatformOperation -Name $Name -Config $Config -Context $Context } $Name $Config $Context
    }
}

AfterAll {
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'Invoke-NexusPlatformOperation' {
    It 'runs the operation of the platform the config names, with its values and the config' {
        $context = @{ Session = 'the session' }

        $got = & $invoke -Name 'GetNodes' -Config $config -Context $context

        $got.Session | Should -Be 'the session'
        $got.Config.Api.BaseUrl | Should -Be 'http://localhost:9400'
        $context.ContainsKey('Config') | Should -BeFalse -Because 'the caller''s hashtable is not changed'
    }

    It 'passes the error of an operation on with its error id' {
        { & $invoke -Name 'RemoveNode' -Config $config -Context @{ Id = 'node-web01' } } |
            Should -Throw -ErrorId 'NexusFleet.NodeInUse*' -ExpectedMessage 'node node-web01 is busy'
    }

    It 'names the platform and the operation when the platform does not have it' {
        { & $invoke -Name 'GetServers' -Config $config -Context @{} } |
            Should -Throw -ErrorId 'NexusFleet.OperationNotSupported*' -ExpectedMessage "*'TestPlatform'*GetServers*"
    }

    It 'stops for a platform no connector has' {
        { & $invoke -Name 'GetNodes' -Config @{ Platform = 'Nope' } -Context @{} } | Should -Throw -ErrorId 'NexusFleet.UnknownPlatform*'
    }
}
