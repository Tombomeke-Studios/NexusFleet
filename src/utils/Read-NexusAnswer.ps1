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

    .PARAMETER Prompt
    The question, without a colon: Read-Host adds ': '.

    .PARAMETER Default
    The answer for an empty input (Enter). It is shown in brackets after the question. Not used with -AsSecureString.

    .PARAMETER AsSecureString
    Ask for a secret: the input is hidden (shown as *) and returned as a SecureString.

    .PARAMETER Choice
    The answers that are allowed, e.g. 'yes', 'no'. They are shown after the question ("Continue? (yes/no) [yes]").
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

    if ($AsSecureString) {
        return Read-Host -Prompt $Prompt -AsSecureString
    }

    if ($Choice) {
        # Ask until the answer is one of the choices (the whole word or its first letter).
        while ($true) {
            $question = "$Prompt ($($Choice -join '/'))"
            if ($Default) {
                $question = "$question [$Default]"
            }
            $answer = Read-Host -Prompt $question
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
    if ([string]::IsNullOrWhiteSpace($answer)) {
        return $Default
    }
    $answer.Trim()
}
