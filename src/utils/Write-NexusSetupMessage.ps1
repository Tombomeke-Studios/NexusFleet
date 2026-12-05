function Write-NexusSetupMessage {
    <#
    .SYNOPSIS
    Shows one line of explanation to the person running the guided setup.

    .DESCRIPTION
    The only place where Start-NexusFleetSetup writes text for a person. It writes to the information stream
    (Write-Information), always shown, so the explanation never mixes with the objects the wizard returns. The tests
    mock this function to check that every explanation (a Fix: sentence, what to do next) is shown.

    .PARAMETER Message
    The text. An empty string gives an empty line.

    .EXAMPLE
    Write-NexusSetupMessage -Message 'Step 1 of 6: what this computer needs'
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Message
    )

    Write-Information -MessageData $Message -InformationAction Continue
}
