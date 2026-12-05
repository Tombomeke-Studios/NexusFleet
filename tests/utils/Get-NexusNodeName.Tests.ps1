BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../../src/utils/Get-NexusNodeName.ps1')
}

Describe 'Get-NexusNodeName' {
    It 'turns <Address> into <Expected>' -ForEach @(
        @{ Address = '20.31.4.5'; Expected = 'node-20-31-4-5' }
        @{ Address = 'VM1.Example.com'; Expected = 'node-vm1-example-com' }
        @{ Address = 'fd00::5'; Expected = 'node-fd00-5' }
    ) {
        Get-NexusNodeName -Address $Address | Should -Be $Expected
    }

    It 'keeps at most 63 characters and never ends with a dash' {
        $name = Get-NexusNodeName -Address (('a' * 57) + '.b.example.com')

        $name.Length | Should -BeLessOrEqual 63
        $name | Should -Match '^[a-z][a-z0-9-]{0,62}$'
        $name | Should -Not -Match '-$'
    }
}
