BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/Get-NexusPublicUrl.ps1')
}

Describe 'Get-NexusPublicUrl' {
    It 'returns the public address the session keeps' {
        $session = [pscustomobject]@{ BaseUrl = 'http://localhost:9400'; PublicUrl = 'https://panel.example.com' }

        Get-NexusPublicUrl -Session $session | Should -Be 'https://panel.example.com'
    }

    It 'returns the address connected to for a session without one' {
        $session = [pscustomobject]@{ BaseUrl = 'https://panel.test' }

        Get-NexusPublicUrl -Session $session | Should -Be 'https://panel.test'
    }
}
