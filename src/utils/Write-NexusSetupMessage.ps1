function Write-NexusSetupMessage {
    <#
    .SYNOPSIS
    Shows one line of explanation to the person running the guided setup.

    .DESCRIPTION
    The only place where Start-NexusFleetSetup writes text for a person. It writes to the information stream
    (Write-Information), always shown, so the explanation never mixes with the objects the wizard returns. The tests
    mock this function to check that every explanation (a Fix: sentence, what to do next) is shown.

    The same text is the setup's log: while Start-NexusFleetSetup runs, its run is in $script:NexusActiveRun, and every
    line that is not empty goes into that run's run.log (step Setup), with the known secrets redacted (#245). The
    answers to the questions are never logged: they do not pass through this function.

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
    # The setup's text is also its log (#245): every line that says something goes into the run the setup started.
    $run = Get-Variable -Name 'NexusActiveRun' -Scope Script -ValueOnly -ErrorAction SilentlyContinue
    if ($run -and -not [string]::IsNullOrWhiteSpace($Message)) {
        Write-NexusLog -Context $run -Step 'Setup' -Message $Message.Trim()
    }
}
