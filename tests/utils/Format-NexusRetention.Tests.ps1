BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/Format-NexusRetention.ps1')
}

Describe 'Format-NexusRetention' {
    It 'describes <KeepLast>/<KeepDays> as <Expected>' -ForEach @(
        @{ KeepLast = 0; KeepDays = 0; Expected = 'keep every backup' }
        @{ KeepLast = 7; KeepDays = 0; Expected = 'keep the last 7' }
        @{ KeepLast = 0; KeepDays = 30; Expected = 'keep 30 days' }
        @{ KeepLast = 7; KeepDays = 30; Expected = 'keep the last 7, at most 30 days' }
    ) {
        Format-NexusRetention -KeepLast $KeepLast -KeepDays $KeepDays | Should -Be $Expected
    }
}
