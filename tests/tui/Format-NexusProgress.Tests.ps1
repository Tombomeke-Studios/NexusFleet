# The text of the live progress board (Format-NexusProgress), and the notes it is made from (Write-NexusProgress).
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks and mocks; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force -PassThru
    $noColor = $env:NO_COLOR
    $env:NO_COLOR = '1'
    $start = [datetime]::new(2026, 12, 25, 10, 0, 0, [System.DateTimeKind]::Utc)
    $format = {
        param($Entry, [int]$Height = 24, [int]$Width = 100)
        & $module { param($Splat) Format-NexusProgress @Splat } @{ Activity = 'NexusFleet install'; Entry = $Entry; Started = $start; Now = $start.AddSeconds(75); Width = $Width; Height = $Height }
    }
    function Get-TestEntry {
        param([string]$Name, [string]$State = 'Waiting', [string]$Step = '', [int]$Done = 0, [int]$Total = 0, $Started = $null, $Ended = $null)
        [pscustomobject]@{ Host = $Name; State = $State; Step = $Step; Done = $Done; Total = $Total; Started = $Started; Ended = $Ended }
    }
}

AfterAll {
    $env:NO_COLOR = $noColor
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'Format-NexusProgress' {
    It 'shows a bar, the time and the step per host, and the average on top' {
        $lines = @(& $format @(
                (Get-TestEntry -Name 'node-a' -State Done -Started $start -Ended $start.AddSeconds(62))
                (Get-TestEntry -Name 'node-long' -State Busy -Step 'AgentContainer' -Done 2 -Total 4 -Started $start.AddSeconds(5))
                (Get-TestEntry -Name 'node-c' -State Failed -Step 'no sudo' -Started $start -Ended $start.AddSeconds(3))
                (Get-TestEntry -Name 'node-d')
            ))

        $lines | Should -Be @(
            'NexusFleet install  2 of 4 done, 1 failed  1:15'
            '[#########################---------------] 62%'
            ''
            '  node-a     [####################]   1:02  done'
            '  node-long  [##########----------]   1:10  3/4 AgentContainer'
            '  node-c     [xxxxxxxxxxxxxxxxxxxx]   0:03  FAILED  no sudo'
            '  node-d     [--------------------]         waiting'
        )
    }

    It 'shows the busy and failed hosts first when not all of them fit, and never more lines than the window' {
        $many = @(1..50 | ForEach-Object { Get-TestEntry -Name "done-$_" -State Done -Started $start -Ended $start }) +
        (Get-TestEntry -Name 'the-busy-one' -State Busy -Step 'Docker' -Total 4 -Started $start) + (Get-TestEntry -Name 'the-failed-one' -State Failed -Started $start -Ended $start)
        $lines = @(& $format $many 12)

        $lines[3] | Should -BeLike '*the-busy-one*'
        $lines[4] | Should -BeLike '*the-failed-one*'
        $lines[-1].Trim() | Should -Be 'and 45 more'
        $lines.Count | Should -BeLessThan 12
    }

    It 'keeps an error of several lines on one line, or the next drawing starts at the wrong place (#327)' {
        $lines = @(& $format @(Get-TestEntry -Name 'node-a' -State Failed -Step "docker: refused`r`n  see the log`tthere" -Started $start -Ended $start))

        $lines | Should -HaveCount 4
        $lines[3] | Should -BeLike '*FAILED  docker: refused see the log there'
    }

    It 'cuts long errors to the width' {
        $lines = @(& $format @(Get-TestEntry -Name 'node-a' -State Failed -Step ('x' * 300) -Started $start -Ended $start) 24 60)
        ($lines | Measure-Object -Property Length -Maximum).Maximum | Should -Be 59
    }
}

Describe 'Write-NexusProgress' {
    BeforeEach { $run = & $module { param($Root) Initialize-NexusRunContext -LogRoot $Root } (Join-Path -Path $TestDrive -ChildPath 'logs') }

    It 'keeps the start time of a host over its steps, and starts again after Waiting' {
        $note = { param($State, $Step) & $module { param($Run, $State, $Step) Write-NexusProgress -Context $Run -HostName 'a' -State $State -Step $Step } $run $State $Step }
        & $note 'Waiting' ''
        $run.Progress['a'].Started | Should -BeNullOrEmpty
        & $note 'Busy' 'one'
        $first = $run.Progress['a'].Started
        Start-Sleep -Milliseconds 5
        & $note 'Done' ''
        $run.Progress['a'].Started | Should -Be $first
        $run.Progress['a'].Ended | Should -BeGreaterThan $first
        & $note 'Waiting' ''
        $run.Progress['a'].Started | Should -BeNullOrEmpty
    }

    It 'keeps every note when many runspaces note on the same new run context at once' {
        # Found in CI: .PSObject.Properties[...] on an object that several runspaces share now and then gave nothing, and
        # the host failed with "Cannot index into a null array". The barrier lets all runspaces start each round together.
        $runs = @(1..500 | ForEach-Object {
                [pscustomobject]@{ RunId = "$_"; Progress = [System.Collections.Concurrent.ConcurrentDictionary[string, object]]::new() }
            })
        $barrier = [System.Threading.Barrier]::new(8)
        $definition = & $module { ${function:Write-NexusProgress}.ToString() }

        $problems = 1..8 | ForEach-Object -ThrottleLimit 8 -Parallel {
            $name = "node-$_"
            $function:note = $using:definition
            $all = $using:runs
            $together = $using:barrier
            foreach ($one in $all) {
                $null = $together.SignalAndWait()
                try { note -Context $one -HostName $name } catch { $_.Exception.Message }
            }
        }

        $problems | Should -BeNullOrEmpty
        @($runs | Where-Object { $_.Progress.Count -ne 8 }) | Should -HaveCount 0
    }

    It 'does nothing for a run context without a progress table' {
        { & $module { Write-NexusProgress -Context ([pscustomobject]@{ RunId = 'x' }) -HostName 'a' } } | Should -Not -Throw
    }
}

Describe 'Get-NexusHostLog' {
    It 'returns the last lines over the latest runs, oldest first, and says so when there are none' {
        foreach ($number in 1, 2) {
            $folder = New-Item -Path (Join-Path -Path $TestDrive -ChildPath "runs/$number") -ItemType Directory -Force
            $file = Join-Path -Path $folder -ChildPath 'node-a.log'
            Set-Content -Path $file -Value "run $number line 1", "run $number line 2"
            (Get-Item -Path $file).LastWriteTime = $start.AddMinutes($number)
        }
        $read = { param($Name) & $module { param($Root, $Name) Get-NexusHostLog -LogRoot $Root -HostName $Name -Last 3 } (Join-Path -Path $TestDrive -ChildPath 'runs') $Name }

        & $read 'node-a' | Should -Be 'run 1 line 2', 'run 2 line 1', 'run 2 line 2'
        & $read 'node-b' | Should -BeLike 'There is no log of node-b*'
    }
}
