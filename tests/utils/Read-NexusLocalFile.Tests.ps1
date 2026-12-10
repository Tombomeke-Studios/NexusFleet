BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/Read-NexusLocalFile.ps1')
    # Pester can only mock a command that exists, and Windows has no sudo: a stand-in that the mocks replace.
    function sudo { throw 'the real sudo must never run in a unit test' }
}

Describe 'Read-NexusLocalFile' {
    It 'returns the text of a file this user may read, without sudo' {
        $file = Join-Path -Path $TestDrive -ChildPath 'plain.env'
        Set-Content -Path $file -Value 'RABBITMQ_USER=nexusinfra'
        Mock -CommandName sudo -MockWith { 'never' }

        Read-NexusLocalFile -Path $file | Should -BeLike 'RABBITMQ_USER=nexusinfra*'
        Should -Invoke -CommandName sudo -Times 0 -Exactly
    }

    Context 'a file only root may read (NexusInfra''s .env on the control plane)' -Skip:$IsWindows {
        BeforeEach {
            Mock -CommandName Get-Command -ParameterFilter { $Name -eq 'sudo' } -MockWith { [pscustomobject]@{ Source = '/usr/bin/sudo' } }
        }

        It 'reads it with sudo -n cat (never a password prompt)' {
            Mock -CommandName sudo -MockWith { $global:LASTEXITCODE = 0; 'RABBITMQ_USER=nexusinfra'; 'RABBITMQ_PASS=secret' }

            $text = Read-NexusLocalFile -Path '/opt/nexus infra/.env'

            $text | Should -Be "RABBITMQ_USER=nexusinfra`nRABBITMQ_PASS=secret`n"
            Should -Invoke -CommandName sudo -Times 1 -Exactly
        }

        It 'returns nothing when sudo needs a password or the file is not there' {
            Mock -CommandName sudo -MockWith { $global:LASTEXITCODE = 1 }

            Read-NexusLocalFile -Path '/opt/nexusinfra/.env' | Should -BeNullOrEmpty
        }
    }

    It 'returns nothing without asking sudo when there is no sudo' {
        Mock -CommandName Get-Command -ParameterFilter { $Name -eq 'sudo' } -MockWith { }
        Mock -CommandName sudo -MockWith { 'never' }

        Read-NexusLocalFile -Path (Join-Path -Path $TestDrive -ChildPath 'missing.env') | Should -BeNullOrEmpty
        Should -Invoke -CommandName sudo -Times 0 -Exactly
    }
}
