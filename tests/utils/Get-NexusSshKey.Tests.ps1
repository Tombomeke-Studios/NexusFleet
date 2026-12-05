[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeEach are used in AfterEach; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/Get-NexusUserFolder.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/Get-NexusSshKey.ps1')
}

# The real ssh-keygen (it is on every CI machine, with the ssh client). The user folder is TestDrive.
Describe 'Get-NexusSshKey' {
    BeforeEach {
        $savedHome = $env:NEXUSFLEET_HOME
        $env:NEXUSFLEET_HOME = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid())
    }

    AfterEach {
        $env:NEXUSFLEET_HOME = $savedHome
    }

    It 'makes NexusFleet''s own key in the user folder the first time, and reuses it after that' {
        $first = Get-NexusSshKey
        $second = Get-NexusSshKey

        $first.KeyFile | Should -Be (Join-Path -Path (Join-Path -Path $env:NEXUSFLEET_HOME -ChildPath 'ssh') -ChildPath 'nexusfleet_ed25519')
        Test-Path -LiteralPath $first.KeyFile | Should -BeTrue
        $first.PublicKey | Should -Match '^ssh-ed25519 \S+ nexusfleet$'
        $second.PublicKey | Should -Be $first.PublicKey
    }

    It 'reads the public key of a given key from its .pub file' {
        $key = Join-Path -Path $TestDrive -ChildPath 'given'
        Set-Content -LiteralPath $key -Value 'not read'
        Set-Content -LiteralPath "$key.pub" -Value 'ssh-ed25519 AAAAC3fake tom@laptop'

        (Get-NexusSshKey -KeyFile $key).PublicKey | Should -Be 'ssh-ed25519 AAAAC3fake tom@laptop'
    }

    It 'derives the public key with ssh-keygen when there is no .pub file' {
        $key = Join-Path -Path $TestDrive -ChildPath 'nopub'
        $null = & ssh-keygen -q -t ed25519 -N '' -C 'derived' -f $key 2>&1
        Remove-Item -LiteralPath "$key.pub"

        (Get-NexusSshKey -KeyFile $key).PublicKey | Should -Match '^ssh-ed25519 \S+'
    }

    It 'refuses a .pub file that holds no public key' {
        $key = Join-Path -Path $TestDrive -ChildPath 'wrong'
        Set-Content -LiteralPath $key -Value 'x'
        Set-Content -LiteralPath "$key.pub" -Value 'hello'

        { Get-NexusSshKey -KeyFile $key } | Should -Throw '*does not hold an SSH public key*'
    }
}
