[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks and mocks; the analyzer does not look across script blocks.')]
param()

# The loop is internal, so it runs in the module's scope (& $module { }). With -ThrottleLimit 1 the mocks work (E3).
# The parallel path is tested with real runspaces and a real module function that needs no network.
BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force -PassThru

    function Get-TestItem {
        param([int]$Number)
        @{ HostInfo = [pscustomobject]@{ PSTypeName = 'NexusFleet.Host'; Name = "node-$Number"; Address = "10.0.0.$Number"; Port = 22; User = 'fleet' } }
    }
}

AfterAll {
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'Invoke-NexusHostLoop one after the other' {
    BeforeEach {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostPreflight -MockWith {
            [pscustomobject]@{ Host = $HostInfo.Name; Config = $Config }
        }
    }

    It 'returns one result per host, in input order, with the shared and the host parameters' {
        $items = 1..3 | ForEach-Object { Get-TestItem -Number $_ }

        $results = @(& $module {
                param($Items)
                Invoke-NexusHostLoop -InputObject $Items -FunctionName Invoke-NexusHostPreflight -Parameter @{ Config = @{ Name = 'shared' } } `
                    -FailureFunction ConvertTo-NexusPreflightFailure -ThrottleLimit 1 -Activity 'test'
            } $items)

        $results.Host | Should -Be 'node-1', 'node-2', 'node-3'
        $results.Config.Name | Should -Be 'shared', 'shared', 'shared'
    }

    It 'gives a host whose work throws a failure result, and keeps going with the others' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostPreflight -ParameterFilter { $HostInfo.Name -eq 'node-2' } -MockWith { throw 'kaboom' }
        $items = 1..3 | ForEach-Object { Get-TestItem -Number $_ }

        $results = @(& $module {
                param($Items)
                Invoke-NexusHostLoop -InputObject $Items -FunctionName Invoke-NexusHostPreflight -Parameter @{ Config = @{} } `
                    -FailureFunction ConvertTo-NexusPreflightFailure -ThrottleLimit 1 -Activity 'test'
            } $items)

        $results | Should -HaveCount 3
        $failed = $results | Where-Object Host -EQ 'node-2'
        $failed.Success | Should -BeFalse
        $failed.Error | Should -BeLike '*kaboom*'
        $failed.PSObject.TypeNames | Should -Contain 'NexusFleet.PreflightResult'
        $failed.PSObject.TypeNames | Should -Not -Contain 'NexusFleet.HostLoopFailure' -Because 'the internal marker never reaches the caller'
    }

    It 'passes the failure function only the host parameters it declares' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostInstall -MockWith { throw 'kaboom' }
        $item = Get-TestItem -Number 1
        $item.PlanOnly = $true

        $result = & $module {
            param($Item)
            $session = [pscustomobject]@{ PSTypeName = 'NexusFleet.Session' }
            Invoke-NexusHostLoop -InputObject $Item -FunctionName Invoke-NexusHostInstall -Parameter @{ Config = @{}; Session = $session } `
                -FailureFunction ConvertTo-NexusInstallFailure -ThrottleLimit 1 -Activity 'test'
        } $item

        $result.PlanOnly | Should -BeTrue -Because 'PlanOnly is a parameter of ConvertTo-NexusInstallFailure'
        $result.Error | Should -BeLike '*kaboom*'
    }

    It 'returns nothing and calls nothing for no hosts' {
        $results = @(& $module {
                Invoke-NexusHostLoop -InputObject @() -FunctionName Invoke-NexusHostPreflight -FailureFunction ConvertTo-NexusPreflightFailure `
                    -ThrottleLimit 1 -Activity 'test'
            })

        $results | Should -HaveCount 0
        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostPreflight -Times 0 -Exactly
    }
}

Describe 'Invoke-NexusHostLoop in parallel' -Tag 'LocalSsh' {
    It 'runs an internal module function in real runspaces and returns one result per host' {
        $items = 1..6 | ForEach-Object { Get-TestItem -Number $_ }

        $results = @(& $module {
                param($Items)
                Invoke-NexusHostLoop -InputObject $Items -FunctionName Get-NexusSshParameter -Parameter @{ Config = @{ Ssh = @{ ConnectTimeoutSeconds = 3 } } } `
                    -FailureFunction ConvertTo-NexusPreflightFailure -ThrottleLimit 3 -Activity 'test'
            } $items)

        $results | Should -HaveCount 6
        ($results.HostName | Sort-Object) | Should -Be ('10.0.0.1', '10.0.0.2', '10.0.0.3', '10.0.0.4', '10.0.0.5', '10.0.0.6')
    }

    It 'gives every host a failure result when the work throws inside its runspace' {
        $items = 1..4 | ForEach-Object { Get-TestItem -Number $_ }

        $results = @(& $module {
                param($Items)
                # Config must be a hashtable: the parameter binding fails in every runspace.
                Invoke-NexusHostLoop -InputObject $Items -FunctionName Get-NexusSshParameter -Parameter @{ Config = 'not a hashtable' } `
                    -FailureFunction ConvertTo-NexusPreflightFailure -ThrottleLimit 2 -Activity 'test'
            } $items)

        $results | Should -HaveCount 4
        ($results.Host | Sort-Object) | Should -Be 'node-1', 'node-2', 'node-3', 'node-4'
        $results.Success | Should -Not -Contain $true
        $results[0].Error | Should -BeLike '*Config*'
    }
}

