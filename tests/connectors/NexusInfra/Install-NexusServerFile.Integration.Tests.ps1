# Integration test: NexusFleet puts the TLS files on a server itself (K55), over ssh and with the real docker compose. The
# server is the node lab's control-plane container (ssh, sudo without a password, the lab's Docker socket). In it the test
# makes a small bundle with the two services the step starts again: the lab's own RabbitMQ image as the broker, and
# the same image doing nothing as the orchestrator. A second bundle cannot get port 5671, so it must be put back.
# Skipped when the lab is not running.
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: variables set in BeforeAll are used in It blocks; the analyzer does not look across script blocks.')]
param()

BeforeAll {
    $module = Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../../../NexusFleet.psd1') -Force -PassThru
    $keys = Join-Path -Path $PSScriptRoot -ChildPath '../../../lab/node-lab/.keys'
    $labAvailable = (Test-Path -Path "$keys/nexusinfra.lab.psd1") -and (Test-Connection -TargetName '127.0.0.1' -TcpPort 2230 -TimeoutSeconds 2 -Quiet)
    $root = '/tmp/nexusfleet-lab-server'
    if (-not $labAvailable) {
        return
    }

    $config = & $module { param($Local) Get-NexusConfig -LocalPath $Local } "$keys/nexusinfra.lab.psd1"
    $onServer = {
        param([string]$Command)
        & $module {
            param($Config, $Command)
            $machine = [pscustomobject]@{ Name = 'control-plane'; Address = $Config.ControlPlane.Host; Port = $Config.ControlPlane.Port; User = $Config.ControlPlane.User; KeyFile = $Config.ControlPlane.KeyFile }
            $ssh = Get-NexusSshParameter -HostInfo $machine -Config $Config
            Invoke-NexusHostCommand @ssh -Command $Command
        } $config $Command
    }
    $image = docker inspect nexusfleet-node-lab-rabbitmq --format '{{.Config.Image}}'
    # The folder is mounted at the same path in the server and on this machine, so Docker finds the files compose names.
    $makeBundle = {
        param([string]$Name)
        $compose = "services:`n  rabbitmq: { image: '$image' }`n  orchestrator: { image: '$image', entrypoint: ['sleep', 'infinity'] }`n"
        $made = & $onServer ("sudo -n install -d -o fleet $root/$Name && cd $root/$Name && printf '%s' '$([Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($compose)))' | base64 -d > docker-compose.yml && " +
            'echo BROKER_TLS_BIND=127.0.0.1 > .env && sudo -n docker compose up -d && ' +
            'for i in $(seq 40); do sudo -n docker compose exec -T -u rabbitmq rabbitmq rabbitmq-diagnostics -q check_running </dev/null >/dev/null 2>&1 && exit 0; sleep 2; done; exit 1')
        if (-not $made.Succeeded) { throw "The test server '$Name' did not start: $($made.StdErr)" }
    }
    $place = {
        param([string]$Name)
        $config.ControlPlane.EnvFile = "$root/$Name/.env"
        & $module { param($Config, $Folder) Install-NexusServerFile -Config $Config -Folder $Folder } $config "$keys/server"
    }
}

AfterAll {
    if ($labAvailable) {
        $null = & $onServer "for d in $root/*/; do cd `"`$d`" && sudo -n docker compose down -v --timeout 2; done; sudo -n rm -rf $root/*"
    }
    Remove-Module -Name NexusFleet -Force -ErrorAction SilentlyContinue
}

Describe 'Install-NexusServerFile in the node lab (K55)' -Tag 'Integration' {
    BeforeEach {
        if (-not $labAvailable) {
            Set-ItResult -Skipped -Because 'the node lab is not running (./lab/node-lab/Start-NodeLab.ps1)'
        }
    }

    It 'gives a running broker a TLS listener with the certificate, and the orchestrator the CA' {
        & $makeBundle 'first'

        & $place 'first'

        $listeners = (& $onServer "cd $root/first && sudo -n docker compose exec -T rabbitmq rabbitmq-diagnostics -q listeners </dev/null").StdOut
        $listeners | Should -Match '5671.*amqp/ssl'
        $listeners | Should -Match '5672' -Because 'the plain port stays until every node moved'
        (& $onServer "cd $root/first && sudo -n docker compose exec -T orchestrator cat /etc/nexusfleet/nexusfleet-ca.pem </dev/null").StdOut |
            Should -Match 'BEGIN CERTIFICATE'
    }

    It 'puts everything back when it does not work: port 5671 is taken by the first server' {
        & $makeBundle 'second'

        { & $place 'second' } | Should -Throw -ErrorId 'NexusFleet.ServerFilesFailed*' -ExpectedMessage '*port is already allocated*everything was put back*'

        $after = & $onServer "cd $root/second && ls -A && sudo -n docker compose ps --status running --services"
        ($after.StdOut -split "`n").Trim() | Sort-Object | Should -Be @('.env', 'docker-compose.yml', 'orchestrator', 'rabbitmq')
    }
}
