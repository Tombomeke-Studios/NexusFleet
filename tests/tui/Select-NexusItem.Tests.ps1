# The menu loop (Select-NexusItem) with a person who presses keys (ScreenKeys.ps1); nothing is drawn.
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks and mocks; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force -PassThru
    . (Join-Path -Path $PSScriptRoot -ChildPath 'ScreenKeys.ps1')
    $select = { param([hashtable]$Splat) & $module { param($Splat) Select-NexusItem @Splat } $Splat }
    $names = 'prepare', 'retry', 'skip' | ForEach-Object { @{ Label = $_ } }
}

AfterAll {
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'Select-NexusItem' {
    BeforeEach {
        $pressed = @{ Queue = (Get-FakeKeyQueue) }
        Mock -ModuleName NexusFleet -CommandName Read-NexusKey -MockWith {
            if ($pressed.Queue.Count -eq 0) { throw 'the menu waits for a key the test did not give' }
            $pressed.Queue.Dequeue()
        }
        Mock -ModuleName NexusFleet -CommandName Write-NexusScreen -MockWith { }
        Mock -ModuleName NexusFleet -CommandName Get-NexusScreenSize -MockWith { [pscustomobject]@{ Width = 80; Height = 24 } }
    }

    It '<Keys> gives <Expected>' -ForEach @(
        @{ Keys = @('Enter'); Expected = 'prepare' }
        @{ Keys = @('DownArrow', 'Enter'); Expected = 'retry' }
        @{ Keys = @('UpArrow', 'Enter'); Expected = 'prepare' }
        @{ Keys = @('DownArrow', 'DownArrow', 'DownArrow', 'DownArrow', 'UpArrow', 'Enter'); Expected = 'retry' }
        @{ Keys = @('End', 'Enter'); Expected = 'skip' }
        @{ Keys = @('PageDown', 'Enter'); Expected = 'skip' }
        @{ Keys = @('End', 'Home', 'Enter'); Expected = 'prepare' }
        @{ Keys = @('End', 'PageUp', 'Enter'); Expected = 'prepare' }
        # Typing the whole word, as before there was a menu: the p at the end must not jump to "prepare".
        @{ Keys = @('s', 'k', 'i', 'p', 'Enter'); Expected = 'skip' }
        @{ Keys = @('r', 'Enter'); Expected = 'retry' }
        # A letter that starts nothing changes nothing; another word starts again.
        @{ Keys = @('r', 'x', 's', 'Enter'); Expected = 'skip' }
    ) {
        $pressed.Queue = Get-FakeKeyQueue -Name $Keys

        & $select @{ Title = 'What now'; Item = $names } | Should -Be $Expected
    }

    It 'starts on the default, and returns the Value of an item that has one' {
        $pressed.Queue = Get-FakeKeyQueue -Name 'Enter'
        & $select @{ Title = 'x'; Item = @(@{ Label = 'One'; Value = 1 }, @{ Label = 'Two'; Value = 2 }); Default = 2 } | Should -Be 2
    }

    It 'returns nothing after Esc, but not with -Required' {
        $pressed.Queue = Get-FakeKeyQueue -Name 'Escape'
        & $select @{ Title = 'x'; Item = $names } | Should -BeNullOrEmpty

        $pressed.Queue = Get-FakeKeyQueue -Name 'Escape', 'Enter'
        & $select @{ Title = 'x'; Item = $names; Required = $true } | Should -Be 'prepare'
    }

    It 'returns (refresh) for F5, only with -Refresh; never a possible name (a machine can be called f5, #327)' {
        $pressed.Queue = Get-FakeKeyQueue -Name 'F5'
        & $select @{ Title = 'x'; Item = $names; Refresh = $true } | Should -Be '(refresh)'

        $pressed.Queue = Get-FakeKeyQueue -Name 'F5', 'Enter'
        & $select @{ Title = 'x'; Item = $names } | Should -Be 'prepare'
    }

    It 'with -Multiple, <Keys> gives <Expected>' -ForEach @(
        @{ Keys = @('Enter'); Expected = @('prepare') }
        @{ Keys = @('Space', 'Space', 'Enter'); Expected = @('prepare', 'retry') }
        @{ Keys = @('End', 'Space', 'Home', 'Space', 'Enter'); Expected = @('prepare', 'skip') }
        @{ Keys = @('Space', 'Home', 'Space', 'Enter'); Expected = @('retry') }
        @{ Keys = @('Ctrl+A', 'Enter'); Expected = @('prepare', 'retry', 'skip') }
        @{ Keys = @('Ctrl+A', 'Ctrl+A', 'Enter'); Expected = @('prepare') }
    ) {
        $pressed.Queue = Get-FakeKeyQueue -Name $Keys

        @(& $select @{ Title = 'x'; Item = $names; Multiple = $true }) | Should -Be $Expected
    }

    It 'closes the screen again when it is stopped halfway (Ctrl+C)' {
        Mock -ModuleName NexusFleet -CommandName Read-NexusKey -MockWith { throw 'stopped' }

        { & $select @{ Title = 'x'; Item = $names; FullScreen = $true } } | Should -Throw 'stopped'

        Should -Invoke -ModuleName NexusFleet -CommandName Write-NexusScreen -Times 1 -Exactly -ParameterFilter { $Close -and $FullScreen }
    }
}

Describe 'Read-NexusAnswer -Choice in a terminal' {
    It 'is a menu that starts on the default and cannot be skipped' {
        Mock -ModuleName NexusFleet -CommandName Test-NexusScreen -MockWith { $true }
        Mock -ModuleName NexusFleet -CommandName Select-NexusItem -MockWith { 'no' }
        Mock -ModuleName NexusFleet -CommandName Read-Host -MockWith { throw 'must not be used' }

        & $module { Read-NexusAnswer -Prompt 'Install now' -Choice 'yes', 'no' -Default 'yes' } | Should -Be 'no'

        Should -Invoke -ModuleName NexusFleet -CommandName Select-NexusItem -Times 1 -Exactly -ParameterFilter {
            $Title -eq 'Install now' -and $Default -eq 'yes' -and $Required -and $Item.Label -join ',' -eq 'yes,no'
        }
    }
}

Describe 'Test-NexusScreen' {
    It 'is $false without a person at the keyboard' {
        Mock -ModuleName NexusFleet -CommandName Test-NexusInteractive -MockWith { $false }
        & $module { Test-NexusScreen } | Should -BeFalse
    }

    It 'is $false in a terminal that cannot move the cursor (TERM=dumb)' {
        Mock -ModuleName NexusFleet -CommandName Test-NexusInteractive -MockWith { $true }
        $term = $env:TERM
        try {
            $env:TERM = 'dumb'
            & $module { Test-NexusScreen } | Should -BeFalse
        }
        finally { $env:TERM = $term }
    }
}
