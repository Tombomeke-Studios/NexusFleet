# Tests for lab/node-lab/Invoke-NexusLabRetry.ps1: a native command that fails is run again (#309).
# The "native command" here is a script block that sets $LASTEXITCODE, the way docker does.
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll and It are used in script blocks; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    $retry = Join-Path -Path $PSScriptRoot -ChildPath '../../lab/node-lab/Invoke-NexusLabRetry.ps1'
    $calls = @{ Runs = 0; Failures = 0 }
    # A command that fails (exit 1) the first $Failures times, then succeeds (exit 0).
    $failingFirst = {
        param([int]$Failures)
        $calls.Runs = 0
        $calls.Failures = $Failures
        {
            $calls.Runs++
            $global:LASTEXITCODE = if ($calls.Runs -le $calls.Failures) { 1 } else { 0 }
            "attempt $($calls.Runs)"
        }
    }
}

Describe 'Invoke-NexusLabRetry.ps1' {
    BeforeEach {
        Mock Start-Sleep { }
    }

    It 'runs a command that succeeds once, and passes its output on' {
        $output = & $retry -Description 'docker compose up' -Command (& $failingFirst 0) -WarningAction SilentlyContinue

        $calls.Runs | Should -Be 1
        $output | Should -Be 'attempt 1'
        Should -Invoke Start-Sleep -Times 0 -Exactly
    }

    It 'runs a command that failed for a moment again, with a pause that grows' {
        $output = & $retry -Description 'docker compose up' -Command (& $failingFirst 2) -DelaySeconds 10 -WarningVariable warnings -WarningAction SilentlyContinue

        $calls.Runs | Should -Be 3
        $output[-1] | Should -Be 'attempt 3'
        Should -Invoke Start-Sleep -Times 1 -Exactly -ParameterFilter { $Seconds -eq 10 }
        Should -Invoke Start-Sleep -Times 1 -Exactly -ParameterFilter { $Seconds -eq 20 }
        $warnings[0] | Should -BeLike '*docker compose up failed (exit 1, attempt 1 of 3)*'
    }

    It 'gives up after the last attempt and names the command and its exit code' {
        { & $retry -Description 'docker compose up' -Command (& $failingFirst 99) -MaxAttempts 3 -WarningAction SilentlyContinue } |
            Should -Throw 'docker compose up failed after 3 attempts (exit 1)*'
        $calls.Runs | Should -Be 3
    }
}
