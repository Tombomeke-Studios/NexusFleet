# The text of a menu (Format-NexusMenu): nothing is drawn, so every line can be checked.
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks and mocks; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force -PassThru
    $format = { param([hashtable]$Splat) & $module { param($Splat) Format-NexusMenu @Splat } $Splat }
    $noColor = $env:NO_COLOR
}

AfterAll {
    $env:NO_COLOR = $noColor
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'Format-NexusMenu' {
    BeforeEach {
        $env:NO_COLOR = '1'
        $three = @(@{ Label = 'node-a'; Detail = 'healthy' }, @{ Label = 'node-long'; Detail = 'PROBLEM: offline'; Bad = $true }, @{ Label = 'node-c' })
    }

    It 'shows the title, a > before the current item, the details in one column, and the keys' {
        $lines = @(& $format @{ Title = 'Machines', ''; Item = $three; Index = 1; Help = 'Enter: choose'; Width = 80; Height = 24 })

        $lines | Should -Be @('Machines', '', '  node-a     healthy', '> node-long  PROBLEM: offline', '  node-c', '', 'Enter: choose')
    }

    It 'shows which items are marked' {
        $lines = @(& $format @{ Title = 'Machines'; Item = $three; Index = 0; Marked = @(2); Multiple = $true; Width = 80; Height = 24 })

        $lines[1..3] | Should -Be @('> [ ] node-a     healthy', '  [ ] node-long  PROBLEM: offline', '  [x] node-c')
    }

    It 'shows the part around the current item when there are more items than lines (<Index>)' -ForEach @(
        @{ Index = 0; First = 'item-01'; Count = '1-5 of 50' }
        @{ Index = 25; First = 'item-24'; Count = '24-28 of 50' }
        @{ Index = 49; First = 'item-46'; Count = '46-50 of 50' }
    ) {
        $fifty = 1..50 | ForEach-Object { @{ Label = 'item-{0:d2}' -f $_ } }
        $lines = @(& $format @{ Title = 'Many'; Item = $fifty; Index = $Index; Help = 'keys'; Width = 80; Height = 10 })

        $lines[1].Substring(2) | Should -Be $First
        $lines[6].Trim() | Should -Be $Count
        @($lines | Where-Object { $_ -like "> item-{0:d2}" -f ($Index + 1) }) | Should -HaveCount 1
        $lines.Count | Should -BeLessThan 10 -Because 'the cursor needs the last line'
    }

    It 'keeps a title, label or detail of several lines on one line (#327)' {
        $item = @(@{ Label = 'node-a'; Detail = "PROBLEM: first`nsecond" })
        $lines = @(& $format @{ Title = "Not connected: one`ntwo"; Item = $item; Index = 0; Width = 80; Height = 24 })

        $lines | Should -Be @('Not connected: one two', '> node-a  PROBLEM: first second')
    }

    It 'cuts every line to the width of the terminal, so nothing wraps' {
        $long = @(@{ Label = 'x' * 100; Detail = 'y' * 100 })
        $lines = @(& $format @{ Title = 't' * 100; Item = $long; Help = 'h' * 100; Width = 40; Height = 24 })

        ($lines | Measure-Object -Property Length -Maximum).Maximum | Should -Be 39
        $lines[0] | Should -BeLike '*...'
    }

    It 'still shows the current item in a very small window' {
        $lines = @(& $format @{ Title = 'a', 'b'; Item = $three; Index = 2; Width = 5; Height = 3 })

        $lines[2] | Should -BeLike '> node*'
    }

    It 'uses colour only without NO_COLOR' {
        $splat = @{ Title = 'Machines'; Item = $three; Index = 0; Width = 80; Height = 24 }
        (& $format $splat) -join '' | Should -Not -Match "$([char]27)"
        $env:NO_COLOR = $null
        $lines = @(& $format $splat)
        $lines[1] | Should -BeLike "$([char]27)*7m> node-a*"
        $lines[2] | Should -BeLike "$([char]27)*PROBLEM*"
    }
}
