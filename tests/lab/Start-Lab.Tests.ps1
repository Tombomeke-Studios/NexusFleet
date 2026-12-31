# Tests for the start scripts of the node lab and the Portainer lab, up to where they start docker. The scripts run from
# a copy in TestDrive, so the real .keys folders are never touched, and "docker" is a function that only stops the script.
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeEach are used in It blocks; the analyzer does not look across script blocks.')]
param()

Describe '<Script>' -ForEach @(
    @{ Lab = 'node-lab'; Script = 'Start-NodeLab.ps1' }
    @{ Lab = 'portainer-lab'; Script = 'Start-PortainerLab.ps1' }
) {
    BeforeEach {
        $folder = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString('N'))
        $null = New-Item -Path $folder -ItemType Directory
        Copy-Item -Path (Join-Path -Path $PSScriptRoot -ChildPath "../../lab/$Lab/*.ps1") -Destination $folder
        $keys = Join-Path -Path $folder -ChildPath '.keys'
        $calls = @{ Docker = 0 }
        function docker { $calls.Docker++; throw 'the first docker command' }
    }

    It 'forgets the host keys of an earlier lab, because a rebuilt image has new ones' {
        $null = New-Item -Path $keys -ItemType Directory
        Set-Content -Path "$keys/known_hosts" -Value '[127.0.0.1]:2230 ssh-ed25519 AAAAold'

        { & "$folder/$Script" } | Should -Throw

        Get-Content -Path "$keys/known_hosts" -Raw | Should -BeNullOrEmpty
    }

    It 'has nothing to remove when there never was a lab' {
        { & "$folder/$Script" -Remove -Confirm:$false } | Should -Not -Throw

        $calls.Docker | Should -Be 0
    }
}
