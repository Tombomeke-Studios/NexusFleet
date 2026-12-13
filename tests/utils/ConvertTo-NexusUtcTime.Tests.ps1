BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/ConvertTo-NexusUtcTime.ps1')
}

Describe 'ConvertTo-NexusUtcTime' {
    It 'reads an ISO-8601 text as UTC' {
        $time = ConvertTo-NexusUtcTime -Value '2026-12-01T10:30:00.000Z'

        $time | Should -Be ([datetime]::new(2026, 12, 1, 10, 30, 0, [System.DateTimeKind]::Utc))
        $time.Kind | Should -Be 'Utc'
    }

    It 'turns a [datetime] (as Invoke-RestMethod gives it) into UTC' {
        $local = [datetime]::new(2026, 12, 1, 10, 30, 0, [System.DateTimeKind]::Utc).ToLocalTime()

        $time = ConvertTo-NexusUtcTime -Value $local

        $time | Should -Be ([datetime]::new(2026, 12, 1, 10, 30, 0, [System.DateTimeKind]::Utc))
    }

    It 'gives $null for an empty value' {
        ConvertTo-NexusUtcTime -Value $null | Should -BeNullOrEmpty
        ConvertTo-NexusUtcTime -Value '' | Should -BeNullOrEmpty
    }
}
