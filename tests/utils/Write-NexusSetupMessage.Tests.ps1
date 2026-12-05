BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/Write-NexusSetupMessage.ps1')
}

Describe 'Write-NexusSetupMessage' {
    It 'writes the text to the information stream, never to the output' {
        $output = @(Write-NexusSetupMessage -Message 'Step 1 of 6' -InformationVariable shown 6>$null)

        $output | Should -HaveCount 0
        "$($shown[0])" | Should -Be 'Step 1 of 6'
    }

    It 'accepts an empty line' {
        { Write-NexusSetupMessage -Message '' 6>$null } | Should -Not -Throw
    }
}
