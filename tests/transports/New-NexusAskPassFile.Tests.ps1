BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/transports/New-NexusAskPassFile.ps1')
}

Describe 'New-NexusAskPassFile' {
    It 'writes a program in the given folder that holds no password, only the name of the variable' {
        $path = New-NexusAskPassFile -Folder $TestDrive

        Test-Path -LiteralPath $path | Should -BeTrue
        (Split-Path -Path $path -Parent) | Should -Be ([System.IO.Path]::GetFullPath($TestDrive).TrimEnd([System.IO.Path]::DirectorySeparatorChar))
        Get-Content -LiteralPath $path -Raw | Should -Match 'NEXUSFLEET_SSH_PASSWORD'
    }

    It 'gives every call its own file' {
        $first = New-NexusAskPassFile -Folder $TestDrive
        $second = New-NexusAskPassFile -Folder $TestDrive

        $first | Should -Not -Be $second
    }

    It 'prints the variable as it is, also with characters a shell would change' {
        $path = New-NexusAskPassFile -Folder $TestDrive
        $env:NEXUSFLEET_SSH_PASSWORD = 'a b&c%d$e"f'
        try {
            $printed = if ($IsWindows) { & cmd.exe /c $path } else { & $path }
        }
        finally {
            $env:NEXUSFLEET_SSH_PASSWORD = $null
        }

        ($printed -join '') | Should -Be 'a b&c%d$e"f'
    }

    It 'can only be read and run by this user on Linux and macOS' -Skip:$IsWindows {
        $path = New-NexusAskPassFile -Folder $TestDrive

        [System.IO.File]::GetUnixFileMode($path) | Should -Be ([System.IO.UnixFileMode]'UserRead, UserWrite, UserExecute')
    }
}
