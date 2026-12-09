BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/Read-NexusInputLine.ps1')
}

# The real reading is checked by hand and by the guided-setup journey; here only that it reads the console's input.
Describe 'Read-NexusInputLine' {
    It 'returns the next line of the console input' {
        $saved = [System.Console]::In
        try {
            [System.Console]::SetIn([System.IO.StringReader]::new("nxi_line`nsecond"))
            Read-NexusInputLine | Should -Be 'nxi_line'
            Read-NexusInputLine | Should -Be 'second'
            Read-NexusInputLine | Should -BeNullOrEmpty
        }
        finally {
            [System.Console]::SetIn($saved)
        }
    }
}
