# The step registry: every file in src/steps/ calls Register-NexusStep once when the module loads.
# The loader loads src/core before src/steps, so this function exists by then.
$script:NexusStepRegistry = @{}

function Register-NexusStep {
    <#
    .SYNOPSIS
    Registers one installation step: its name, its place in the order, and its Test / Apply / Rollback / Complete.

    .DESCRIPTION
    The step contract. Each step answers three questions about one host, each a script block that gets
    the step context (host, config, transport settings) as its only argument:
      Test     is the host already in the desired state for this step?  Must return $true or $false.
      Apply    bring the host into that state.
      Rollback undo what Apply did. Must be safe to run when Apply only half succeeded.
      Complete (optional) tidy up once every step of the host succeeded, e.g. remove the backup Apply kept for a
               Rollback. Runs only for a step this run applied; a failure is logged and changes nothing else.
    Adding a step is adding a file in src/steps/ that calls this function; nothing else changes.

    A step that only one platform needs (registering the node, its agent) lives in that platform's connector folder,
    src/connectors/<Name>/, and names it with -Connector. A run uses the shared steps plus those of the platform the
    config chooses (Get-NexusStep -Connector). Two platforms may each have a step with the same name or Order; a
    shared step's name and Order are unique among all steps.

    .PARAMETER Name
    A short, unique name (letters, digits, dashes), e.g. Docker.

    .PARAMETER Order
    Where the step runs: lower first. Unique, so the order is never ambiguous. Leave gaps (10, 20, 30)
    so a step can be put in between later.

    .PARAMETER Description
    One line for logs and plans.

    .PARAMETER Test
    Returns $true when nothing needs to be done.

    .PARAMETER Apply
    Makes the change.

    .PARAMETER Rollback
    Undoes the change. Default: nothing to undo.

    .PARAMETER Complete
    Tidies up after the whole installation of a host succeeded, e.g. removes what Apply kept so that Rollback could
    put it back. Default: nothing to tidy.

    .PARAMETER Connector
    The platform this step belongs to (see Register-NexusConnector). Default: none, a step every platform uses.

    .PARAMETER Switch
    A config key that turns this step on, as Section.Key (e.g. Broker.PerNodeUser, K45). The step runs only when that
    value is $true; Get-NexusStep -Config leaves it out otherwise, so a run with the switch off is exactly the run
    without the step. Default: none, the step always runs.

    .EXAMPLE
    Register-NexusStep -Name 'Docker' -Order 10 -Description 'Install Docker Engine' `
        -Test { param($Context) ... } -Apply { param($Context) ... } -Rollback { param($Context) ... }
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidatePattern('^[A-Za-z][A-Za-z0-9-]*$')]
        [string]$Name,

        [Parameter(Mandatory)]
        [ValidateRange(1, 10000)]
        [int]$Order,

        [string]$Description = '',

        [Parameter(Mandatory)]
        [scriptblock]$Test,

        [Parameter(Mandatory)]
        [scriptblock]$Apply,

        [scriptblock]$Rollback = { },

        [scriptblock]$Complete = { },

        [ValidatePattern('^([A-Za-z][A-Za-z0-9]*)?$')]
        [string]$Connector = '',

        [ValidatePattern('^([A-Za-z]+\.[A-Za-z]+)?$')]
        [string]$Switch = ''
    )

    # The steps that can run together with this one: for a shared step every step, for a platform's step the shared
    # ones and those of the same platform. Among those, names and Order must be unique.
    $together = @($script:NexusStepRegistry.Values | Where-Object { -not $Connector -or -not $_.Connector -or $_.Connector -eq $Connector })
    $sameName = $together | Where-Object { $_.Name -eq $Name } | Select-Object -First 1
    if ($sameName) {
        throw "Step '$Name' is already registered; step names must be unique."
    }
    $sameOrder = $together | Where-Object { $_.Order -eq $Order } | Select-Object -First 1
    if ($sameOrder) {
        throw "Step '$Name' uses Order $Order, which step '$($sameOrder.Name)' already has; give each step its own Order."
    }

    $key = if ($Connector) { "$Connector/$Name" } else { $Name }
    $script:NexusStepRegistry[$key] = [pscustomobject]@{
        PSTypeName  = 'NexusFleet.Step'
        Name        = $Name
        Order       = $Order
        Description = $Description
        Test        = $Test
        Apply       = $Apply
        Rollback    = $Rollback
        Complete    = $Complete
        Connector   = $Connector
        Switch      = $Switch
    }
}
