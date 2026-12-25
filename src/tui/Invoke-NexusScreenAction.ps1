function Invoke-NexusScreenAction {
    <#
    .SYNOPSIS
    Runs one action of the screen: shows the command, first the plan when it changes something, then the result.

    .DESCRIPTION
    Every action of Show-NexusFleet goes through here, so they all behave the same:

      1. The PowerShell command that does the same is shown, so you learn it and can use it in a script.
      2. An action that changes something has a -Plan (the same cmdlet with -WhatIf). It is shown, and only a yes goes on;
         the default is no.
      3. The result is shown with the module's normal table.
      4. An error is shown as one sentence, and the screen stays usable.
      5. A key goes back to the menu.

    .PARAMETER Command
    The same command as text. It must never hold a secret.

    .PARAMETER Action
    What to do: a script block that calls the cmdlet.

    .PARAMETER Plan
    For an action that changes something: the script block that shows what would happen.

    .PARAMETER Question
    The question after the plan.

    .EXAMPLE
    Invoke-NexusScreenAction -Command 'Get-NexusServer' -Action { Get-NexusServer }
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Command,

        [Parameter(Mandatory)]
        [scriptblock]$Action,

        [scriptblock]$Plan,

        [string]$Question = 'Do this now'
    )

    Write-NexusSetupMessage -Message ''
    Write-NexusSetupMessage -Message "PS> $Command"
    try {
        $go = 'yes'
        if ($Plan) {
            Write-NexusSetupMessage -Message 'The plan (nothing is changed yet):'
            & $Plan | Out-Host
            $go = Read-NexusAnswer -Prompt $Question -Choice 'yes', 'no' -Default 'no'
        }
        if ($go -eq 'yes') {
            & $Action | Out-Host
        }
        else {
            Write-NexusSetupMessage -Message 'Nothing was changed.'
        }
    }
    catch {
        Write-NexusSetupMessage -Message "ERROR  $($_.Exception.Message)"
    }
    Write-NexusSetupMessage -Message 'Press a key to go back to the menu.'
    $null = Read-NexusKey
}
