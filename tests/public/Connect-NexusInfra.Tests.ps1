[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks and mocks; the analyzer does not look across script blocks.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Test data: a fake token, never a real secret.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force -PassThru

    $plainToken = 'nxi_ConnectTestToken123'
    $token = ConvertTo-SecureString -String $plainToken -AsPlainText -Force
    $config = @{
        Api = @{ BaseUrl = 'https://panel.test'; TimeoutSeconds = 30; RetryCount = 2; AllowUnencryptedHttp = $false; SecretName = 'NexusFleet-ApiToken' }
    }

    # Builds the error Invoke-NexusApi throws, with the given error id.
    function Get-ApiError {
        param([string]$ErrorId, [string]$Message)
        [System.Management.Automation.ErrorRecord]::new([System.InvalidOperationException]::new($Message), $ErrorId, 'PermissionDenied', $null)
    }
}

AfterAll {
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'Connect-NexusInfra' {
    BeforeEach {
        # Logs go to TestDrive, not to ./logs.
        $runContext = & $module { param($Root) Initialize-NexusRunContext -LogRoot $Root } $TestDrive
        Mock -ModuleName NexusFleet -CommandName Initialize-NexusRunContext -MockWith { $runContext }
        Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith { $config }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $Path -eq '/me' } -MockWith {
            [pscustomobject]@{ id = 'user-1'; email = 'tom@example.com'; platformRole = 'owner' }
        }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $Path -eq '/users' } -MockWith { @() }
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $Path -eq '/config' } -MockWith {
            [pscustomobject]@{ edition = 'community'; features = @('agent-link') }
        }
        Mock -ModuleName NexusFleet -CommandName Save-NexusStoredToken -MockWith { }
        Mock -ModuleName NexusFleet -CommandName Get-NexusStoredToken -MockWith { $token }
        Mock -ModuleName NexusFleet -CommandName Save-NexusUserConfig -MockWith { 'TestDrive/config.psd1' }
        Mock -ModuleName NexusFleet -CommandName Read-NexusAnswer -MockWith { throw "unexpected question: $Prompt" }
        & $module { $script:NexusSession = $null }
    }

    It 'checks the account with GET /me and the admin scope with GET /users' {
        $null = Connect-NexusInfra -Token $token

        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusApi -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/me' -and $Method -eq 'GET' -and $BaseUrl -eq 'https://panel.test' -and $Token -is [securestring]
        }
        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusApi -Times 1 -Exactly -ParameterFilter { $Path -eq '/users' }
    }

    It 'returns a connection object without the token and keeps the session in the module' {
        $connection = Connect-NexusInfra -Token $token

        $connection.PSObject.TypeNames | Should -Contain 'NexusFleet.Connection'
        $connection.BaseUrl | Should -Be 'https://panel.test'
        $connection.User | Should -Be 'tom@example.com'
        $connection.PlatformRole | Should -Be 'owner'
        $connection.PSObject.Properties.Name | Should -Not -Contain 'Token'

        $session = & $module { Get-NexusSession }
        $session.Token | Should -Be $token
        $session.User | Should -Be 'tom@example.com'
    }

    It 'keeps the features the control plane lists in GET /config on the session' {
        $null = Connect-NexusInfra -Token $token

        (& $module { Get-NexusSession }).Features | Should -Be @('agent-link')
    }

    It 'keeps no features for a control plane that lists none (NexusInfra 0.4.0), or whose GET /config fails' -ForEach @(
        @{ Answer = { [pscustomobject]@{ edition = 'community' } } }
        @{ Answer = { throw 'unreachable' } }
    ) {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $Path -eq '/config' } -MockWith $Answer

        $null = Connect-NexusInfra -Token $token

        @((& $module { Get-NexusSession }).Features) | Should -HaveCount 0
    }

    Context 'the address the nodes are told (K25)' {
        It 'keeps the panel''s public address when connected on localhost, as on the control plane itself' {
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $Path -eq '/config' } -MockWith {
                [pscustomobject]@{ features = @('agent-link'); panelUrl = 'https://panel.example.com/' }
            }

            $null = Connect-NexusInfra -BaseUrl 'http://localhost:9400' -Token $token

            $session = & $module { Get-NexusSession }
            $session.BaseUrl | Should -Be 'http://localhost:9400'
            $session.PublicUrl | Should -Be 'https://panel.example.com'
        }

        It 'keeps the address connected to when that is not localhost, whatever the platform says' {
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $Path -eq '/config' } -MockWith {
                [pscustomobject]@{ features = @(); panelUrl = 'https://panel.example.com' }
            }

            $null = Connect-NexusInfra -Token $token

            (& $module { Get-NexusSession }).PublicUrl | Should -Be 'https://panel.test'
        }

        It 'keeps localhost when the platform gives no usable public address (<Why>)' -ForEach @(
            @{ Why = 'NexusInfra without panelUrl'; Answer = [pscustomobject]@{ features = @() } }
            @{ Why = 'PANEL_URL not set'; Answer = [pscustomobject]@{ features = @(); panelUrl = $null } }
            @{ Why = 'a panelUrl on localhost'; Answer = [pscustomobject]@{ features = @(); panelUrl = 'http://127.0.0.1:9400' } }
        ) {
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $Path -eq '/config' } -MockWith { $Answer }

            $null = Connect-NexusInfra -BaseUrl 'http://localhost:9400' -Token $token

            (& $module { Get-NexusSession }).PublicUrl | Should -Be 'http://localhost:9400'
        }
    }

    It 'uses -BaseUrl instead of the configured address when given' {
        $null = Connect-NexusInfra -BaseUrl 'https://other.test' -Token $token

        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $BaseUrl -eq 'https://other.test' }
    }

    Context 'the simple path: remember the panel, ask the token (F1, F7)' {
        It 'remembers -BaseUrl in the user settings after a successful connection' {
            Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith {
                @{ Api = @{ BaseUrl = 'https://other.test'; TimeoutSeconds = 30; RetryCount = 2; AllowUnencryptedHttp = $false; SecretName = 'NexusFleet-ApiToken' } }
            }

            $connection = Connect-NexusInfra -BaseUrl 'https://other.test' -Token $token -WarningVariable warnings -WarningAction SilentlyContinue

            Should -Invoke -ModuleName NexusFleet -CommandName Save-NexusUserConfig -Times 1 -Exactly -ParameterFilter {
                $Setting['Api.BaseUrl'] -eq 'https://other.test' -and -not $Setting.ContainsKey('Api.AllowUnencryptedHttp')
            }
            $connection.Remembered | Should -BeTrue
            $warnings | Should -HaveCount 0
        }

        It 'remembers nothing without -BaseUrl, with -WhatIf, or when the connection fails' {
            $null = Connect-NexusInfra -Token $token
            $null = Connect-NexusInfra -BaseUrl 'https://other.test' -Token $token -WhatIf
            Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $Path -eq '/me' } -MockWith {
                throw (Get-ApiError -ErrorId 'NexusApi.Unreachable' -Message 'cannot reach the panel at https://typo.test')
            }
            { Connect-NexusInfra -BaseUrl 'https://typo.test' -Token $token } | Should -Throw -ErrorId 'NexusApi.Unreachable*'

            Should -Invoke -ModuleName NexusFleet -CommandName Save-NexusUserConfig -Times 0 -Exactly
        }

        It 'warns when a local config file overrules the remembered address' {
            $null = Connect-NexusInfra -BaseUrl 'https://other.test' -Token $token -WarningVariable warnings -WarningAction SilentlyContinue

            $warnings | Should -HaveCount 1
            "$($warnings[0])" | Should -Match 'https://other\.test is remembered, but a local config file .* sets Api\.BaseUrl to https://panel\.test'
        }

        It 'allows http:// to another machine with -AllowUnencryptedHttp, warns once, and remembers it' {
            Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith {
                @{ Api = @{ BaseUrl = 'http://192.168.0.117:9400'; TimeoutSeconds = 30; RetryCount = 2; AllowUnencryptedHttp = $false; SecretName = 'NexusFleet-ApiToken' } }
            }

            $null = Connect-NexusInfra -BaseUrl 'http://192.168.0.117:9400' -AllowUnencryptedHttp -Token $token -WarningVariable warnings -WarningAction SilentlyContinue

            $warnings | Should -HaveCount 1
            "$($warnings[0])" | Should -Match 'unencrypted \(http://\) to 192\.168\.0\.117'
            (& $module { Get-NexusSession }).AllowUnencryptedHttp | Should -BeTrue
            Should -Invoke -ModuleName NexusFleet -CommandName Save-NexusUserConfig -Times 1 -Exactly -ParameterFilter {
                $Setting['Api.AllowUnencryptedHttp'] -eq $true -and $Setting['Api.BaseUrl'] -eq 'http://192.168.0.117:9400'
            }
        }

        It 'asks for the token (hidden) when none is stored (<ErrorId>), and stores it after connecting' -ForEach @(
            @{ ErrorId = 'NexusFleet.TokenNotStored' }
            @{ ErrorId = 'NexusFleet.SecretManagementMissing' }
        ) {
            $storedError = $ErrorId
            Mock -ModuleName NexusFleet -CommandName Get-NexusStoredToken -MockWith { throw (Get-ApiError -ErrorId $storedError -Message 'nothing stored') }
            Mock -ModuleName NexusFleet -CommandName Read-NexusAnswer -MockWith { $token }

            $connection = Connect-NexusInfra

            Should -Invoke -ModuleName NexusFleet -CommandName Read-NexusAnswer -Times 1 -Exactly -ParameterFilter { $AsSecureString -and $Prompt -like 'API token for https://panel.test*' }
            Should -Invoke -ModuleName NexusFleet -CommandName Save-NexusStoredToken -Times 1 -Exactly
            $connection.TokenSaved | Should -BeTrue
        }

        It 'still connects when an asked token cannot be stored, and says the next session asks again' {
            Mock -ModuleName NexusFleet -CommandName Get-NexusStoredToken -MockWith { throw (Get-ApiError -ErrorId 'NexusFleet.TokenNotStored' -Message 'nothing stored') }
            Mock -ModuleName NexusFleet -CommandName Read-NexusAnswer -MockWith { $token }
            Mock -ModuleName NexusFleet -CommandName Save-NexusStoredToken -MockWith { throw 'SecretManagement is not installed' }

            $connection = Connect-NexusInfra -WarningVariable warnings -WarningAction SilentlyContinue

            $connection.TokenSaved | Should -BeFalse
            "$($warnings[-1])" | Should -Match 'not stored, so the next session asks for it again'
        }

        It 'fails on a storing error when -Save was asked for' {
            Mock -ModuleName NexusFleet -CommandName Save-NexusStoredToken -MockWith {
                throw (Get-ApiError -ErrorId 'NexusFleet.TokenNotSaved' -Message 'Could not store the API token')
            }

            { Connect-NexusInfra -Token $token -Save } | Should -Throw -ErrorId 'NexusFleet.TokenNotSaved*'
        }

        It 'refuses an empty answer with NexusFleet.TokenEmpty' {
            Mock -ModuleName NexusFleet -CommandName Get-NexusStoredToken -MockWith { throw (Get-ApiError -ErrorId 'NexusFleet.TokenNotStored' -Message 'nothing stored') }
            Mock -ModuleName NexusFleet -CommandName Read-NexusAnswer -MockWith { [securestring]::new() }

            { Connect-NexusInfra } | Should -Throw -ErrorId 'NexusFleet.TokenEmpty*'
            Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusApi -Times 0 -Exactly
        }

        It 'does not ask, but reports, any other problem with the stored token' {
            Mock -ModuleName NexusFleet -CommandName Get-NexusStoredToken -MockWith { throw (Get-ApiError -ErrorId 'NexusFleet.SecretFileUnsupported' -Message 'File on Linux') }

            { Connect-NexusInfra } | Should -Throw -ErrorId 'NexusFleet.SecretFileUnsupported*'
            Should -Invoke -ModuleName NexusFleet -CommandName Read-NexusAnswer -Times 0 -Exactly
        }
    }

    It 'takes the token from SecretManagement when -Token is not given' {
        $null = Connect-NexusInfra

        Should -Invoke -ModuleName NexusFleet -CommandName Get-NexusStoredToken -Times 1 -Exactly -ParameterFilter { $SecretName -eq 'NexusFleet-ApiToken' }
    }

    It 'refuses an account that is not a platform administrator, and does not connect' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $Path -eq '/me' } -MockWith {
            [pscustomobject]@{ email = 'guest@example.com'; platformRole = 'user' }
        }

        { Connect-NexusInfra -Token $token } |
            Should -Throw -ErrorId 'NexusFleet.NotPlatformAdmin*' -ExpectedMessage '*guest@example.com*platform administrator*'
        { & $module { Get-NexusSession } } | Should -Throw -ErrorId 'NexusFleet.NotConnected*'
    }

    It 'explains that the token needs the admin scope when GET /users is forbidden' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $Path -eq '/users' } -MockWith {
            throw (Get-ApiError -ErrorId 'NexusApi.Forbidden' -Message 'NexusInfra API GET /users failed 403')
        }

        { Connect-NexusInfra -Token $token } |
            Should -Throw -ErrorId 'NexusFleet.TokenMissingAdminScope*' -ExpectedMessage '*admin scope*write*admin*'
    }

    It 'passes other API errors on with their own id (for example an invalid token)' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $Path -eq '/me' } -MockWith {
            throw (Get-ApiError -ErrorId 'NexusApi.Unauthorized' -Message 'NexusInfra API GET /me failed 401: the API token is invalid')
        }

        { Connect-NexusInfra -Token $token } | Should -Throw -ErrorId 'NexusApi.Unauthorized*'
    }

    It 'passes a failure of GET /users other than 403 on unchanged (here: the panel went away)' {
        Mock -ModuleName NexusFleet -CommandName Invoke-NexusApi -ParameterFilter { $Path -eq '/users' } -MockWith {
            throw (Get-ApiError -ErrorId 'NexusApi.Unreachable' -Message 'cannot reach the panel at https://panel.test')
        }

        { Connect-NexusInfra -Token $token } | Should -Throw -ErrorId 'NexusApi.Unreachable*' -ExpectedMessage '*cannot reach the panel*'
        & $module { $script:NexusSession } | Should -BeNullOrEmpty
    }

    It 'stores the token with -Save' {
        $connection = Connect-NexusInfra -Token $token -Save

        Should -Invoke -ModuleName NexusFleet -CommandName Save-NexusStoredToken -Times 1 -Exactly -ParameterFilter { $SecretName -eq 'NexusFleet-ApiToken' }
        $connection.TokenSaved | Should -BeTrue
    }

    It 'does not store the token with -Save -WhatIf' {
        $connection = Connect-NexusInfra -Token $token -Save -WhatIf

        Should -Invoke -ModuleName NexusFleet -CommandName Save-NexusStoredToken -Times 0 -Exactly
        $connection.TokenSaved | Should -BeFalse
    }

    It 'logs the connection, and never the token' {
        $null = Connect-NexusInfra -Token $token

        $log = Get-Content -Path (Join-Path -Path $runContext.LogDirectory -ChildPath 'run.log') -Raw
        $log | Should -Match 'Connected to https://panel.test as tom@example.com'
        $log | Should -Not -Match $plainToken
    }

    It 'warns once, for the whole session, when the token goes over http:// to another machine' {
        $httpConfig = @{ Api = $config.Api.Clone() }
        $httpConfig.Api.BaseUrl = 'http://192.168.0.117:9400'
        $httpConfig.Api.AllowUnencryptedHttp = $true
        Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith { $httpConfig }

        $null = Connect-NexusInfra -Token $token -WarningVariable warnings -WarningAction SilentlyContinue

        $warnings | Should -HaveCount 1
        "$($warnings[0])" | Should -Match 'unencrypted \(http://\) to 192\.168\.0\.117 for this whole session'
    }

    It 'does not warn for https:// or for this machine (<BaseUrl>)' -ForEach @(
        @{ BaseUrl = 'https://panel.test' }
        @{ BaseUrl = 'http://127.0.0.1:9400' }
    ) {
        $quietConfig = @{ Api = $config.Api.Clone() }
        $quietConfig.Api.BaseUrl = $BaseUrl
        $quietConfig.Api.AllowUnencryptedHttp = $true
        Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith { $quietConfig }

        $null = Connect-NexusInfra -Token $token -WarningVariable warnings -WarningAction SilentlyContinue

        $warnings | Should -HaveCount 0
    }
}
