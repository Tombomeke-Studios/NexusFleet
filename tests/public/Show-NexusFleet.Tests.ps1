# Show-NexusFleet and its lists. The person is Select-NexusItem (what is chosen in each menu, in order) and
# Read-NexusAnswer (yes or no after a plan); every cmdlet behind an action is mocked.
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll/BeforeEach are used in It blocks and mocks; the analyzer does not look across script blocks.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Test data: fake secrets, never real ones.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force -PassThru
    $token = ConvertTo-SecureString -String 'nxi_ScreenTestToken' -AsPlainText -Force
    $hostList = foreach ($name in 'node-a', 'node-b') { [pscustomobject]@{ PSTypeName = 'NexusFleet.Host'; Name = $name; Address = '10.0.0.5' } }
    $userHome = $env:NEXUSFLEET_HOME
    $env:NEXUSFLEET_HOME = Join-Path -Path $TestDrive -ChildPath 'home'
}

AfterAll {
    $env:NEXUSFLEET_HOME = $userHome
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'Show-NexusFleet' {
    BeforeEach {
        $menus = @{ Choices = [System.Collections.Generic.Queue[object]]::new(); Titles = [System.Collections.Generic.List[string]]::new(); Items = [System.Collections.Generic.List[object]]::new() }
        $choose = { foreach ($item in $args) { $menus.Choices.Enqueue($item) } }
        $messages = [System.Collections.Generic.List[string]]::new()
        $platform = @{ Name = 'NexusInfra' }

        & $module { param($Token) $script:NexusSession = [pscustomobject]@{ PSTypeName = 'NexusFleet.Session'; Platform = 'NexusInfra'; BaseUrl = 'https://panel.test'; User = 'admin@example.com'; Token = $Token } } $token
        $config = & $module { Get-NexusConfig }
        Mock -ModuleName NexusFleet -CommandName Get-NexusConfig -MockWith { $config.Platform = $platform.Name; $config }
        Mock -ModuleName NexusFleet -CommandName Test-NexusScreen -MockWith { $true }
        # One choice per menu; an empty string is Esc.
        Mock -ModuleName NexusFleet -CommandName Select-NexusItem -MockWith {
            $menus.Titles.Add($Title -join '|')
            $menus.Items.Add($Item)
            if ($menus.Choices.Count -eq 0) { throw "a menu the test did not expect: $($Title -join '|')" }
            $menus.Choices.Dequeue() | Where-Object { $_ }
        }
        Mock -ModuleName NexusFleet -CommandName Read-NexusKey -MockWith { }
        Mock -ModuleName NexusFleet -CommandName Read-NexusAnswer -MockWith { 'yes' }
        Mock -ModuleName NexusFleet -CommandName Write-NexusSetupMessage -MockWith { $messages.Add($Message) }
        Mock -ModuleName NexusFleet -CommandName Out-Host -MockWith { }
        Mock -ModuleName NexusFleet -CommandName Get-NexusFleetStatus -MockWith {
            [pscustomobject]@{ Name = 'node-a'; Ok = $true; Health = 'healthy'; Location = 'azure'; Problem = '' }
            [pscustomobject]@{ Name = 'node-b'; Ok = $false; Health = 'offline'; Location = 'home'; Problem = 'NexusInfra reports it offline' }
            [pscustomobject]@{ Name = 'node-x'; Ok = $true; Health = 'healthy'; Location = 'home'; Problem = '' }
        }
        foreach ($name in 'Test-NexusHost', 'Sync-NexusFleet', 'Update-NexusNode', 'Remove-NexusNode', 'Invoke-NexusFleetAction', 'Backup-NexusFleet', 'Get-NexusBackup', 'Start-NexusFleetSetup', 'Connect-NexusFleet', 'Add-NexusNode', 'Test-NexusBackupRetention') {
            Mock -ModuleName NexusFleet -CommandName $name -MockWith { }
        }
        Mock -ModuleName NexusFleet -CommandName Get-NexusServer -MockWith {
            [pscustomobject]@{ PSTypeName = 'NexusFleet.Server'; Id = 's1'; Name = 'web'; Status = 'running'; Node = 'node-a' }
            [pscustomobject]@{ PSTypeName = 'NexusFleet.Server'; Id = 's2'; Name = 'game'; Status = 'crashed'; Node = 'node-b' }
        }
    }

    AfterEach {
        & $module { $script:NexusSession = $null }
        # A test that leaves a choice over did not go the way it says.
        $menus.Choices.Count | Should -Be 0
    }

    It 'refuses to open without a terminal, and says what to use instead' {
        Mock -ModuleName NexusFleet -CommandName Test-NexusScreen -MockWith { $false }

        { Show-NexusFleet } | Should -Throw -ErrorId 'NexusFleet.NoScreen*' -ExpectedMessage '*Get-NexusFleetStatus*'
    }

    It 'closes with <Name>, returns nothing and says where the log is' -ForEach @(@{ Name = 'Quit'; Choice = 'quit' }, @{ Name = 'Esc'; Choice = '' }) {
        & $choose $Choice

        Show-NexusFleet | Should -BeNullOrEmpty

        $messages[-1] | Should -BeLike 'NexusFleet closed. The log of this session: *logs*'
        $menus.Titles[0] | Should -BeLike '*Connected to https://panel.test as admin@example.com*'
    }

    It 'shows the problems in the list of machines' {
        & $choose 'nodes' '' 'quit'

        $hostList | Show-NexusFleet

        $menus.Titles[1] | Should -BeLike 'Machines: 3, with a problem: 1*'
        $menus.Items[1][1].Detail | Should -Be 'PROBLEM: NexusInfra reports it offline'
        $menus.Items[1][1].Bad | Should -BeTrue
    }

    It '<Choice> plans first with -WhatIf, runs only for the marked machines, and reads the status again' -ForEach @(
        @{ Choice = 'Repair'; Cmdlet = 'Sync-NexusFleet' }
        @{ Choice = 'Update'; Cmdlet = 'Update-NexusNode' }
        @{ Choice = 'Remove'; Cmdlet = 'Remove-NexusNode' }
    ) {
        & $choose 'nodes' 'node-b' $Choice '' 'quit'

        $hostList | Show-NexusFleet

        Should -Invoke -ModuleName NexusFleet -CommandName $Cmdlet -Times 1 -Exactly -ParameterFilter { $PesterBoundParameters['WhatIf'] -and $InputObject.Name -eq 'node-b' }
        Should -Invoke -ModuleName NexusFleet -CommandName $Cmdlet -Times 1 -Exactly -ParameterFilter { -not $PesterBoundParameters['WhatIf'] -and $InputObject.Name -eq 'node-b' -and $InputObject.Count -eq 1 }
        Should -Invoke -ModuleName NexusFleet -CommandName Get-NexusFleetStatus -Times 2 -Exactly
        $messages | Should -Contain "PS> Import-NexusInventory | Where-Object Name -In 'node-b' | $Cmdlet"
    }

    It 'changes nothing when the plan is answered with no, and asks with no as the default' {
        Mock -ModuleName NexusFleet -CommandName Read-NexusAnswer -MockWith { 'no' }
        & $choose 'nodes' 'node-b' 'Remove' '' 'quit'

        $hostList | Show-NexusFleet

        Should -Invoke -ModuleName NexusFleet -CommandName Remove-NexusNode -Times 0 -Exactly -ParameterFilter { -not $PesterBoundParameters['WhatIf'] }
        Should -Invoke -ModuleName NexusFleet -CommandName Read-NexusAnswer -Times 1 -Exactly -ParameterFilter { $Default -eq 'no' }
        $messages | Should -Contain 'Nothing was changed.'
    }

    It 'checks and shows details without a question' {
        & $choose 'nodes' 'node-a' 'Check' 'node-a' 'Details' '' 'quit'

        $hostList | Show-NexusFleet

        Should -Invoke -ModuleName NexusFleet -CommandName Test-NexusHost -Times 1 -Exactly
        Should -Invoke -ModuleName NexusFleet -CommandName Read-NexusAnswer -Times 0 -Exactly
        Should -Invoke -ModuleName NexusFleet -CommandName Get-NexusFleetStatus -Times 1 -Exactly
    }

    It 'only offers details for a node that is not in the inventory' {
        & $choose 'nodes' 'node-x' '' '' 'quit'

        $hostList | Show-NexusFleet

        $menus.Items[2].Label | Should -Be @('Details', 'Log')
        $menus.Titles[2] | Should -BeLike '*not*in your inventory*'
    }

    It 'reads the lists again with F5' {
        & $choose 'nodes' '(refresh)' '' 'servers' '(refresh)' '' 'quit'

        Show-NexusFleet

        Should -Invoke -ModuleName NexusFleet -CommandName Get-NexusFleetStatus -Times 2 -Exactly
        Should -Invoke -ModuleName NexusFleet -CommandName Get-NexusServer -Times 2 -Exactly
    }

    It 'shows the log of a machine' {
        Mock -ModuleName NexusFleet -CommandName Get-NexusHostLog -MockWith { 'a line' }
        & $choose 'nodes' 'node-x' 'Log' '' 'quit'

        Show-NexusFleet

        Should -Invoke -ModuleName NexusFleet -CommandName Get-NexusHostLog -Times 1 -Exactly -ParameterFilter { $HostName -eq 'node-x' -and $LogRoot -like '*logs' }
    }

    It 'adds the machines of a file, with the plan first' {
        $file = Join-Path -Path $TestDrive -ChildPath 'fleet.json'
        Set-Content -Path $file -Value '{}'
        Mock -ModuleName NexusFleet -CommandName Read-NexusAnswer -MockWith { if ($Choice) { 'yes' } else { $file } }
        & $choose 'file' 'quit'

        Show-NexusFleet

        Should -Invoke -ModuleName NexusFleet -CommandName Add-NexusNode -Times 1 -Exactly -ParameterFilter { $Path -eq $file -and $PesterBoundParameters['WhatIf'] }
        Should -Invoke -ModuleName NexusFleet -CommandName Add-NexusNode -Times 1 -Exactly -ParameterFilter { $Path -eq $file -and -not $PesterBoundParameters['WhatIf'] }
    }

    It 'adds nothing when no file is typed' {
        Mock -ModuleName NexusFleet -CommandName Read-NexusAnswer -MockWith { }
        & $choose 'file' 'quit'

        Show-NexusFleet

        Should -Invoke -ModuleName NexusFleet -CommandName Add-NexusNode -Times 0 -Exactly
    }

    It 'checks the backup retention of the marked servers' {
        & $choose 'servers' 's1' 'retention' '' 'quit'

        Show-NexusFleet

        Should -Invoke -ModuleName NexusFleet -CommandName Test-NexusBackupRetention -Times 1 -Exactly -ParameterFilter { $Server.Id -eq 's1' }
    }

    It 'uses the machines recorded in the user folder when none are given' {
        $null = New-Item -Path $env:NEXUSFLEET_HOME -ItemType Directory -Force
        Set-Content -Path (Join-Path -Path $env:NEXUSFLEET_HOME -ChildPath 'inventory.json') -Value '{ "hosts": [ { "name": "node-a", "address": "10.0.0.5", "user": "fleet" } ] }'
        & $choose 'nodes' '' 'quit'

        Show-NexusFleet

        Should -Invoke -ModuleName NexusFleet -CommandName Get-NexusFleetStatus -Times 1 -Exactly -ParameterFilter { $InputObject.Name -eq 'node-a' }
    }

    It 'says what to do when there are no machines or servers yet' {
        Mock -ModuleName NexusFleet -CommandName Get-NexusFleetStatus -MockWith { }
        Mock -ModuleName NexusFleet -CommandName Get-NexusServer -MockWith { }
        & $choose 'nodes' 'servers' 'quit'

        Show-NexusFleet

        @($messages | Where-Object { $_ -like 'There are no*' }) | Should -HaveCount 2
    }

    It 'restarts the marked servers after a yes' {
        # Two marked servers are one answer of one menu.
        foreach ($item in 'servers', @('s1', 's2'), 'restart', '', 'quit') { $menus.Choices.Enqueue($item) }

        Show-NexusFleet

        Should -Invoke -ModuleName NexusFleet -CommandName Invoke-NexusFleetAction -Times 1 -Exactly -ParameterFilter { $Action -eq 'restart' -and ($Id -join ',') -eq 's1,s2' }
        $menus.Items[1][1].Bad | Should -BeTrue
    }

    It 'makes a backup with a plan first, and lists backups' {
        & $choose 'servers' 's1' 'backup' 's1' 'list' '' 'quit'

        Show-NexusFleet

        Should -Invoke -ModuleName NexusFleet -CommandName Backup-NexusFleet -Times 2 -Exactly -ParameterFilter { $Server.Id -eq 's1' }
        Should -Invoke -ModuleName NexusFleet -CommandName Get-NexusBackup -Times 1 -Exactly
    }

    It 'offers no backups and no guided setup on a platform without them (Portainer)' {
        $platform.Name = 'Portainer'
        & $choose 'servers' 's1' '' '' 'quit'

        Show-NexusFleet

        $menus.Items[0].Value | Should -Not -Contain 'setup'
        $menus.Items[2].Value | Should -Be @('start', 'stop', 'restart')
    }

    It 'shows an error of an action in one sentence and stays open' {
        Mock -ModuleName NexusFleet -CommandName Test-NexusHost -MockWith { throw 'the host went away' }
        & $choose 'nodes' 'node-a' 'Check' '' 'quit'

        $hostList | Show-NexusFleet

        $messages | Should -Contain 'ERROR  the host went away'
    }

    It 'stays open when a list cannot be read' {
        Mock -ModuleName NexusFleet -CommandName Get-NexusServer -MockWith { throw 'the panel went away' }
        & $choose 'servers' 'quit'

        Show-NexusFleet

        $messages | Should -Contain 'ERROR  the panel went away'
    }

    It 'opens the guided setup, and the connection questions' {
        Mock -ModuleName NexusFleet -CommandName Connect-NexusSetupPanel -MockWith { }
        & $choose 'setup' 'connect' 'quit'

        Show-NexusFleet

        Should -Invoke -ModuleName NexusFleet -CommandName Start-NexusFleetSetup -Times 1 -Exactly
        Should -Invoke -ModuleName NexusFleet -CommandName Connect-NexusSetupPanel -Times 1 -Exactly
    }

    Context 'without a connection' {
        BeforeEach { & $module { $script:NexusSession = $null } }

        It 'connects by itself with the stored token' {
            Mock -ModuleName NexusFleet -CommandName Get-NexusStoredToken -MockWith { $token }
            & $choose 'quit'

            Show-NexusFleet

            Should -Invoke -ModuleName NexusFleet -CommandName Connect-NexusFleet -Times 1 -Exactly -ParameterFilter { $Token -is [securestring] }
        }

        It 'asks nothing when no token is stored, and offers only what works without a connection' {
            Mock -ModuleName NexusFleet -CommandName Get-NexusStoredToken -MockWith {
                throw [System.Management.Automation.ErrorRecord]::new([System.Exception]::new('no token'), 'NexusFleet.TokenNotStored', 'ObjectNotFound', $null)
            }
            & $choose 'quit'

            Show-NexusFleet

            $menus.Items[0].Value | Should -Be @('setup', 'connect', 'quit')
            $menus.Titles[0] | Should -BeLike '*Not connected yet*'
        }

        It 'says why the stored token did not work' {
            Mock -ModuleName NexusFleet -CommandName Get-NexusStoredToken -MockWith { $token }
            Mock -ModuleName NexusFleet -CommandName Connect-NexusFleet -MockWith { throw 'the API token is invalid or expired' }
            & $choose 'quit'

            Show-NexusFleet

            $menus.Titles[0] | Should -BeLike '*Not connected: the API token is invalid or expired*'
        }
    }
}
