[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Test data: a fake password, never a real one.')]
param()

BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/ConvertTo-NexusBrokerUrl.ps1')
}

Describe 'ConvertTo-NexusBrokerUrl' {
    It 'builds amqp://user:password@host:port as a SecureString' {
        $password = ConvertTo-SecureString -String 'plain-pass' -AsPlainText -Force

        $url = ConvertTo-NexusBrokerUrl -User 'nexusinfra' -Password $password -BrokerHost '10.0.0.2' -Port 5672

        $url | Should -BeOfType [securestring]
        [System.Net.NetworkCredential]::new('', $url).Password | Should -Be 'amqp://nexusinfra:plain-pass@10.0.0.2:5672'
    }

    It 'encodes a password with @ : / so it stays one password' {
        $password = ConvertTo-SecureString -String 'p@ss:w/rd' -AsPlainText -Force

        $url = ConvertTo-NexusBrokerUrl -User 'nexusinfra' -Password $password -BrokerHost 'panel.example.com' -Port 5672

        [System.Net.NetworkCredential]::new('', $url).Password | Should -Be 'amqp://nexusinfra:p%40ss%3Aw%2Frd@panel.example.com:5672'
    }

    It 'builds amqps:// with -Tls, for a broker with a TLS listener (K35)' {
        $password = ConvertTo-SecureString -String 'pass' -AsPlainText -Force

        $url = ConvertTo-NexusBrokerUrl -User 'nexusinfra' -Password $password -BrokerHost 'broker.example.com' -Port 5671 -Tls

        [System.Net.NetworkCredential]::new('', $url).Password | Should -Be 'amqps://nexusinfra:pass@broker.example.com:5671'
    }

    It 'puts an IPv6 address between brackets' {
        $password = ConvertTo-SecureString -String 'pass' -AsPlainText -Force

        $url = ConvertTo-NexusBrokerUrl -User 'nexusinfra' -Password $password -BrokerHost 'fd00::5' -Port 5672

        [System.Net.NetworkCredential]::new('', $url).Password | Should -Be 'amqp://nexusinfra:pass@[fd00::5]:5672'
    }
}
