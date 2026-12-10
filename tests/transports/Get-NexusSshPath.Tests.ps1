BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/transports/Get-NexusSshPath.ps1')
}

Describe 'Get-NexusSshPath' {
    It 'returns the full path of the ssh program' {
        Mock -CommandName Get-Command -MockWith { [pscustomobject]@{ Source = '/usr/bin/ssh' } }

        Get-NexusSshPath | Should -Be '/usr/bin/ssh'
        Should -Invoke -CommandName Get-Command -Times 1 -Exactly -ParameterFilter { $Name -eq 'ssh' -and $CommandType -eq 'Application' }
    }

    It 'says how to install OpenSSH when there is no ssh' {
        Mock -CommandName Get-Command -MockWith { }

        { Get-NexusSshPath } | Should -Throw '*ssh client was not found*OpenSSH*'
    }
}
