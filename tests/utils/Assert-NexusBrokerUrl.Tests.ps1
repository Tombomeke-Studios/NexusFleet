[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Test data: fake broker URLs, never real ones.')]
param()

BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/Assert-NexusBrokerUrl.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/Test-NexusLoopbackHost.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/Get-NexusUserFolder.ps1')

    function ConvertTo-TestSecret {
        param([string]$Text)
        ConvertTo-SecureString -String $Text -AsPlainText -Force
    }
}

Describe 'Assert-NexusBrokerUrl' {
    It 'accepts <Url>' -ForEach @(
        @{ Url = 'amqp://fleet:Br0ker-pass@10.0.0.2:5672' }
        @{ Url = 'amqps://fleet:Br0ker-pass@broker.example.com:5671' }
        @{ Url = 'amqp://fleet:p%40ss%3Aword@10.0.0.2:5672' }
    ) {
        { Assert-NexusBrokerUrl -Url (ConvertTo-TestSecret $Url) -ExpectedHost ([uri]$Url).Host } | Should -Not -Throw
    }

    It 'refuses <Why>, and says so' -ForEach @(
        @{ Why = 'the brackets of an example'; Url = 'amqp://fleet:<Br0ker-pass>@10.0.0.2:5672'; Expected = '*contains < or >*' }
        @{ Why = 'an encoded bracket (a < typed into Set-NexusAgentSecret)'; Url = 'amqp://fleet:%3CBr0ker-pass%3E@10.0.0.2:5672'; Expected = '*contains < or >*' }
        @{ Why = 'a space'; Url = 'amqp://fleet:Br0ker pass@10.0.0.2:5672'; Expected = '*space*' }
        @{ Why = 'no URL at all'; Url = 'Br0ker-pass'; Expected = '*not a URL*' }
        @{ Why = 'another scheme'; Url = 'http://fleet:Br0ker-pass@10.0.0.2:5672'; Expected = '*does not start with amqp:// or amqps://*' }
        @{ Why = 'no user and no password'; Url = 'amqp://10.0.0.2:5672'; Expected = '*no user*no password*' }
        @{ Why = 'no password'; Url = 'amqp://fleet@10.0.0.2:5672'; Expected = '*no password*' }
        @{ Why = 'localhost (NexusFleet on the control plane, Broker.Host from http://localhost:9400)'; Url = 'amqp://fleet:Br0ker-pass@localhost:5672'; Expected = "*points to localhost*every node would look for the broker on itself*Broker = @{ Host = *" }
        @{ Why = '127.0.0.1'; Url = 'amqp://fleet:Br0ker-pass@127.0.0.1:5672'; Expected = '*points to 127.0.0.1*' }
    ) {
        { Assert-NexusBrokerUrl -Url (ConvertTo-TestSecret $Url) } |
            Should -Throw -ErrorId 'NexusFleet.BrokerUrlInvalid*' -ExpectedMessage $Expected
    }

    It 'never shows the password or the user in its error' {
        $caught = $null
        try {
            Assert-NexusBrokerUrl -Url (ConvertTo-TestSecret 'http://fleetuser:<Sup3rSecret>@10.0.0.2:5672')
        }
        catch {
            $caught = $_
        }

        $caught | Should -Not -BeNullOrEmpty
        $caught.Exception.Message | Should -Not -Match 'Sup3rSecret'
        $caught.Exception.Message | Should -Not -Match 'fleetuser'
        $caught.Exception.Message | Should -Match 'Set-NexusAgentSecret'
    }

    It 'only warns when the host is not Broker.Host' {
        Assert-NexusBrokerUrl -Url (ConvertTo-TestSecret 'amqp://fleet:Br0ker-pass@broker:5672') -ExpectedHost '10.0.0.2' -WarningVariable warnings -WarningAction SilentlyContinue

        $warnings | Should -HaveCount 1
        "$($warnings[0])" | Should -Match "points to 'broker', but Broker.Host in the config is '10\.0\.0\.2'"
        "$($warnings[0])" | Should -Not -Match 'Br0ker-pass'
    }

    It 'does not compare hosts without -ExpectedHost' {
        Assert-NexusBrokerUrl -Url (ConvertTo-TestSecret 'amqp://fleet:Br0ker-pass@broker:5672') -WarningVariable warnings -WarningAction SilentlyContinue

        $warnings | Should -HaveCount 0
    }
}
