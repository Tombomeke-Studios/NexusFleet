# Tests for lab/demo/Invoke-NexusDemo.ps1: what the three "Klaar als" criteria say about the results. The cmdlets are
# mocked, so nothing is installed.
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll and It are used in mocks; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../NexusFleet.psd1') -Force
    $script = Join-Path -Path $PSScriptRoot -ChildPath '../../lab/demo/Invoke-NexusDemo.ps1'
    $inventory = Join-Path -Path $TestDrive -ChildPath 'inventory.json'
    Set-Content -Path $inventory -Value '{ "hosts": [] }'
    $state = @{}

    # Runs the demo with these installation results (first and second run) and returns criterion 1, 2 or 3.
    $getCriterion = {
        param([int]$Number, [object[]]$First, [object[]]$Second, [string[]]$Healthy)
        $state.Runs = @($First), @($Second)
        $state.Run = 0
        $state.Healthy = $Healthy
        Mock Import-NexusInventory { foreach ($result in $state.Runs[0]) { [pscustomobject]@{ PSTypeName = 'NexusFleet.Host'; Name = $result.Host } } }
        Mock Test-NexusHost { }
        Mock Install-NexusNode {
            if (-not $PesterBoundParameters.ContainsKey('WhatIf')) { $state.Runs[$state.Run]; $state.Run++ }
        }
        Mock Get-NexusFleetStatus { foreach ($name in $state.Healthy) { [pscustomobject]@{ PSTypeName = 'NexusFleet.NodeStatus'; Name = $name; Health = 'healthy' } } }
        Mock Export-NexusFleetStatus { }
        Mock Write-Host { }
        Mock Out-Host { }
        $demo = & $script -InventoryPath $inventory -OutputPath (Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid()))
        $demo.Criteria[$Number - 1]
    }
    $newResult = {
        param([string]$Name, [bool]$Success, [bool]$Changed)
        [pscustomobject]@{ Host = $Name; Success = $Success; Changed = $Changed; Step = 'Docker'; Error = ''; Steps = @() }
    }
}

Describe 'Invoke-NexusDemo.ps1, criterion 2 (a second run changes nothing)' {
    It 'holds when the installed host did not change in the second run' {
        $criterion = & $getCriterion -Number 2 -Healthy 'node1' -First (& $newResult 'node1' $true $true) -Second (& $newResult 'node1' $true $false)
        $criterion.Holds | Should -BeTrue
    }

    It 'does not hold when the second run changed the host again' {
        $criterion = & $getCriterion -Number 2 -Healthy 'node1' -First (& $newResult 'node1' $true $true) -Second (& $newResult 'node1' $true $true)
        $criterion.Holds | Should -BeFalse
    }

    It 'does not hold when no host was installed: two failed runs prove nothing (#355)' {
        $criterion = & $getCriterion -Number 2 -Healthy @() -First (& $newResult 'node1' $false $true) -Second (& $newResult 'node1' $false $true)
        $criterion.Holds | Should -BeFalse
    }
}
