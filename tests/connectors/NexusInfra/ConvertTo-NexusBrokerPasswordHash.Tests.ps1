# ConvertTo-NexusBrokerPasswordHash (K45): RabbitMQ's rabbit_password_hashing_sha256, made by NexusFleet so the broker
# only ever gets the hash.
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll are used in It blocks; the analyzer does not look across script blocks.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Test data: a fake password, never a real secret.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../../NexusFleet.psd1') -Force -PassThru
    $password = ConvertTo-SecureString -String 'test12' -AsPlainText -Force
}

AfterAll {
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'ConvertTo-NexusBrokerPasswordHash' {
    It 'gives the hash of RabbitMQ''s own example (docs "Credentials and Passwords": test12, salt 908D C60A)' {
        $hash = & $module { param([securestring]$Password) ConvertTo-NexusBrokerPasswordHash -Password $Password -Salt ([byte[]](0x90, 0x8D, 0xC6, 0x0A)) } $password

        $hash | Should -Be 'kI3GCqW5JLMJa4iX1lo7X4D6XbYqlLgxIs30+P6tENUV2POR'
    }

    It 'is the salt followed by SHA-256 of the salt and the password, as Base64' {
        $salt = [byte[]](0x90, 0x8D, 0xC6, 0x0A)

        $hash = & $module { param([securestring]$Password, [byte[]]$Salt) ConvertTo-NexusBrokerPasswordHash -Password $Password -Salt $Salt } $password $salt

        $bytes = [Convert]::FromBase64String($hash)
        $bytes.Count | Should -Be 36
        $bytes[0..3] | Should -Be $salt
        $expected = [System.Security.Cryptography.SHA256]::HashData([byte[]]($salt + [System.Text.Encoding]::UTF8.GetBytes('test12')))
        [Convert]::ToBase64String($bytes[4..35]) | Should -Be ([Convert]::ToBase64String($expected))
    }

    It 'takes a new random salt each time, so the same password gives another hash' {
        $first = & $module { param([securestring]$Password) ConvertTo-NexusBrokerPasswordHash -Password $Password } $password
        $second = & $module { param([securestring]$Password) ConvertTo-NexusBrokerPasswordHash -Password $Password } $password

        $first | Should -Not -Be $second
    }
}
