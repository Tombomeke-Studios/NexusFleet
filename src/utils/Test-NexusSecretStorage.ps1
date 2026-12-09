function Test-NexusSecretStorage {
    <#
    .SYNOPSIS
    Tells whether NexusFleet can store a secret on this computer right now, without setting anything up first.

    .DESCRIPTION
    True when Secrets.Store points to a file (on Windows by default, K20), or when SecretManagement is installed and
    has at least one registered vault. Start-NexusFleetSetup only offers to store the token and the agent's secrets
    when this is true; it never installs a module or registers a vault itself. Without storage, the secrets are used
    for this run only and asked again next time.

    .EXAMPLE
    if (Test-NexusSecretStorage) { 'secrets can be stored' }
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param()

    $store = Get-NexusSecretStore -Store (Get-NexusConfig).Secrets.Store
    if ($store -eq 'File') {
        return $true
    }
    if (-not (Get-Command -Name Get-SecretVault -ErrorAction SilentlyContinue)) {
        return $false
    }
    $vaults = @(Get-SecretVault -ErrorAction SilentlyContinue)
    $vaults.Count -gt 0
}
