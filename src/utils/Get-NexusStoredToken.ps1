function Get-NexusStoredToken {
    <#
    .SYNOPSIS
    Reads a stored NexusFleet secret (the API token, or one of the agent's secrets) as a SecureString.

    .DESCRIPTION
    One of the two functions that know where secrets live (the other is Save-NexusStoredToken). Get-NexusSecretStore
    says where to look (config Secrets.Store, K20):

      File              <user folder>/secrets/<name>.clixml, read with Import-Clixml (Windows: DPAPI-encrypted).
                        With Auto, and no such file, a secret stored earlier with SecretManagement is still found,
                        so secrets stored before K20 keep working; a warning says so first, because the vault may ask
                        for its password (#352). With File the vault is never opened.
      SecretManagement  Get-Secret from the default vault.

    Gives a clear error, with how to store the secret, when nothing is stored or SecretManagement is missing.

    .PARAMETER SecretName
    The name of the secret (config: Api.SecretName, Agent.SecretNames).

    .PARAMETER Label
    What the secret is, for the error message. Default: API token.

    .PARAMETER StoreHint
    How to store it, for the error message. Default: Connect-NexusInfra, which asks for the token and stores it.

    .EXAMPLE
    $token = Get-NexusStoredToken -SecretName 'NexusFleet-ApiToken'

    .EXAMPLE
    Get-NexusStoredToken -SecretName 'NexusFleet-RabbitMqUrl' -Label 'RABBITMQ_URL' -StoreHint 'Set-NexusAgentSecret'
    #>
    [CmdletBinding()]
    [OutputType([securestring])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$SecretName,

        [ValidateNotNullOrEmpty()]
        [string]$Label = 'API token',

        [ValidateNotNullOrEmpty()]
        [string]$StoreHint = 'Connect-NexusInfra (it asks for the token and stores it)'
    )

    $configured = (Get-NexusConfig).Secrets.Store
    $store = Get-NexusSecretStore -Store $configured
    $file = Join-Path -Path (Get-NexusUserFolder) -ChildPath "secrets/$SecretName.clixml"
    $secret = $null
    # When something is wrong, $problem gets the message; the error is raised once, below.
    $problem = $null

    if ($store -eq 'File' -and (Test-Path -LiteralPath $file -PathType Leaf)) {
        try {
            $secret = Import-Clixml -LiteralPath $file -ErrorAction Stop
        }
        catch {
            # DPAPI only decrypts for the Windows account (and machine) that encrypted it.
            $problem = "The $Label in '$file' cannot be read (stored by another Windows account or on another computer?). " +
            "Store it again with: $StoreHint ($($_.Exception.Message))"
        }
    }
    elseif ($configured -ne 'File' -and (Get-Command -Name Get-Secret -ErrorAction SilentlyContinue)) {
        # On Windows (Auto) this is a vault of an older NexusFleet. Say so first: the vault itself may ask for a password.
        if ($store -eq 'File') {
            Write-Warning -Message ("No $Label in your user folder, so NexusFleet looks in your SecretManagement vault, which may ask " +
                "for its password. To leave the vault alone, set Secrets.Store = 'File' in $(Join-Path -Path (Get-NexusUserFolder) -ChildPath 'config.psd1').")
        }
        try {
            $secret = Get-Secret -Name $SecretName -ErrorAction Stop
        }
        catch {
            $problem = "No $Label stored under '$SecretName'. Store it with: $StoreHint ($($_.Exception.Message))"
        }
    }
    elseif ($store -eq 'File') {
        $problem = "No $Label stored under '$SecretName'. Store it with: $StoreHint"
    }
    else {
        $exception = [System.InvalidOperationException]::new(
            "No $Label can be stored or read: on this system NexusFleet keeps secrets with SecretManagement, which is " +
            'not installed. Install it with: Install-Module Microsoft.PowerShell.SecretManagement, ' +
            'Microsoft.PowerShell.SecretStore -Scope CurrentUser, and register a vault (see docs/security.md), or ' +
            'pass the value as a parameter.')
        $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                $exception, 'NexusFleet.SecretManagementMissing', 'NotInstalled', $SecretName))
    }

    if ($problem) {
        $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                [System.InvalidOperationException]::new($problem), 'NexusFleet.TokenNotStored', 'ObjectNotFound', $SecretName))
    }
    if ($secret -isnot [securestring]) {
        throw "The secret '$SecretName' is not a SecureString; store the $Label again with: $StoreHint"
    }
    $secret
}
