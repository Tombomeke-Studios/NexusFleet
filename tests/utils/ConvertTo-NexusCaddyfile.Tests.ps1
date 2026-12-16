[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll are used in It blocks; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/ConvertTo-NexusCaddyfile.ps1')
}

Describe 'ConvertTo-NexusCaddyfile' {
    BeforeAll {
        $text = ConvertTo-NexusCaddyfile -Port 9101 -TargetPort 9100 -AllowFrom '10.0.0.2', '192.168.1.0/24'
        $lines = $text -split "`n"
    }

    It 'listens on the proxy port with plain HTTP, and turns off the admin API and automatic HTTPS' {
        $lines | Should -Contain '    admin off'
        $lines | Should -Contain '    auto_https off'
        $lines | Should -Contain 'http://:9101 {'
    }

    It 'closes every connection that does not come from the allowlist' {
        $lines | Should -Contain '    @denied not remote_ip 10.0.0.2 192.168.1.0/24'
        $lines | Should -Contain '    abort @denied'
    }

    It 'sends the rest to the agent on 127.0.0.1' {
        $lines | Should -Contain '    reverse_proxy 127.0.0.1:9100'
    }

    It 'has Linux line endings only and ends with one line break, as the file on the host does' {
        $text | Should -Not -Match "`r"
        $text | Should -Match "}`n$"
        $text | Should -Not -Match "`n`n$"
    }

    It 'is the same text every time, so its hash can tell whether the host has the current one' {
        ConvertTo-NexusCaddyfile -Port 9101 -TargetPort 9100 -AllowFrom '10.0.0.2', '192.168.1.0/24' | Should -BeExactly $text
    }

    Context 'with -Tls (K34)' {
        BeforeAll {
            $tlsText = ConvertTo-NexusCaddyfile -Port 9101 -TargetPort 9100 -AllowFrom '10.0.0.2' -Tls
            $tlsLines = $tlsText -split "`n"
        }

        It 'listens with https only, with the certificate NexusFleet put on the host' {
            $tlsLines | Should -Contain 'https://:9101 {'
            $tlsLines | Should -Contain '    tls /etc/caddy/agent.crt /etc/caddy/agent.key'
            $tlsLines | Should -Not -Contain 'http://:9101 {'
        }

        It 'keeps the allowlist and the target, and asks no certificate authority for anything' {
            $tlsLines | Should -Contain '    abort @denied'
            $tlsLines | Should -Contain '    reverse_proxy 127.0.0.1:9100'
            $tlsLines | Should -Contain '    auto_https off'
        }

        It 'differs from the Caddyfile without TLS, so turning TLS on or off makes the proxy again' {
            $tlsText | Should -Not -Be (ConvertTo-NexusCaddyfile -Port 9101 -TargetPort 9100 -AllowFrom '10.0.0.2')
        }
    }
}
