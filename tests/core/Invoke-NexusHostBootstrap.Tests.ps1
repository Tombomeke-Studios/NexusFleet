[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks and mocks; the analyzer does not look across script blocks.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Test data: fake passwords, never real ones.')]
param()

BeforeAll {
    foreach ($file in 'core/ConvertTo-NexusCommandResult', 'transports/New-NexusAskPassFile', 'transports/Invoke-NexusSshClient',
        'transports/Invoke-NexusHostCommand', 'utils/Initialize-NexusRunContext', 'utils/Write-NexusLog', 'utils/Get-NexusSshParameter',
        'utils/ConvertFrom-NexusFactLine', 'core/Invoke-NexusHostBootstrap') {
        . (Join-Path -Path $PSScriptRoot -ChildPath "../../src/$file.ps1")
    }

    $hostInfo = [pscustomobject]@{
        PSTypeName = 'NexusFleet.Host'; Name = 'node-192-168-0-50'; Address = '192.168.0.50'; Port = 22; User = 'tom'
        Location = 'home'; Role = $null; KeyFile = '/keys/nexusfleet_ed25519'; AgentUrl = 'http://192.168.0.50:9100'
    }
    $config = @{ Ssh = @{ ConnectTimeoutSeconds = 7; KnownHostsFile = '' } }
    $publicKey = 'ssh-ed25519 AAAAC3fakekey nexusfleet'
    $password = ConvertTo-SecureString -String 'login-fake' -AsPlainText -Force

    function ConvertFrom-Secure { param([securestring]$Value) [System.Net.NetworkCredential]::new('', $Value).Password }
}

Describe 'Invoke-NexusHostBootstrap' {
    BeforeEach {
        $seen = @{}
        $answer = @{ ExitCode = 0; StdOut = @('key=added', 'sudo=configured'); StdErr = @() }
        Mock -CommandName Invoke-NexusHostCommand -MockWith {
            $seen.Password = $Password
            $seen.Secret = $Secret
            $seen.KeyFile = $KeyFile
            $seen.UserName = $UserName
            $seen.Command = $Command
            ConvertTo-NexusCommandResult -HostName '192.168.0.50' -ExitCode $answer.ExitCode -StdOut $answer.StdOut -StdErr $answer.StdErr
        }
    }

    Context 'what it sends' {
        It 'logs in with the password, as the host''s user, with the key that will be put on the host' {
            $null = Invoke-NexusHostBootstrap -HostInfo $hostInfo -Config $config -Password $password -PublicKey $publicKey

            ConvertFrom-Secure $seen.Password | Should -Be 'login-fake'
            $seen.UserName | Should -Be 'tom'
            $seen.KeyFile | Should -Be '/keys/nexusfleet_ed25519'
        }

        It 'sends the public key and then the sudo password on stdin, never in the command' {
            $sudo = ConvertTo-SecureString -String 'sudo-fake' -AsPlainText -Force

            $null = Invoke-NexusHostBootstrap -HostInfo $hostInfo -Config $config -Password $password -SudoPassword $sudo -PublicKey $publicKey

            $seen.Secret.Count | Should -Be 2
            ConvertFrom-Secure $seen.Secret[0] | Should -Be $publicKey
            ConvertFrom-Secure $seen.Secret[1] | Should -Be 'sudo-fake'
            $seen.Command | Should -Not -Match 'sudo-fake|login-fake|AAAAC3fakekey'
        }

        It 'uses the login password for sudo when no sudo password is given (on Ubuntu they are the same)' {
            $null = Invoke-NexusHostBootstrap -HostInfo $hostInfo -Config $config -Password $password -PublicKey $publicKey

            ConvertFrom-Secure $seen.Secret[1] | Should -Be 'login-fake'
        }

        It 'checks the sudoers line with visudo before it is installed' {
            $null = Invoke-NexusHostBootstrap -HostInfo $hostInfo -Config $config -Password $password -PublicKey $publicKey

            $seen.Command | Should -Match 'visudo -cqf'
            $seen.Command | Should -Match 'sudo -S'
            $seen.Command | Should -Match '/etc/sudoers.d/nexusfleet-\$user'
        }

        It 'refuses text that is not a public key' {
            { Invoke-NexusHostBootstrap -HostInfo $hostInfo -Config $config -Password $password -PublicKey 'hello' } | Should -Throw
        }
    }

    Context 'the result' {
        It 'reports a prepared host as changed' {
            $result = Invoke-NexusHostBootstrap -HostInfo $hostInfo -Config $config -Password $password -PublicKey $publicKey

            $result.PSObject.TypeNames | Should -Contain 'NexusFleet.BootstrapResult'
            $result.Host | Should -Be 'node-192-168-0-50'
            $result.Success | Should -BeTrue
            $result.Changed | Should -BeTrue
            $result.Detail | Should -Be 'key added; sudo without a password set up (/etc/sudoers.d/nexusfleet-tom)'
            $result.Error | Should -BeNullOrEmpty
        }

        It 'reports a host that was already ready as not changed' {
            $answer.StdOut = @('key=present', 'sudo=present')

            $result = Invoke-NexusHostBootstrap -HostInfo $hostInfo -Config $config -Password $password -PublicKey $publicKey

            $result.Success | Should -BeTrue
            $result.Changed | Should -BeFalse
            $result.Detail | Should -Be 'key was already there; sudo without a password was already possible'
        }

        It 'says that sudo was installed for root' {
            $answer.StdOut = @('key=added', 'sudo=installed')

            (Invoke-NexusHostBootstrap -HostInfo $hostInfo -Config $config -Password $password -PublicKey $publicKey).Detail |
                Should -Be 'key added; sudo installed'
        }

        It 'explains a refused password, with a Fix' {
            $answer.ExitCode = 255
            $answer.StdOut = @()
            $answer.StdErr = @('tom@192.168.0.50: Permission denied (publickey,password).')

            $result = Invoke-NexusHostBootstrap -HostInfo $hostInfo -Config $config -Password $password -PublicKey $publicKey

            $result.Success | Should -BeFalse
            $result.Changed | Should -BeFalse
            $result.Error | Should -Match 'refused the password for tom'
            $result.Error | Should -Match 'Fix:'
        }

        It 'reports a host it cannot reach' {
            $answer.ExitCode = 255
            $answer.StdOut = @()
            $answer.StdErr = @('ssh: connect to host 192.168.0.50 port 22: Connection refused')

            (Invoke-NexusHostBootstrap -HostInfo $hostInfo -Config $config -Password $password -PublicKey $publicKey).Error |
                Should -Match 'cannot reach 192.168.0.50:22.*Connection refused'
        }

        It 'passes on why sudo could not be set up' {
            $answer.ExitCode = 95
            $answer.StdOut = @('key=added')
            $answer.StdErr = @('sudo refused: the sudo password is wrong, or tom may not use sudo at all')

            $result = Invoke-NexusHostBootstrap -HostInfo $hostInfo -Config $config -Password $password -PublicKey $publicKey

            $result.Success | Should -BeFalse
            $result.Error | Should -Match 'exit 95.*sudo password is wrong'
        }

        It 'never throws, also when the transport does' {
            Mock -CommandName Invoke-NexusHostCommand -MockWith { throw 'ssh is gone' }

            $result = Invoke-NexusHostBootstrap -HostInfo $hostInfo -Config $config -Password $password -PublicKey $publicKey

            $result.Success | Should -BeFalse
            $result.Error | Should -Match 'failed unexpectedly: ssh is gone'
        }

        It 'logs the outcome in the host''s log, without a password' {
            $savedHome = $env:NEXUSFLEET_HOME
            $env:NEXUSFLEET_HOME = $TestDrive
            try {
                $runContext = Initialize-NexusRunContext -LogRoot (Join-Path -Path $TestDrive -ChildPath 'logs')
                $null = Invoke-NexusHostBootstrap -HostInfo $hostInfo -Config $config -Password $password -PublicKey $publicKey -RunContext $runContext

                $log = Get-Content -LiteralPath (Join-Path -Path $runContext.LogDirectory -ChildPath 'node-192-168-0-50.log') -Raw
                $log | Should -Match 'Bootstrap'
                $log | Should -Match 'key added'
                $log | Should -Not -Match 'login-fake'
            }
            finally {
                $env:NEXUSFLEET_HOME = $savedHome
            }
        }
    }

    # The script itself, run by the local sh with HOME in TestDrive: the key part is the same on every Linux. The CI
    # machines may use sudo without a password, so the sudo part answers "present" there.
    Context 'the script, run by a real sh' -Skip:$IsWindows {
        BeforeEach {
            $fakeHome = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid())
            $null = New-Item -ItemType Directory -Path $fakeHome
            Mock -CommandName Invoke-NexusHostCommand -MockWith {
                $lines = foreach ($item in $Secret) { [System.Net.NetworkCredential]::new('', $item).Password + "`n" }
                $env:HOME_FOR_TEST = $fakeHome
                $out = (-join $lines) | & sh -c "HOME=`"`$HOME_FOR_TEST`"; export HOME; $Command" 2>&1
                $code = $LASTEXITCODE
                $stdOut = @($out | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] } | ForEach-Object { "$_" })
                ConvertTo-NexusCommandResult -HostName 'local' -ExitCode $code -StdOut $stdOut
            }
        }

        It 'adds the key once, with safe modes, and a second run changes nothing' -Skip:(-not (Get-Command -Name sudo -ErrorAction SilentlyContinue)) {
            $first = Invoke-NexusHostBootstrap -HostInfo $hostInfo -Config $config -Password $password -PublicKey $publicKey
            $second = Invoke-NexusHostBootstrap -HostInfo $hostInfo -Config $config -Password $password -PublicKey $publicKey

            $authorized = Join-Path -Path $fakeHome -ChildPath '.ssh/authorized_keys'
            @(Get-Content -LiteralPath $authorized) | Should -Be @($publicKey)
            [System.IO.File]::GetUnixFileMode($authorized) | Should -Be ([System.IO.UnixFileMode]'UserRead, UserWrite')
            $first.Detail | Should -Match '^key added'
            $second.Detail | Should -Match '^key was already there'
        }
    }
}
