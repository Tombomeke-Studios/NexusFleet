function Read-NexusAnswer {
    <#
    .SYNOPSIS
    Asks the user one question in the terminal and returns the answer, or the default for an empty answer.

    .DESCRIPTION
    The only place where NexusFleet calls Read-Host. Every cmdlet that asks something (Connect-NexusInfra for the token,
    Set-NexusAgentSecret, Start-NexusFleetSetup) goes through this small function, so the tests can mock it and answer
    the questions themselves, the way Invoke-NexusSshClient is the one seam around ssh.

    The question is passed as -Prompt. That is what Read-Host shows; the answer is what the user types after it. (Typing
    a secret as the prompt of Read-Host shows it on the screen and keeps it in the history, F7 in docs/verbeterplan.md.)

    Input from a pipe or a file (a script, `'answer' | pwsh ...`) is handled too (#226): Read-Host -AsSecureString would
    end PowerShell at once there, and Read-Host without it shows the line it read. So a secret is read with
    Read-NexusInputLine (nothing shown) and kept as a SecureString. When the input has ended, Read-Host returns nothing: then the question cannot be answered, and an
    error NexusFleet.InputEnded says so instead of asking again forever.

    .PARAMETER Prompt
    The question, without a colon: Read-Host adds ': '.

    .PARAMETER Default
    The answer for an empty input (Enter). It is shown in brackets after the question. Not used with -AsSecureString.

    .PARAMETER AsSecureString
    Ask for a secret: the input is hidden (shown as *) and returned as a SecureString.

    .PARAMETER Choice
    The answers that are allowed, e.g. 'yes', 'no'. In a terminal they are a small menu for the arrow keys
    (Select-NexusItem). With input from a pipe or a file they are shown after the question ("Continue? (yes/no) [yes]").
    The answer may be the whole word or its first letter, in any case; the choice itself is returned, as written in
    -Choice. Anything else asks the question again. Give every choice its own first letter.

    .EXAMPLE
    $user = Read-NexusAnswer -Prompt 'SSH user on the VM' -Default 'azureuser'

    .EXAMPLE
    $token = Read-NexusAnswer -Prompt 'API token (nxi_...)' -AsSecureString

    .EXAMPLE
    $next = Read-NexusAnswer -Prompt 'Try again or skip this host' -Choice 'retry', 'skip' -Default 'retry'
    #>
    [CmdletBinding()]
    [OutputType([string], [securestring])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Prompt,

        [string]$Default,

        [switch]$AsSecureString,

        [string[]]$Choice
    )

    $redirected = Test-NexusInputRedirected
    # The end of redirected input (or Ctrl+D): no answer will ever come.
    $ended = {
        param([string]$Question)
        [System.Management.Automation.ErrorRecord]::new(
            [System.IO.EndOfStreamException]::new("No answer to '$Question': the input has ended. Run it in a terminal, or pass the value as a parameter."),
            'NexusFleet.InputEnded', 'ReadError', $Question)
    }

    if ($AsSecureString) {
        if (-not $redirected) {
            return Read-Host -Prompt $Prompt -AsSecureString
        }
        # Not Read-Host: that would show the secret it read. The question goes to the screen, the answer is not shown.
        $Host.UI.Write("${Prompt}: ")
        $line = Read-NexusInputLine
        $Host.UI.WriteLine()
        if ($null -eq $line) {
            $PSCmdlet.ThrowTerminatingError((& $ended $Prompt))
        }
        return [System.Net.NetworkCredential]::new('', $line).SecurePassword
    }

    if ($Choice -and (Test-NexusScreen)) {
        # A person at a terminal picks with the arrow keys. The question and the answer stay on the screen.
        $items = foreach ($option in $Choice) { @{ Label = $option } }
        $picked = Select-NexusItem -Title $Prompt -Item $items -Default $Default -Required
        $Host.UI.WriteLine("${Prompt}: $picked")
        return $picked
    }

    if ($Choice) {
        # Ask until the answer is one of the choices (the whole word or its first letter).
        while ($true) {
            $question = "$Prompt ($($Choice -join '/'))"
            if ($Default) {
                $question = "$question [$Default]"
            }
            $answer = Read-Host -Prompt $question
            if ($null -eq $answer) {
                $PSCmdlet.ThrowTerminatingError((& $ended $Prompt))
            }
            if ([string]::IsNullOrWhiteSpace($answer) -and $Default) {
                return $Default
            }
            foreach ($option in $Choice) {
                $typed = "$answer".Trim()
                if ($typed -eq $option -or ($typed.Length -eq 1 -and $option.StartsWith($typed, [System.StringComparison]::OrdinalIgnoreCase))) {
                    return $option
                }
            }
            Write-Warning "Please answer one of: $($Choice -join ', ')."
        }
    }

    $question = if ($Default) { "$Prompt [$Default]" } else { $Prompt }
    $answer = Read-Host -Prompt $question
    if ($null -eq $answer) {
        $PSCmdlet.ThrowTerminatingError((& $ended $Prompt))
    }
    if ([string]::IsNullOrWhiteSpace($answer)) {
        return $Default
    }
    $answer.Trim()
}
