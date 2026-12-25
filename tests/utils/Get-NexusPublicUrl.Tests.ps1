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

    It 'gives every runspace the address when many read the same session at once (#315)' {
        $sessions = @(1..500 | ForEach-Object { [pscustomobject]@{ BaseUrl = 'http://localhost:9400'; PublicUrl = 'https://panel.test' } })
        $barrier = [System.Threading.Barrier]::new(8)
        $definition = ${function:Get-NexusPublicUrl}.ToString()

        # Every answer that is not the public address, and every error.
        $problems = 1..8 | ForEach-Object -ThrottleLimit 8 -Parallel {
            $function:read = $using:definition
            $all = $using:sessions
            $together = $using:barrier
            foreach ($one in $all) {
                $null = $together.SignalAndWait()
                try { read -Session $one | Where-Object { $_ -ne 'https://panel.test' } } catch { $_.Exception.Message }
            }
        }

        $problems | Should -BeNullOrEmpty
    }
}