Describe 'Invoke-NexusHostLoop with the live board' {
    BeforeEach {
        $drawn = [System.Collections.Generic.List[string]]::new()
        Mock -ModuleName NexusFleet -CommandName Test-NexusScreen -MockWith { $true }
        Mock -ModuleName NexusFleet -CommandName Get-NexusScreenSize -MockWith { [pscustomobject]@{ Width = 100; Height = 24 } }
        Mock -ModuleName NexusFleet -CommandName Write-NexusScreen -MockWith { $drawn.Add($Line -join "`n") }
        Mock -ModuleName NexusFleet -CommandName Write-Progress -MockWith { }
        $run = & $module { param($Root) Initialize-NexusRunContext -LogRoot $Root } (Join-Path -Path $TestDrive -ChildPath 'logs')
        $loop = {
            param($Items, $Run, $Throttle, $Function, [switch]$DryRun)
            # What -WhatIf of a cmdlet does: every command below it inherits this.
            if ($DryRun) { $WhatIfPreference = $true }
            Invoke-NexusHostLoop -InputObject $Items -FunctionName $Function -Parameter @{ Config = @{ Ssh = @{ ConnectTimeoutSeconds = 3 } }; RunContext = $Run } `
                -FailureFunction ConvertTo-NexusPreflightFailure -ThrottleLimit $Throttle -Activity 'test'
        }
        $items = 1..3 | ForEach-Object { Get-TestItem -Number $_ }
    }

    It 'draws every note of a host at once when the hosts run one after the other, and clears the board at the end' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostPreflight -MockWith {
            & $module { param($Run, $Name) Write-NexusProgress -Context $Run -HostName $Name -Step 'Docker' -Done 1 -Total 4 } $RunContext $HostInfo.Name
            [pscustomobject]@{ Host = $HostInfo.Name; Success = $HostInfo.Name -ne 'node-2'; Error = 'no sudo' }
        }

        $results = @(& $module $loop $items $run 1 'Invoke-NexusHostPreflight')

        $results | Should -HaveCount 3
        @($drawn | Where-Object { $_ -match 'node-1 .*2/4 Docker' }) | Should -Not -BeNullOrEmpty
        @($drawn | Where-Object { $_ -match 'node-2 .*FAILED  no sudo' }) | Should -Not -BeNullOrEmpty
        $run.Progress['node-3'].State | Should -Be 'Done'
        Should -Invoke -ModuleName NexusFleet -CommandName Write-NexusScreen -Times 1 -Exactly -ParameterFilter { $Close }
        Should -Invoke -ModuleName NexusFleet -CommandName Write-Progress -Times 0 -Exactly
        & $module { $script:NexusProgressBoard } | Should -BeNullOrEmpty
    }

    It 'returns one result per host from real parallel runspaces, and leaves no job behind' -Tag 'LocalSsh' {
        # Invoke-NexusHostPreflight with a wrong config fails in its runspace: every host still gets its own result.
        $jobs = @(Get-Job).Count
        $results = @(& $module $loop $items $run 2 'Get-NexusSshParameter')

        ($results.Host | Sort-Object) | Should -Be 'node-1', 'node-2', 'node-3'
        $run.Progress['node-1'].State | Should -Be 'Failed'
        $run.Progress['node-1'].Started | Should -Not -BeNullOrEmpty
        @(Get-Job).Count | Should -Be $jobs
        $drawn.Count | Should -BeGreaterThan 2
    }

    It 'leaves no job behind in a dry run: -WhatIf is inherited, but not meant for NexusFleet''s own job (#354)' -Tag 'LocalSsh' {
        $jobs = @(Get-Job).Count

        $results = @(& $module $loop $items $run 2 'Get-NexusSshParameter' -DryRun)

        $results | Should -HaveCount 3
        @(Get-Job).Count | Should -Be $jobs
    }

    It 'leaves no board and no job behind when it is stopped halfway' {
        Mock -ModuleName NexusFleet -CommandName Write-NexusProgressBoard -ParameterFilter { -not $Clear } -MockWith { throw 'stopped' }
        $jobs = @(Get-Job).Count

        { & $module $loop $items $run 2 'Get-NexusSshParameter' } | Should -Throw 'stopped'

        @(Get-Job).Count | Should -Be $jobs
        Should -Invoke -ModuleName NexusFleet -CommandName Write-NexusScreen -Times 1 -Exactly -ParameterFilter { $Close }
    }
}
