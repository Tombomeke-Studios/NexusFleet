# Configuration reference

Every value NexusFleet needs about NexusInfra and about your hosts lives in
[config/nexusinfra.psd1](../config/nexusinfra.psd1). None of it is secret. The functions never hard-code any of it.

## Your user folder

NexusFleet keeps your own files in a folder of your user account, so they work the same for a module installed from
the PowerShell Gallery and for a clone of the repository:

| System | Folder |
|---|---|
| Windows | `%APPDATA%\NexusFleet` (e.g. `C:\Users\tom\AppData\Roaming\NexusFleet`) |
| Linux, macOS | `$XDG_CONFIG_HOME/nexusfleet`, or `~/.config/nexusfleet` |

| File | What |
|---|---|
| `config.psd1` | Your settings, in the same structure as `config/nexusinfra.psd1`, with only the keys you change |
| `secrets/` | Stored secrets, on Windows (see [`Secrets.Store`](#secrets-where-secrets-are-kept)) |
| `logs/` | One folder per run (see [`Log.Directory`](#log-the-run-logs)) |
| `tls/` | The NexusFleet CA for TLS to the agent proxy (K34, K43): `nexusfleet-ca.pem` (public) and its key (Windows: DPAPI-encrypted `.clixml`; Linux, macOS: mode `600`). Made the first time it is needed; back it up ([security.md](security.md#tls-to-the-agent-proxy)) |

The environment variable `NEXUSFLEET_HOME` names another folder (the tests use it, so they never touch your files).

## Changing a value

Do not edit `config/nexusinfra.psd1` for your own setup. Put the keys you change in `config.psd1` in your
[user folder](#your-user-folder), in the same structure. In a clone of the repository you can also use
`config/nexusinfra.local.psd1` (git-ignored); it goes on top of your user settings.

The order, each on top of the one before: `config/nexusinfra.psd1` (the defaults) → `config.psd1` in your user folder
→ `config/nexusinfra.local.psd1`, or the file `NEXUSFLEET_CONFIG` names. The most specific wins, as with `git config`.

```powershell
@{
    Api    = @{ BaseUrl = 'https://panel.example.com' }
    Broker = @{ Host = '10.0.0.2' }
    Health = @{ VerifyTimeoutSeconds = 120 }
}
```

Each file is merged into the one before it key by key, so nested tables keep the keys you do not mention. A key
that does not exist in the default config, which is probably a typo, gives a warning.

### Another override: `NEXUSFLEET_CONFIG`

To switch between overrides (the node lab, the lab VMs, your own panel) without copying files, point the
environment variable `NEXUSFLEET_CONFIG` at the one you want. It is used instead of `config/nexusinfra.local.psd1`:

```powershell
$env:NEXUSFLEET_CONFIG = './lab/node-lab/.keys/nexusinfra.lab.psd1'
Connect-NexusInfra -Token $token
Remove-Item Env:NEXUSFLEET_CONFIG   # back to config/nexusinfra.local.psd1
```

A file the variable names must exist: NexusFleet stops with an error instead of quietly falling back to another
panel.

## Validation

Every cmdlet reads the config when it starts (`Get-NexusConfig`) and checks every value against a rule. All problems
are reported in one error, with the file(s) read:

```text
NexusFleet config is not valid (read from: .../config/nexusinfra.psd1, .../config/nexusinfra.local.psd1):
- Agent.Port must be a port number 1-65535, but is '70000'
- Health.OfflineAfterSeconds must be greater than Health.DegradedAfterSeconds
```

The test `tests/Quality.Tests.ps1` makes sure every key below has such a rule.

## Keys

### `Platform`: which connector

| Key | Default | Rule | Meaning |
|---|---|---|---|
| `Platform` | `'NexusInfra'` | letters and digits | The platform the hosts become nodes of, so the connector a run uses ([connectors.md](connectors.md)). Its installation steps run after the shared ones; a name no connector has stops with `NexusFleet.UnknownPlatform`. The sections `Agent`, `Broker`, `Health`, `Maintenance` and `Servers` belong to the NexusInfra connector, `Portainer` and `PortainerAgent` to the Portainer connector; `Api` describes the server of the chosen platform (K27). |

### `Api`: the NexusInfra panel (or the Portainer server)

With `Platform = 'Portainer'` these keys describe the Portainer server: `BaseUrl` is its address **with `/api`**
(`https://portainer.example.com:9443/api`), and give `SecretName` a name of its own (e.g.
`NexusFleet-PortainerApiKey`), so its API key is not mixed up with a NexusInfra token. See
[Portainer](#portainer-and-portaineragent-only-for-platform-portainer) below.

| Key | Default | Rule | Meaning |
|---|---|---|---|
| `BaseUrl` | `http://localhost:9400` | http(s) URL | The panel's gateway. `Connect-NexusInfra -BaseUrl` overrides it for one session. |
| `TimeoutSeconds` | `30` | 1-300 | Time-out per API request. |
| `RetryCount` | `2` | 0-10 | Extra attempts, for GET requests after a network error or 502/503/504 only. Changing requests are never repeated. |
| `AllowUnencryptedHttp` | `$false` | boolean | Allow sending the API token over plain `http://` to a host other than this machine. Set it only on a trusted lab network; see [security.md](security.md). |
| `SkipCertificateCheck` | `$false` | boolean | Do not check the server's certificate (K40). Only for a self-signed certificate, such as Portainer's own on port 9443, on a network you trust: NexusFleet then cannot tell the server from one that pretends to be it. `Connect-NexusFleet` warns once per session. Better: give the server a certificate this computer trusts. |
| `SecretName` | `NexusFleet-ApiToken` | secret name | Where `Connect-NexusInfra -Save` stores the token with SecretManagement. |

### `Agent`: the NexusInfra node agent on each host

| Key | Default | Rule | Meaning |
|---|---|---|---|
| `Image` | `ghcr.io/tombomeke-studios/nexusinfra/node-agent:community` | image name | The agent image. Pin a version (for example `...:0.4.0-community`) so every node runs the same agent as the control plane. |
| `ContainerName` | `nexusinfra-node-agent` | container name | The name of the container on each host. |
| `Port` | `9100` | 1-65535 | The agent's port, published on the host. It is also the port in the default `agentUrl` of the inventory. |
| `RestartPolicy` | `unless-stopped` | `unless-stopped` or `always` | Without one, a crashed agent or a rebooted host leaves the node offline, and nothing reports it. Other policies are refused. |
| `BackupVolume` | `nexusinfra-backups` | volume name | The named volume for the agent's backups. Without it, backups are lost when the container is replaced. |
| `BackupMountPath` | `/var/lib/nexusinfra/backups` | absolute path | Where the backup volume is mounted in the container. |
| `DockerSocket` | `/var/run/docker.sock` | absolute path | The host's Docker socket, mounted so the agent can run servers. |
| `HostGateway` | `host.docker.internal:host-gateway` | `<name>:host-gateway` | Lets the agent reach a server's published port on the host. |
| `EnvFile` | `/etc/nexusinfra/agent.env` | absolute file path | On the host: the agent's environment, secrets included. NexusFleet writes it with mode 600, owned by root. |
| `CaFile` | `/etc/nexusinfra/nexusfleet-ca.pem` | absolute file path | On the host, only with `Broker.Tls`: the public certificate of the NexusFleet CA, which the agent trusts. |
| `PerNodeToken` | `$true` | `$true`/`$false` | Give every agent a token of its own instead of the shared `INTERNAL_API_TOKEN`, when NexusInfra supports it ([security.md](security.md#a-token-per-node), K50). An older NexusInfra keeps the shared token. Off: the next install goes back to the shared token. |
| `EnvNames.NodeId` | `NODE_ID` | variable name | The environment variable names the agent reads. Change them only when NexusInfra does. |
| `EnvNames.RabbitMqUrl` | `RABBITMQ_URL` | variable name | |
| `EnvNames.InternalApiToken` | `INTERNAL_API_TOKEN` | variable name | |
| `EnvNames.AgentUrl` | `AGENT_URL` | variable name | |
| `EnvNames.AgentToken` | `AGENT_TOKEN` | variable name | The node's own token (`PerNodeToken`). |
| `EnvNames.ReportKeys` | `REPORT_KEYS` | variable name | Set to `node` when the agent must report under its own name (`Broker.PerNodeUser` with a NexusInfra that has `node-routing`, K51). |
| `EnvNames.ExtraCa` | `NODE_EXTRA_CA_CERTS` | variable name | Node's own variable for an extra CA to trust. Only with `Broker.Tls`. |
| `EnvNames.LinkUrl` | `AGENT_LINK_URL` | variable name | For a host with `reach: outbound` only (see [agent-link.md](agent-link.md)). |
| `EnvNames.LinkToken` | `AGENT_LINK_TOKEN` | variable name | |
| `EnvNames.LinkInsecure` | `AGENT_LINK_ALLOW_INSECURE` | variable name | Set to `true` only when the link URL is `ws://` (a lab). |
| `Link.Url` | `''` | `''` or a `ws://`/`wss://` URL | The URL an outbound agent dials, as the nodes reach the control plane. Empty: the connected panel address (its public address, `PANEL_URL`, when connected on `localhost`) with `http` → `ws` and `https` → `wss`, plus `Link.Path`. A URL on `localhost` is refused for an outbound host (`NexusFleet.AgentLinkLoopback`). |
| `Link.Path` | `/agent-link` | path starting with `/` | The gateway route of the agent link. |
| `SecretNames.RabbitMqUrl` | `NexusFleet-RabbitMqUrl` | secret name | Where `Install-NexusNode` finds the broker URL with SecretManagement when `-RabbitMqUrl` is not given. |
| `SecretNames.InternalApiToken` | `NexusFleet-InternalApiToken` | secret name | Likewise for `-InternalApiToken`. |
| `Proxy.Enabled` | `$true` | `$true`/`$false` | On by default (K54). The agent proxy ([security.md](security.md#the-agent-proxy), K33). On, a `reach: direct` host publishes the agent's port on `127.0.0.1` only, and Caddy in front of it lets only `Proxy.AllowFrom` through. A host's default agentUrl becomes `http://<address>:<Proxy.Port>`. Off again: the next install publishes the agent as before and removes the proxy. |
| `Proxy.Image` | `caddy:2.10.2-alpine` | image name | The Caddy image of the proxy, pinned to a version. |
| `Proxy.ContainerName` | `nexusfleet-agent-proxy` | container name | The proxy container on each host. |
| `Proxy.Port` | `9101` | 1-65535, not `Agent.Port` | Where the proxy listens, on every address of the host (it runs on the host network, so `ufw` applies to it). |
| `Proxy.AllowFrom` | `@()` | IP addresses or CIDR ranges | Who reaches the agent: the address the orchestrator connects from, as the nodes see it. Empty: every IP address of `ControlPlane.Host` and `Broker.Host`, which are the NexusInfra server. Set it when that is not the address the nodes see, for example behind NAT: `@('192.168.1.10')` or `@('10.0.0.0/24')`. No host names. Every other connection is closed at once. |
| `Proxy.ConfigFile` | `/etc/nexusinfra/agent-proxy/Caddyfile` | absolute Linux path | The proxy's Caddyfile on each host, written by NexusFleet. |
| `Proxy.Tls.Enabled` | `'Auto'` | `'Auto'`/`$true`/`$false`, only with `Proxy.Enabled` | `'Auto'` (K54): on when the connected NexusInfra lists `agent-ca`. TLS between the orchestrator and the proxy ([security.md](security.md#tls-to-the-agent-proxy), K34). On, every `reach: direct` node gets a certificate of the NexusFleet CA for the address of its agentUrl, the proxy speaks https only, and a host's default agentUrl becomes `https://<address>:<Proxy.Port>`. The orchestrator must trust the CA first (`Export-NexusFleetCertificate` and a `docker-compose.override.yml`). Off again: plain http, and the certificate leaves the host. |
| `Proxy.Tls.ValidDays` | `365` | 1-3650 | How long a node certificate is valid (never longer than the CA). |
| `Proxy.Tls.RenewDays` | `30` | 0-3650, less than `ValidDays` | A certificate valid for fewer days than this is renewed by the next `Install-NexusNode` or `Sync-NexusFleet`. |
| `Proxy.Tls.CertificateFile` | `/etc/nexusinfra/agent-proxy/agent.crt` | absolute Linux path | The node certificate on each host (mode `600`, root). |
| `Proxy.Tls.KeyFile` | `/etc/nexusinfra/agent-proxy/agent.key` | absolute Linux path | Its private key on each host (mode `600`, root); it arrives over the stdin of ssh. |

### `Docker`: installing Docker on a host that has none

| Key | Default | Rule | Meaning |
|---|---|---|---|
| `Package` | `docker.io` | Debian package name | Ubuntu's own Docker package, so no extra apt repository or signing key is needed. |
| `AptLockTimeoutSeconds` | `300` | 0-3600 | How long apt waits for another apt run to finish. On a fresh VM, unattended-upgrades often holds the lock. |

### `Broker`: the RabbitMQ broker, as the hosts reach it

| Key | Default | Rule | Meaning |
|---|---|---|---|
| `Host` | `''` | host name or IP, or `''` | The broker's address **as seen from the hosts**. `''` means the host of `Api.BaseUrl`: NexusInfra runs the broker on the control plane, so with a panel at `https://panel.example.com` the hosts use `panel.example.com:5672`. Set it only when the hosts reach the broker under another name (a private address, say), and when NexusFleet runs on the control plane and talks to the panel on `localhost` without NexusInfra giving its public address (`PANEL_URL`): a broker on `localhost` is refused, because every node would look for it on itself ([deployment.md](deployment.md#on-the-nexusinfra-server)). `Test-NexusHost` checks it from each host; `Set-NexusAgentSecret` builds the broker URL with it. |
| `Port` | `5672` | 1-65535 | The AMQP port. With `Tls`, the broker's TLS port (often `5671`); the `.env`'s `BROKER_PORT` is then not used. |
| `Tls` | `$false` | `$true`/`$false` | Every agent connects to the broker over TLS (`amqps://`) and trusts the NexusFleet CA next to the public ones ([security.md](security.md#tls-to-the-broker), K53). The broker needs its certificate first; the guided setup does all of it. Set `Port` too. |
| `PerNodeUser` | `$false` | `$true`/`$false` | Give every node its own broker user `nexusfleet-<node>`, with a random password and only the rights its agent needs, and delete it with `Remove-NexusNode` (K45, [security.md](security.md#a-broker-user-per-node)). Made with `rabbitmqctl` over ssh on the control plane, so it needs `ControlPlane.Host` and `ControlPlane.User` (the config is refused without them), and that user must be able to run `docker` there (itself, or with `sudo -n`). Off: the step `BrokerUser` does not run, and every agent uses the shared user of NexusInfra's `.env`. Turning it off again later: `Install-NexusNode -Force` gives the agents the shared URL back; their users stay until `Remove-NexusNode` with the switch on. |
| `ContainerName` | `'nexusinfra-rabbitmq'` | Docker container name | The broker's container on the control plane, as NexusInfra's compose files name it. Only used with `PerNodeUser`. |

The full broker URL contains a password, so it is not here. It is built at install time from NexusInfra's `.env`
(`ControlPlane`), or from what you stored (see [security.md](security.md)).

### `ControlPlane`: where NexusInfra's `.env` is

NexusFleet reads the agent's three values (`RABBITMQ_USER`, `RABBITMQ_PASS`, `INTERNAL_API_TOKEN`) from NexusInfra's
own `.env`, on every install, so nobody types or stores them (K23). `Start-NexusFleetSetup` asks for the place once and
saves it in your user folder. Values passed to `Install-NexusNode`, or stored with `Set-NexusAgentSecret`, win over
the `.env`: that is how you set a value by hand.

| Key | Default | Rule | Meaning |
|---|---|---|---|
| `EnvFile` | `''` | `''` or a path | The `.env` of the NexusInfra installation (in the folder where its installer put the stack). `''`: not used. |
| `Host` | `''` | `''`, a host name or IP | `''`: the file is on this computer (also with `sudo -n cat` on Linux or macOS when only root may read it, as on the control plane). Otherwise the control plane, read over ssh with `cat` (or `sudo -n cat` when the user may not read it). |
| `User` | `''` | `''` or a Linux user name | The SSH user on the control plane (needed when `Host` is set). |
| `Port` | `22` | 1-65535 | The SSH port of the control plane. |
| `KeyFile` | `''` | `''` or a path | The SSH key for the control plane; `''` = ssh's default key. |

The values are never written to your settings, a log or a command line: only where the file is.

With `Broker.PerNodeUser` (K45), `Host`, `User`, `Port` and `KeyFile` are also where NexusFleet runs `rabbitmqctl` to
make and delete the nodes' broker users: then `Host` and `User` are required (also when NexusFleet runs on the control
plane itself: use its own address), and `EnvFile` may stay `''`.

### `Ssh`: the connection to the hosts

| Key | Default | Rule | Meaning |
|---|---|---|---|
| `ConnectTimeoutSeconds` | `10` | 1-300 | How long ssh waits for a host to answer. |
| `KnownHostsFile` | `''` | a path, or empty | Your own known_hosts file; empty means ssh's default (`~/.ssh/known_hosts`). |
| `ServerAliveIntervalSeconds` | `15` | 0-300 | Every this many seconds without traffic, ssh checks that the host is still there. A host that freezes while a command runs then fails after `ServerAliveIntervalSeconds` × `ServerAliveCountMax` seconds (one minute by default) instead of keeping the run waiting. `0` turns it off. |
| `ServerAliveCountMax` | `4` | 1-100 | How many of those checks in a row may go unanswered. |

### `Preflight`: `Test-NexusHost`

| Key | Default | Rule | Meaning |
|---|---|---|---|
| `MinDiskFreeMB` | `2048` | 0-1000000 | A host with less free space on `/` fails the DiskSpace check. |
| `SupportedOs` | `@('ubuntu')` | list of OS ids | Accepted values of `ID` in `/etc/os-release`. |
| `ThrottleLimit` | `10` | 1-256 | Hosts checked at the same time. Also the default for `Get-NexusFleetStatus`. |

### `Install`: `Install-NexusNode`

| Key | Default | Rule | Meaning |
|---|---|---|---|
| `ThrottleLimit` | `5` | 1-256 | Hosts installed at the same time. Each one downloads Docker and the agent image, so keep it modest on a slow uplink. |

### `Health`: when a node counts as healthy

| Key | Default | Rule | Meaning |
|---|---|---|---|
| `DegradedAfterSeconds` | `3` | 1-300 | NexusInfra's own threshold: a node without a heartbeat for this long is *degraded*. After a new agent starts, `Install-NexusNode` waits this long first, so the old agent's last heartbeat cannot count. |
| `OfflineAfterSeconds` | `10` | 1-300, more than `DegradedAfterSeconds` | NexusInfra's threshold for *offline*. |
| `VerifyTimeoutSeconds` | `60` | 1-3600 | How long `Install-NexusNode` waits for a new node to become healthy before the step fails and the install is rolled back. |
| `PollIntervalSeconds` | `2` | 1-60 | How often it asks while waiting. |

The two thresholds mirror NexusInfra (v0.4.0) and must match the panel you use.

### `Maintenance`: `Update-NexusNode`

| Key | Default | Rule | Meaning |
|---|---|---|---|
| `Servers` | `'Keep'` | `'Keep'`, `'Stop'` or `'Move'` | What happens to the servers on a node while its agent is upgraded, when `-Servers` is not given. `Keep`: they keep running (recreating the agent does not stop them). `Stop`: stopped before the upgrade and started again after it. `Move`: moved to another node first, where they stay. |
| `MoveTimeoutSeconds` | `1800` | 1-86400 | How long `Update-NexusNode -Servers Move` waits for one server, whose data NexusInfra copies to the other node. After that the run stops; the copy may still be going on. |
| `StopTimeoutSeconds` | `120` | 1-3600 | How long `Update-NexusNode -Servers Stop` waits until NexusInfra reports the stopped servers stopped. It checks every `Health.PollIntervalSeconds`. |

### `Log`: the run logs

| Key | Default | Rule | Meaning |
|---|---|---|---|
| `Directory` | `''` | a folder path, or `''` | The folder that holds one folder per run (`<RunId>/`). `''` means `logs/` in your [user folder](#your-user-folder). A relative path is relative to the folder you run NexusFleet from; an absolute path (`C:/NexusFleet/logs`, `~/nexusfleet/logs`) keeps every run in one place. The folder is created when it does not exist. |
| `KeepRuns` | `50` | 0-10000 | How many run folders to keep, the new run included. Starting a run removes the oldest beyond this number; only folders named like a RunId are touched. `0` keeps every run. A dry run (`-WhatIf`) removes nothing. |

### `Secrets`: where secrets are kept

| Key | Default | Rule | Meaning |
|---|---|---|---|
| `Store` | `'Auto'` | `Auto`, `File` or `SecretManagement` | Where `Connect-NexusInfra` and `Set-NexusAgentSecret` store secrets, and where the cmdlets read them (K20). `Auto`: `File` on Windows, `SecretManagement` on Linux and macOS. `File`: `secrets/<name>.clixml` in your [user folder](#your-user-folder), written with `Export-Clixml`; on Windows that encrypts the SecureString for your Windows account (DPAPI), so no vault or password is needed. With `Auto` a secret stored earlier with SecretManagement is still found (a warning says that the vault may ask for its password); with `File` the vault is never opened. Refused on Linux and macOS (`NexusFleet.SecretFileUnsupported`), where `Export-Clixml` does not encrypt. `SecretManagement`: the default vault of Microsoft.PowerShell.SecretManagement. See [security.md](security.md). |

### `Portainer` and `PortainerAgent`: only for `Platform` Portainer

Read only when `Platform = 'Portainer'` ([connectors.md](connectors.md#portainer), K27). A whole Portainer setup in
your user folder's `config.psd1`:

```powershell
@{
    Platform = 'Portainer'
    Api      = @{ BaseUrl = 'https://portainer.example.com:9443/api'; SecretName = 'NexusFleet-PortainerApiKey' }
    # Your Portainer server's version: the agent must match it.
    PortainerAgent = @{ Image = 'portainer/agent:2.33.6' }
}
```

`Portainer`:

| Key | Default | Rule | Meaning |
|---|---|---|---|
| `ApiKeyHeader` | `'X-API-Key'` | HTTP header name | The header Portainer reads its API key from. |
| `GroupId` | `1` | 1 or more | The environment group a new environment goes into; 1 is Portainer's own "Unassigned". |
| `AgentSecretName` | `'NexusFleet-PortainerAgentSecret'` | secret name | Where `Set-NexusAgentSecret -AgentSecret` stores the `AGENT_SECRET` that the Portainer server and its agents share, and where `Install-NexusNode` reads it. |
| `VerifyTimeoutSeconds` | `60` | 1-3600 | How long `Install-NexusNode` waits until Portainer reports a new environment up. |
| `PollIntervalSeconds` | `2` | 1-60 | How often it asks Portainer to look again in that time. |

`PortainerAgent`: the Portainer agent on each host, as Portainer's own "Add environment" wizard starts it.

| Key | Default | Rule | Meaning |
|---|---|---|---|
| `Image` | `'portainer/agent:lts'` | image name | The agent image. Use the version of your Portainer server. |
| `ContainerName` | `'portainer_agent'` | container name | The agent container's name (also what status and removal look for). |
| `Port` | `9001` | 1-65535 | The port on the host where Portainer calls the agent (`tcp://<address>:<Port>`); inside its container the agent always listens on 9001. |
| `RestartPolicy` | `'always'` | `always` or `unless-stopped` | Without one, a rebooted host leaves the environment down. |
| `DockerSocket` | `'/var/run/docker.sock'` | absolute path | The host's Docker socket, mounted into the agent. |
| `VolumesPath` | `'/var/lib/docker/volumes'` | absolute path | Where the host's Docker keeps its volumes; mounted on `/var/lib/docker/volumes` in the agent (which expects it there). |
| `EnvFile` | `'/etc/portainer/agent.env'` | absolute path | On the host: the agent's environment with the `AGENT_SECRET`, mode 600. |
| `SecretEnvName` | `'AGENT_SECRET'` | variable name | The variable the agent reads its secret from. |

### `Servers`: `Get-NexusServer` and `Invoke-NexusFleetAction`

| Key | Default | Rule | Meaning |
|---|---|---|---|
| `PageSize` | `200` | 1-200 | How many servers `Get-NexusServer` asks NexusInfra per request. It reads every page, so this only changes the number of requests. NexusInfra gives at most 200 per page. |
| `BulkMaxIds` | `100` | 1-100 | How many servers `Invoke-NexusFleetAction` sends per request. NexusInfra refuses more than 100; a larger group is sent in batches of this size. |

### `Backup`: the backup cmdlets

NexusInfra makes the backups, keeps a retention policy per server and removes what it no longer keeps (K30–K32 in
[ontwerpkeuzes.md](ontwerpkeuzes.md)). These keys are the policy the fleet should have, and the time-out of one backup.

| Key | Default | Rule | Meaning |
|---|---|---|---|
| `KeepLast` | `0` | 0-1000 | `Test-NexusBackupRetention` and `Set-NexusBackupRetention`: keep at most this many backups per server. `0` = no limit. NexusInfra takes at most 1000. |
| `KeepDays` | `0` | 0-3650 | Keep no backup older than this many days (the newest backup is always kept). `0` = no limit. With both `0`, `Test-NexusBackupRetention` checks each server against its own policy, and `Set-NexusBackupRetention` needs `-KeepLast` or `-KeepDays`. |
| `TimeoutSeconds` | `300` | 1-300 | How long `Backup-NexusFleet` waits for one backup. NexusInfra answers only when the node has written the tar, so a large server needs longer than `Api.TimeoutSeconds`. After a time-out the node may still finish the backup. |
