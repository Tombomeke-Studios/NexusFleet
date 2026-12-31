# Runs the script that puts the TLS files on the NexusInfra server (K55) for real, in bash on this computer, with the fake
# docker of LocalShell.ps1. The real docker compose: tests/connectors/NexusInfra/Install-NexusServerFile.Integration.Tests.ps1.
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks and mocks; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force -PassThru
    . (Join-Path -Path $PSScriptRoot -ChildPath 'LocalShell.ps1')
    $savedUserFolder = $env:NEXUSFLEET_HOME
    $install = { & $module { param($Config, $Folder) Install-NexusServerFile -Config $Config -Folder $Folder } $config $files }
}

AfterAll {
    $env:NEXUSFLEET_HOME = $savedUserFolder
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'Install-NexusServerFile, in a real shell (K55)' -Tag 'LocalShell' -Skip:(-not $IsLinux) {
    BeforeEach {
        $folder = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString('N'))
        Initialize-LocalShell -Path $folder
        Add-LocalProgram -Path $folder -Name 'sleep' -Text "#!/bin/bash`nexit 0`n"
        $env:NEXUSFLEET_HOME = "$folder/home"
        # A space in the path: every use of it must be quoted.
        $server = "$folder/nexus infra"
        $null = New-Item -Path $server -ItemType Directory
        Set-Content -Path "$server/docker-compose.yml" -Value 'services: {}'
        Set-Content -Path "$server/.env" -Value 'RABBITMQ_USER=nexus'
        $config = Get-LocalConfig -Module $module -Path $folder
        $config.ControlPlane.EnvFile = "$server/.env"
        $files = "$folder/files"
        $null = Export-NexusFleetCertificate -ServerFolder $files -BrokerHost 'cp.example.com'
        $log = "$folder/compose.log"
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -MockWith {
            Invoke-LocalShellCommand -Path $folder -Command $Command -Secret $PesterBoundParameters.Secret
        }
        $listing = { @(Get-ChildItem -Path $server -Recurse -Force -File | ForEach-Object { "$($_.FullName.Substring($server.Length + 1)) $((Get-FileHash -Path $_.FullName).Hash)" } | Sort-Object) }
    }

    It 'puts every file in its place, readable for the broker, in a folder nobody else can open' {
        & $install

        foreach ($name in 'nexusfleet-ca.pem', 'docker-compose.override.yml', 'broker-tls/tls.conf', 'broker-tls/broker.crt', 'broker-tls/broker.key') {
            Get-Content -Path "$server/$name" -Raw | Should -BeExactly (Get-Content -Path "$files/$name" -Raw) -Because $name
        }
        [string][System.IO.File]::GetUnixFileMode("$server/broker-tls") | Should -Be 'UserExecute, UserWrite, UserRead'
        [string][System.IO.File]::GetUnixFileMode("$server/broker-tls/broker.key") | Should -Match 'OtherRead'
        Test-Path -Path "$server/.nexusfleet-previous" | Should -BeFalse
    }

    It 'starts only the broker and the orchestrator again, and never downloads another version' {
        & $install

        $up = @(Get-Content -Path $log | Where-Object { $_ -match ' up ' })
        $up | Should -HaveCount 1
        $up[0] | Should -Match 'up -d --no-deps --pull never rabbitmq orchestrator$'
    }

    It 'asks the broker as its own user, because a cookie made by root would keep it from starting' {
        & $install

        Get-Content -Path $log | Where-Object { $_ -match ' exec ' } | Should -Match 'exec -T -u rabbitmq rabbitmq rabbitmq-diagnostics'
    }

    It 'never puts the private key in the command, only on stdin' {
        & $install

        $key = [Convert]::ToBase64String([System.IO.File]::ReadAllBytes("$files/broker-tls/broker.key"))
        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusHostCommand -Times 1 -Exactly -ParameterFilter { -not $Command.Contains($key) -and $Secret.Count -eq 5 }
    }

    It 'can run again, over its own files' {
        & $install
        $null = Export-NexusFleetCertificate -ServerFolder $files -BrokerHost 'cp.example.com'

        & $install

        Get-Content -Path "$server/broker-tls/broker.crt" -Raw | Should -BeExactly (Get-Content -Path "$files/broker-tls/broker.crt" -Raw)
    }

    It 'puts everything back when <Name>' -ForEach @(
        @{ Name = 'docker compose refuses'; Flag = 'composefail'; Reason = 'port 5671 is already allocated' }
        @{ Name = 'the broker does not listen with TLS'; Flag = 'notls'; Reason = 'does not listen on port 5671' }
    ) {
        $before = & $listing
        $null = New-Item -Path "$folder/$Flag" -ItemType File

        { & $install } | Should -Throw -ErrorId 'NexusFleet.ServerFilesFailed*' -ExpectedMessage "*$Reason*the broker says why*everything was put back*Fix:*"

        & $listing | Should -Be $before
        @(Get-Content -Path $log | Where-Object { $_ -match ' up ' }) | Should -HaveCount 2 -Because 'the old situation is started again'
    }

    It 'puts back the files of an earlier time too' {
        & $install
        $before = & $listing
        $null = Export-NexusFleetCertificate -ServerFolder $files -BrokerHost 'cp.example.com'
        $null = New-Item -Path "$folder/notls" -ItemType File

        { & $install } | Should -Throw

        & $listing | Should -Be $before
    }

    It 'changes nothing when <Name>' -ForEach @(
        @{ Name = 'there is an override of somebody else'; Prepare = { Set-Content -Path "$server/docker-compose.override.yml" -Value 'services: {}' }; Reason = '*not made by NexusFleet*by hand*' }
        @{ Name = 'COMPOSE_FILE leaves the override out'; Prepare = { Add-Content -Path "$server/.env" -Value 'COMPOSE_FILE=docker-compose.yml:docker-compose.gpu.yml' }; Reason = '*COMPOSE_FILE*by hand*' }
        @{ Name = 'NexusInfra does not run from that folder'; Prepare = { $null = New-Item -Path "$folder/nocompose" -ItemType File }; Reason = '*does not run from that folder*EnvFile*' }
        @{ Name = 'there is no compose file'; Prepare = { Remove-Item -Path "$server/docker-compose.yml" }; Reason = '*no docker-compose.yml*EnvFile*' }
        @{ Name = 'the folder does not exist'; Prepare = { $config.ControlPlane.EnvFile = "$folder/nowhere/.env" }; Reason = '*does not exist*EnvFile*' }
    ) {
        . $Prepare
        $before = & $listing

        { & $install } | Should -Throw -ErrorId 'NexusFleet.ServerFilesFailed*' -ExpectedMessage $Reason

        & $listing | Should -Be $before
        if (Test-Path -Path $log) { Get-Content -Path $log | Should -Not -Match ' up ' }
    }

    It 'accepts a COMPOSE_FILE that names the override' {
        Add-Content -Path "$server/.env" -Value 'COMPOSE_FILE=docker-compose.yml:docker-compose.override.yml'

        { & $install } | Should -Not -Throw
    }
}

Describe 'Wait-NexusPanel' {
    BeforeEach {
        Mock -ModuleName NexusFleet -CommandName Get-NexusSession -MockWith { [pscustomobject]@{ PSTypeName = 'NexusFleet.Session'; BaseUrl = 'https://panel.test'; Token = [System.Net.NetworkCredential]::new('', 'nxi_test').SecurePassword; TimeoutSeconds = 5; RetryCount = 0 } }
        Mock -ModuleName NexusFleet -CommandName Start-Sleep -MockWith { }
        $calls = @{ Count = 0 }
    }

    It 'returns true as soon as NexusInfra answers' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith { $calls.Count++; if ($calls.Count -lt 3) { throw 'down' } }

        & $module { Wait-NexusPanel -Attempts 5 } | Should -BeTrue
        $calls.Count | Should -Be 3
    }

    It 'returns false when it never does' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -MockWith { throw 'down' }

        & $module { Wait-NexusPanel -Attempts 2 } | Should -BeFalse
        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusApi -Times 2 -Exactly
    }
}
