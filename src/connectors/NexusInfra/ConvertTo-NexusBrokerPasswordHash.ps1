function ConvertTo-NexusBrokerPasswordHash {
    <#
    .SYNOPSIS
    Turns a broker password into the salted hash RabbitMQ stores, so the password itself never reaches the broker.

    .DESCRIPTION
    RabbitMQ keeps no passwords, only a hash of each (its default rabbit_password_hashing_sha256):
      1. four random bytes, the salt;
      2. SHA-256 of the salt followed by the password (UTF-8);
      3. the salt followed by that hash, as Base64.
    NexusFleet makes this hash itself and gives RabbitMQ only the hash (rabbitmqctl import_definitions, K45). The
    password goes to the agent's env file and nowhere else. A hash of a random 48-character password cannot be turned
    back into it, and RabbitMQ does not accept the hash in place of the password, so the hash is no secret worth
    hiding on the control plane.

    .PARAMETER Password
    The password.

    .PARAMETER Salt
    The four salt bytes. Only for a test that needs a known result; by default four random bytes.

    .EXAMPLE
    ConvertTo-NexusBrokerPasswordHash -Password $securePassword

    Returns a Base64 text of 48 characters (4 + 32 bytes), different on every call because of the salt.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [securestring]$Password,

        [ValidateCount(4, 4)]
        [byte[]]$Salt = [System.Security.Cryptography.RandomNumberGenerator]::GetBytes(4)
    )

    $passwordBytes = [System.Text.Encoding]::UTF8.GetBytes([System.Net.NetworkCredential]::new('', $Password).Password)
    $hash = [System.Security.Cryptography.SHA256]::HashData([byte[]]($Salt + $passwordBytes))
    [Convert]::ToBase64String([byte[]]($Salt + $hash))
}
