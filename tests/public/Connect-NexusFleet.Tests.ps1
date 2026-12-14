# Connect-NexusFleet: the platform comes from -Platform or the config, must agree with the config, and the platform's
# own check is the connector's Connect operation. The NexusInfra check itself is in Connect-NexusInfra.Tests.ps1,
# which runs through Connect-NexusFleet too (Connect-NexusInfra is its short form).
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks and mocks; the analyzer does not look across script blocks.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Test data: a fake token, never a real secret.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force -PassThru
    # A second platform whose Connect only says who is connected, so the tests need no API.
    & $module {
        Register-NexusConnector -Name 'TestPlatform' -Operation @{
            Connect = { param([hashtable]$Context) [pscustomobject]@{ User = 'robot'; Role = 'admin'; Features = @('x'); Url = $Context.Api.BaseUrl } }
        }
    }

    $token = ConvertTo-SecureString -String 'nxi_ConnectFleetToken' -AsPlainText -Force
    $config = @{
        Platform = 'NexusInfra'
        Api      = @{ BaseUrl = 'https://panel.test'; TimeoutSeconds = 30; RetryCount = 2; AllowUnencryptedHttp = $false; SecretName = 'NexusFleet-ApiToken' }
    }
    $testConfig = @{ Platform = 'TestPlatform'; Api = $config.Api }
}

AfterAll {
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'Connect-NexusFleet' {
    BeforeEach {
        $runContext = & $module { param($Root) Initialize-NexusRunContext -LogRoot $Root } $TestDrive
        Mock -ModuleName NexusFleet -CommandName Initialize-NexusRunContext -MockWith { $runContext }
        Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith { $testConfig }
        Mock -ModuleName NexusFleet -CommandName Save-NexusStoredToken -MockWith { }
        & $module { $script:NexusSession = $null }
    }

    It 'says how to write the panel address when the scheme is missing (#229)' {
        { Connect-NexusFleet -BaseUrl 'panel.example.com' -Token (ConvertTo-SecureString -String 'nxi_x' -AsPlainText -Force) } |
            Should -Throw -ExpectedMessage "*'panel.example.com' is not a panel address: start it with https://*"
    }

    It 'connects to the platform of the config through its Connect operation' {
        $connection = Connect-NexusFleet -Token $token

        $connection.PSObject.TypeNames | Should -Contain 'NexusFleet.Connection'
        $connection.Platform | Should -Be 'TestPlatform'
        $connection.User | Should -Be 'robot'
        $connection.PlatformRole | Should -Be 'admin'
        $session = & $module { Get-NexusSession }
        $session.Platform | Should -Be 'TestPlatform'
        $session.Features | Should -Be @('x')
        $session.BaseUrl | Should -Be 'https://panel.test'
    }

    It 'skips the certificate check only with Api.SkipCertificateCheck, warns once, and keeps it in the session (K40)' {
        & $module {
            if (-not $script:NexusConnectorRegistry.ContainsKey('CertPlatform')) {
                Register-NexusConnector -Name 'CertPlatform' -Operation @{
                    Connect = { param([hashtable]$Context) [pscustomobject]@{ User = "skip=$($Context.Api.SkipCertificateCheck)"; Role = 'admin'; Features = @() } }
                }
            }
        }
        $selfSigned = @{ Platform = 'CertPlatform'; Api = $config.Api.Clone() }
        $selfSigned.Api.SkipCertificateCheck = $true
        Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith { $selfSigned }

        $connection = Connect-NexusFleet -Token $token -WarningVariable warnings -WarningAction SilentlyContinue

        $connection.User | Should -Be 'skip=True'
        @($warnings | Where-Object { "$_" -like '*does not check the certificate of panel.test*' }) | Should -HaveCount 1
        (& $module { Get-NexusSession }).SkipCertificateCheck | Should -BeTrue
    }

    It 'checks certificates without the config switch, and says nothing about it (K40)' {
        & $module {
            if (-not $script:NexusConnectorRegistry.ContainsKey('CertPlatform')) {
                Register-NexusConnector -Name 'CertPlatform' -Operation @{
                    Connect = { param([hashtable]$Context) [pscustomobject]@{ User = "skip=$($Context.Api.SkipCertificateCheck)"; Role = 'admin'; Features = @() } }
                }
            }
        }
        Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith { @{ Platform = 'CertPlatform'; Api = $config.Api } }

        $connection = Connect-NexusFleet -Token $token -WarningVariable warnings -WarningAction SilentlyContinue

        $connection.User | Should -Be 'skip=False'
        $warnings | Should -BeNullOrEmpty
        (& $module { Get-NexusSession }).SkipCertificateCheck | Should -BeFalse
    }

    It 'accepts -Platform when it is the platform of the config' {
        (Connect-NexusFleet -Platform 'TestPlatform' -Token $token).Platform | Should -Be 'TestPlatform'
    }

    It 'refuses a -Platform that is not the platform of the config, before anything is sent' {
        { Connect-NexusFleet -Platform 'NexusInfra' -Token $token } |
            Should -Throw -ErrorId 'NexusFleet.PlatformMismatch*' -ExpectedMessage "*Platform = 'TestPlatform'*config/nexusinfra.local.psd1*"
        & $module { $script:NexusSession } | Should -BeNullOrEmpty
    }

    It 'names the platforms there are for a platform no connector has' {
        Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith { @{ Platform = 'Nope'; Api = $config.Api } }

        { Connect-NexusFleet -Token $token } | Should -Throw -ErrorId 'NexusFleet.UnknownPlatform*'
    }

    It 'names the platform and the operation when the platform cannot connect' {
        & $module { if (-not $script:NexusConnectorRegistry.ContainsKey('Silent')) { Register-NexusConnector -Name 'Silent' } }
        Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith { @{ Platform = 'Silent'; Api = $config.Api } }

        { Connect-NexusFleet -Token $token } | Should -Throw -ErrorId 'NexusFleet.OperationNotSupported*' -ExpectedMessage "*'Silent'*Connect*"
    }

    It 'logs the platform it connects to' {
        $null = Connect-NexusFleet -Token $token

        $log = Get-Content -Path (Join-Path -Path $runContext.LogDirectory -ChildPath 'run.log') -Raw
        $log | Should -Match 'Connecting to TestPlatform at https://panel.test'
        $log | Should -Match 'Connected to https://panel.test as robot \(admin\)'
    }
}

Describe 'Connect-NexusInfra, the short form' {
    BeforeEach {
        $runContext = & $module { param($Root) Initialize-NexusRunContext -LogRoot $Root } $TestDrive
        Mock -ModuleName NexusFleet -CommandName Initialize-NexusRunContext -MockWith { $runContext }
        Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith { $config }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $Path -eq '/me' } -MockWith {
            [pscustomobject]@{ email = 'tom@example.com'; platformRole = 'owner' }
        }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $Path -ne '/me' } -MockWith { }
    }

    It 'is Connect-NexusFleet -Platform NexusInfra' {
        $connection = Connect-NexusInfra -Token $token

        $connection.Platform | Should -Be 'NexusInfra'
        (& $module { Get-NexusSession }).Platform | Should -Be 'NexusInfra'
    }

    It 'refuses to connect when the config chose another platform' {
        Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith { $testConfig }

        { Connect-NexusInfra -Token $token } | Should -Throw -ErrorId 'NexusFleet.PlatformMismatch*'
    }
}
