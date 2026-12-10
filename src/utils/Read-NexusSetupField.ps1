function Read-NexusSetupField {
    <#
    .SYNOPSIS
    Asks one field of a host (address, user, port, name, location) and asks again until it passes the inventory's
    rules.

    .DESCRIPTION
    The answer is checked at once with ConvertTo-NexusHostList, the same checks Import-NexusInventory and
    Add-NexusNode use, so the guided setup has no rules of its own. The other fields of the test entry hold values
    that always pass, so every problem it reports is about this field. A problem is shown (Write-NexusSetupMessage)
    and the question is asked again.

    .PARAMETER Field
    The inventory field: address, user, port, name or location.

    .PARAMETER Prompt
    The question.

    .PARAMETER Default
    The answer for an empty input.

    .PARAMETER AgentPort
    The agent's port (config Agent.Port), which ConvertTo-NexusHostList needs.

    .EXAMPLE
    $address = Read-NexusSetupField -Field 'address' -Prompt 'Address of the machine' -AgentPort 9100
    #>
    [CmdletBinding()]
    [OutputType([string], [int])]
    param(
        [Parameter(Mandatory)]
        [ValidateSet('address', 'user', 'port', 'name', 'location')]
        [string]$Field,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Prompt,

        [string]$Default,

        [Parameter(Mandatory)]
        [int]$AgentPort
    )

    while ($true) {
        $answer = Read-NexusAnswer -Prompt $Prompt -Default $Default

        # A port is a number; text that is not one goes to the check as it is, which then says so.
        $value = $answer
        $number = 0
        if ($Field -eq 'port' -and [int]::TryParse("$answer", [ref]$number)) {
            $value = $number
        }

        $entry = @{ name = 'node-check'; address = 'check.example.com'; user = 'check'; location = 'default' }
        $entry[$Field] = $value
        $problems = @((ConvertTo-NexusHostList -Entry @($entry) -AgentPort $AgentPort).Problems)
        if ($problems.Count -eq 0) {
            return $value
        }
        foreach ($problem in $problems) {
            # "host 1 (node-check): address 'x' is not ..." -> "address 'x' is not ..."
            Write-NexusSetupMessage -Message ('  ' + ($problem -replace '^host \d+( \([^)]*\))?: ', '') + '. Please try again.')
        }
    }
}
