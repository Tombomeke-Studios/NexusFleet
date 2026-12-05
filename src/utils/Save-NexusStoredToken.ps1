function Save-NexusStoredToken {
    <#
    .SYNOPSIS
    Stores a NexusFleet secret (the API token, or one of the agent's secrets) where Get-NexusStoredToken finds it.

    .DESCRIPTION
    One of the two functions that know where secrets live (the other is Get-NexusStoredToken). Get-NexusSecretStore
    says where (config Secrets.Store, K20):

      File              <user folder>/secrets/<name>.clixml, written with Export-Clixml. On Windows the SecureString
                        in it is encrypted with DPAPI: only your Windows account on this computer can read it back.
      SecretManagement  Set-Secret in the default vault.

    The secret stays a SecureString; it is never written as plain text. Gives a clear error when SecretManagement or a
    vault is missing. The caller decides whether to store (ShouldProcess); this function just does it.

    .PARAMETER SecretName
    The name of the secret (config: Api.SecretName, Agent.SecretNames).

    .PARAMETER Token
    The secret, as a SecureString.

    .PARAMETER Label
    What the secret is, for the error message. Default: API token.

    .EXAMPLE
    Save-NexusStoredToken -SecretName 'NexusFleet-ApiToken' -Token $token

    .EXAMPLE
    Save-NexusStoredToken -SecretName 'NexusFleet-InternalApiToken' -Token $internal -Label 'INTERNAL_API_TOKEN'
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$SecretName,

        [Parameter(Mandatory)]
        [securestring]$Token,

        [ValidateNotNullOrEmpty()]
        [string]$Label = 'API token'
    )

    $store = Get-NexusSecretStore -Store (Get-NexusConfig).Secrets.Store

    if ($store -eq 'File') {
        $file = Join-Path -Path (Get-NexusUserFolder) -ChildPath "secrets/$SecretName.clixml"
        try {
            $null = New-Item -Path (Split-Path -Path $file -Parent) -ItemType Directory -Force -ErrorAction Stop
            # Export-Clixml writes a SecureString encrypted (DPAPI on Windows), never as plain text.
            $Token | Export-Clixml -LiteralPath $file -Force -ErrorAction Stop
        }
        catch {
            $exception = [System.InvalidOperationException]::new("Could not store the $Label in '$file': $($_.Exception.Message)", $_.Exception)
            $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                    $exception, 'NexusFleet.TokenNotSaved', 'WriteError', $SecretName))
        }
        return
    }

    if (-not (Get-Command -Name Set-Secret -ErrorAction SilentlyContinue)) {
        $exception = [System.InvalidOperationException]::new(
            "The $Label cannot be stored: on this system NexusFleet keeps secrets with SecretManagement (a file made " +
            'with Export-Clixml is not encrypted on Linux and macOS). Install it with: Install-Module ' +
            'Microsoft.PowerShell.SecretManagement, Microsoft.PowerShell.SecretStore -Scope CurrentUser, and register a ' +
            'vault (see docs/security.md), or pass the value as a parameter on every run.')
        $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                $exception, 'NexusFleet.SecretManagementMissing', 'NotInstalled', $SecretName))
    }

    try {
        Set-Secret -Name $SecretName -SecureStringSecret $Token -ErrorAction Stop
    }
    catch {
        $exception = [System.InvalidOperationException]::new(
            "Could not store the $Label as '$SecretName'. Is a vault registered? See docs/security.md, or e.g.: " +
            'Install-Module Microsoft.PowerShell.SecretStore; Register-SecretVault -Name NexusFleet ' +
            "-ModuleName Microsoft.PowerShell.SecretStore -DefaultVault ($($_.Exception.Message))", $_.Exception)
        $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                $exception, 'NexusFleet.TokenNotSaved', 'WriteError', $SecretName))
    }
}
