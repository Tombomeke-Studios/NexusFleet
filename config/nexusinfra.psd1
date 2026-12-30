# Every NexusInfra-specific value NexusFleet uses. Nothing here is secret.
# Override any value for your own setup in config/nexusinfra.local.psd1 (git-ignored): that file only
# needs the keys you change, with the same structure, e.g. @{ Api = @{ BaseUrl = 'https://panel.example.com' } }
# Values verified against NexusInfra docs/images.md ("Adding a machine") at nexusfleet-baseline (v0.4.0).
@{
    # The platform the hosts become nodes of: the connector a run uses (K15, docs/connectors.md). The sections below
    # that belong to NexusInfra (Api, Agent, Broker, Health, Maintenance, Servers, Backup) are only read by its connector.
    Platform       = 'NexusInfra'

    Api            = @{
        # The gateway (port 9400) fronts the orchestrator and passes nxi_ tokens through.
        BaseUrl              = 'http://localhost:9400'
        TimeoutSeconds       = 30
        # Extra attempts for GET requests and network errors only; changing requests are never retried.
        RetryCount           = 2
        # The API token is only sent over plain http:// to this machine (localhost). Set to $true in your
        # local file only when the panel runs without TLS on a trusted network.
        AllowUnencryptedHttp = $false
        # Do not check the server's certificate (K40). Only for a self-signed certificate (Portainer's own on 9443) on
        # a network you trust: NexusFleet then cannot tell the server from an impostor. Connect-NexusFleet warns.
        SkipCertificateCheck = $false
        # Name under which Connect-NexusInfra -Save stores the API token with SecretManagement.
        SecretName           = 'NexusFleet-ApiToken'
    }

    Agent          = @{
        Image           = 'ghcr.io/tombomeke-studios/nexusinfra/node-agent:community'
        ContainerName   = 'nexusinfra-node-agent'
        Port            = 9100
        # Without a restart policy a crashed agent or a rebooted host leaves the node offline (fails silently).
        RestartPolicy   = 'unless-stopped'
        # Without this named volume, backups are lost when the container is replaced (fails silently).
        BackupVolume    = 'nexusinfra-backups'
        BackupMountPath = '/var/lib/nexusinfra/backups'
        DockerSocket    = '/var/run/docker.sock'
        HostGateway     = 'host.docker.internal:host-gateway'
        # On the host: the agent's environment, secrets included (mode 600, only root can read it).
        EnvFile         = '/etc/nexusinfra/agent.env'
        # On the host, only with Broker.Tls: the public certificate of the NexusFleet CA, which the agent trusts (K53).
        CaFile          = '/etc/nexusinfra/nexusfleet-ca.pem'
        # Names of the environment variables the agent reads.
        # A token of its own for every agent, instead of the one shared INTERNAL_API_TOKEN (K50). Only when NexusInfra
        # supports it; an older NexusInfra keeps using the shared token.
        PerNodeToken    = $true

        EnvNames        = @{
            NodeId           = 'NODE_ID'
            RabbitMqUrl      = 'RABBITMQ_URL'
            InternalApiToken = 'INTERNAL_API_TOKEN'
            AgentUrl         = 'AGENT_URL'
            # The node's own token (PerNodeToken).
            AgentToken       = 'AGENT_TOKEN'
            # Set to node when the agent reports under its own name (Broker.PerNodeUser with a NexusInfra that can, K51).
            ReportKeys       = 'REPORT_KEYS'
            # Node's own variable for an extra CA to trust (Broker.Tls, K53).
            ExtraCa          = 'NODE_EXTRA_CA_CERTS'
            # Only for a host with reach "outbound" (docs/agent-link.md).
            LinkUrl          = 'AGENT_LINK_URL'
            LinkToken        = 'AGENT_LINK_TOKEN'
            LinkInsecure     = 'AGENT_LINK_ALLOW_INSECURE'
        }
        # The agent link: how an agent with reach "outbound" connects to the control plane (docs/agent-link.md).
        Link            = @{
            # The WebSocket URL the agents dial, as the nodes reach it. Empty: Api.BaseUrl with http -> ws and
            # https -> wss, plus Path. Set it when the nodes reach the control plane under another name.
            Url  = ''
            Path = '/agent-link'
        }
        # Names under which Install-NexusNode finds the agent's secrets with SecretManagement, when they are not
        # passed as parameters. Store them with: Set-Secret -Name NexusFleet-RabbitMqUrl -Secret (Read-Host -AsSecureString)
        SecretNames     = @{
            RabbitMqUrl      = 'NexusFleet-RabbitMqUrl'
            InternalApiToken = 'NexusFleet-InternalApiToken'
        }
        # The agent proxy (K33, docs/security.md): for a host with reach "direct", the agent publishes its port on
        # 127.0.0.1 only, and Caddy in front of it lets only AllowFrom through. Docker-published ports bypass ufw, so a
        # firewall on the host cannot do this. On by default (K54): the control plane calls the agent on Port instead of
        # Agent.Port. AllowFrom: the address(es) the orchestrator reaches the nodes from (IP addresses or CIDR ranges, no
        # host names). Empty: every address of ControlPlane.Host and Broker.Host, which are the NexusInfra server.
        Proxy           = @{
            Enabled       = $true
            Image         = 'caddy:2.10.2-alpine'
            ContainerName = 'nexusfleet-agent-proxy'
            Port          = 9101
            AllowFrom     = @()
            # On the host: the proxy's Caddyfile, written by NexusFleet.
            ConfigFile    = '/etc/nexusinfra/agent-proxy/Caddyfile'
            # TLS between the orchestrator and the proxy (K34, docs/security.md#tls-to-the-agent-proxy), only with
            # Enabled. 'Auto': on when NexusInfra takes the CA of a node through its API (agent-ca, K54). On: every node gets a certificate of the NexusFleet CA (made once in
            # the user folder, K43) with its address as SAN, the proxy speaks only https, and a host's default
            # agentUrl becomes https://<address>:<Port>. NexusInfra 0.4 has no agent-ca: there, give it the CA by hand first
            # (Export-NexusFleetCertificate -ServerFolder, or the guided setup), then set this to $true.
            Tls           = @{
                Enabled         = 'Auto'
                # How long a node certificate is valid, and how many days before its end it is renewed.
                ValidDays       = 365
                RenewDays       = 30
                # On the host: the certificate and its key, both mode 600, owned by root.
                CertificateFile = '/etc/nexusinfra/agent-proxy/agent.crt'
                KeyFile         = '/etc/nexusinfra/agent-proxy/agent.key'
            }
        }
    }

    Docker         = @{
        # Installed by Install-NexusNode when Docker is missing: Ubuntu's own package, no extra apt repository.
        Package               = 'docker.io'
        # How long apt waits for another apt (unattended-upgrades on a fresh VM) to finish.
        AptLockTimeoutSeconds = 300
    }

    # The RabbitMQ broker as the nodes reach it (the agent connects to it). Only host and port: the full
    # RABBITMQ_URL contains credentials and is passed as a secret at install time. Host '' means the host of
    # Api.BaseUrl (the broker runs on the control plane); set it when the nodes reach the broker under another name.
    Broker         = @{
        Host          = ''
        Port          = 5672
        # TLS for every agent's connection to the broker (K35, K53). The broker needs a TLS listener with a certificate of
        # the NexusFleet CA first: Export-NexusFleetCertificate -ServerFolder writes the files for it, and the guided
        # setup does all of this. Set Port to the TLS port (5671) as well.
        Tls           = $false
        # A RabbitMQ user of its own for every node (K45): nexusfleet-<node>, with a random password and only the
        # rights its agent needs. Remove-NexusNode deletes it, so one node's access is revoked at once. NexusFleet makes
        # the user with rabbitmqctl in the broker container, over ssh to the control plane (ControlPlane.Host, User,
        # Port, KeyFile). Off: every agent uses the shared user from NexusInfra's .env.
        PerNodeUser   = $false
        # The broker's container on the control plane (NexusInfra's compose files name it nexusinfra-rabbitmq).
        ContainerName = 'nexusinfra-rabbitmq'
    }

    # Where NexusInfra's .env is (K23): NexusFleet reads the agent's three values (RABBITMQ_USER, RABBITMQ_PASS,
    # INTERNAL_API_TOKEN) from it, so nobody types or stores them. Secrets passed as parameters, or stored with
    # Set-NexusAgentSecret, win over the .env. EnvFile '' = not used. Host '' = the file is on this computer;
    # otherwise the machine it is on, read over ssh (User/Port/KeyFile as for a node; KeyFile '' = ssh's default key).
    ControlPlane   = @{
        EnvFile = ''
        Host    = ''
        User    = ''
        Port    = 22
        KeyFile = ''
    }

    Ssh            = @{
        # How long ssh waits for a connection.
        ConnectTimeoutSeconds      = 10
        # Own known_hosts file, or '' for ssh's default (~/.ssh/known_hosts).
        KnownHostsFile             = ''
        # Keepalive: a host that freezes while a command runs fails after interval x count seconds without an
        # answer, instead of keeping the whole run waiting. 0 turns the keepalive off.
        ServerAliveIntervalSeconds = 15
        ServerAliveCountMax        = 4
    }

    Preflight      = @{
        # Test-NexusHost fails a host below this free space on / (Docker images and the agent need room).
        MinDiskFreeMB = 2048
        # Values of ID in /etc/os-release that NexusFleet supports.
        SupportedOs   = @('ubuntu')
        # How many hosts are checked at the same time.
        ThrottleLimit = 10
    }

    Install        = @{
        # How many hosts Install-NexusNode installs at the same time (each one downloads Docker and the agent image).
        ThrottleLimit = 5
    }

    Health         = @{
        # NexusInfra marks a node degraded after 3 s and offline after 10 s without a heartbeat.
        DegradedAfterSeconds = 3
        OfflineAfterSeconds  = 10
        # How long Install-NexusNode waits for a new node to become healthy, and how often it checks.
        VerifyTimeoutSeconds = 60
        PollIntervalSeconds  = 2
    }

    Maintenance    = @{
        # Update-NexusNode: what happens to the servers on a node while its agent is upgraded. Keep: they keep
        # running (recreating the agent does not stop them). Stop: stopped before the upgrade, started after it.
        # Move: moved to another node first, where they stay.
        Servers            = 'Keep'
        # How long Update-NexusNode waits until the stopped servers are reported stopped.
        StopTimeoutSeconds = 120
        # How long Update-NexusNode -Servers Move waits for one server: NexusInfra copies its data to the other node.
        MoveTimeoutSeconds = 1800
    }

    Log            = @{
        # The folder that holds one folder per run (<RunId>/), or '' for logs/ in your NexusFleet user folder
        # (%APPDATA%\NexusFleet on Windows, ~/.config/nexusfleet on Linux and macOS; K19).
        Directory = ''
        # How many run folders to keep; starting a run removes the oldest beyond this number. 0 keeps every run.
        KeepRuns  = 50
    }

    Secrets        = @{
        # Where Connect-NexusInfra and Set-NexusAgentSecret keep secrets (K20, decided 2026-12-10). 'Auto': on Windows
        # a file in your user folder, encrypted for your Windows account (DPAPI, no module, no vault); on Linux and
        # macOS SecretManagement. 'File' forces the file (Windows only), 'SecretManagement' forces a vault everywhere.
        Store = 'Auto'
    }

    # Only read when Platform = 'Portainer' (docs/connectors.md, K27). Api then describes the Portainer server:
    # Api.BaseUrl is its address with /api (e.g. https://portainer.example.com:9443/api) and Api.SecretName the name of
    # its stored API key. Verified against Portainer CE 2.x (docs/connectors.md, "Verified").
    Portainer      = @{
        # Portainer takes an API key in this header.
        ApiKeyHeader         = 'X-API-Key'
        # The environment group a new environment goes into; 1 is Portainer's own group "Unassigned".
        GroupId              = 1
        # Name under which Set-NexusAgentSecret -AgentSecret stores the AGENT_SECRET shared by the server and the agents.
        AgentSecretName      = 'NexusFleet-PortainerAgentSecret'
        # How long Install-NexusNode waits until Portainer reports a new environment up, and how often it asks.
        VerifyTimeoutSeconds = 60
        PollIntervalSeconds  = 2
    }

    # The Portainer agent on every host, as Portainer's own "Add environment" wizard starts it (Docker Standalone).
    PortainerAgent = @{
        # Use the version of your Portainer server (e.g. portainer/agent:2.33.6); lts follows Portainer's LTS release.
        Image         = 'portainer/agent:lts'
        ContainerName = 'portainer_agent'
        # Portainer calls the agent on tcp://<host address>:<Port>, over TLS the agent makes itself.
        Port          = 9001
        RestartPolicy = 'always'
        DockerSocket  = '/var/run/docker.sock'
        # The agent reads the volumes of the host's Docker here; the right side must stay /var/lib/docker/volumes.
        VolumesPath   = '/var/lib/docker/volumes'
        # On the host: the agent's environment with the AGENT_SECRET (mode 600, only root can read it).
        EnvFile       = '/etc/portainer/agent.env'
        SecretEnvName = 'AGENT_SECRET'
    }

    Servers        = @{
        # How many servers Get-NexusServer asks per request. NexusInfra gives at most 200 per page.
        PageSize   = 200
        # How many servers Invoke-NexusFleetAction sends per request. NexusInfra refuses more than 100.
        BulkMaxIds = 100
    }

    # Backups (K30-K32): NexusInfra takes them, keeps them on the node and removes what its retention policy no
    # longer keeps. NexusFleet only starts them across the fleet and checks that every server has this policy.
    Backup         = @{
        # The policy every server should have: keep at most KeepLast backups, none older than KeepDays days.
        # 0 = no limit of that kind. Both 0: Test-NexusBackupRetention only checks each server against its own policy.
        KeepLast       = 0
        KeepDays       = 0
        # How long Backup-NexusFleet waits for one backup: NexusInfra answers only when the node wrote the tar.
        TimeoutSeconds = 300
    }
}
