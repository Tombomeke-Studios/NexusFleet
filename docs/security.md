# Security

NexusFleet logs in to your machines with sudo rights and handles three secrets. This page says what it does with
them, and what it deliberately does not do.

## The secrets

| Secret | What it is | Where NexusFleet keeps it |
|---|---|---|
| API token (`nxi_...`) | NexusInfra token of a platform administrator, with the scopes `write` and `admin` | The secret store (`Api.SecretName`, see below) or the `-Token` parameter |
| Broker URL | `amqp://user:password@host:5672`, so it contains the broker's password | Nowhere by default: built on every run from NexusInfra's own `.env` (`ControlPlane`, K23). A value set by hand: the secret store (`Agent.SecretNames.RabbitMqUrl`) or `-RabbitMqUrl`. Checked before any host is touched |
| `INTERNAL_API_TOKEN` | NexusInfra's shared token between the orchestrator and the agents | Nowhere by default: read on every run from NexusInfra's `.env`. A value set by hand: the secret store (`Agent.SecretNames.InternalApiToken`) or `-InternalApiToken` |
| Login and sudo password of a fresh host | Only to prepare a freshly installed machine once (K24): the password of its user | Nowhere: typed (or `-Password`), handed to ssh through a small `SSH_ASKPASS` program that prints an environment variable set only while that one ssh runs, and to `sudo -S` over stdin. Never on a command line, in a log or on disk |
| Link token | Only for a host with `reach: outbound`: the credential of that one node's agent link | Nowhere: minted with `POST /nodes/<id>/link-token` while the agent is (re)created, sent over stdin into the env file, and never kept. NexusInfra stores only its hash; a new install rotates it |

### Reading NexusInfra's `.env` (K23)

The agent's values already live in one place, NexusInfra's `.env` on the control plane. NexusFleet reads them there on
every install instead of keeping copies: on this computer with `Get-Content`, or over ssh with `cat` (and `sudo -n cat`
when the SSH user may not read the file). The file's text comes back as the output of that command: no secret is put
on a command line, and the values become SecureStrings at once and are redacted from every log like the others.
Only the place of the file (`ControlPlane`) is saved in your user folder. Reading it needs SSH access to the control
plane; whoever has that can read the `.env` anyway, so this gives NexusFleet nothing a person with that access does not
already have.

### The secret store

Only two internal functions know where a stored secret lives: `Get-NexusStoredToken` and `Save-NexusStoredToken`.
`Secrets.Store` in the config ([configuration.md](configuration.md#secrets-where-secrets-are-kept)) decides. The
default is `Auto` (K20, decided on 2026-12-10):

| System | `Auto` means | Why |
|---|---|---|
| Windows | a file per secret in your user folder, `secrets/<name>.clixml`, written with `Export-Clixml` | `Export-Clixml` encrypts a SecureString with DPAPI: only your Windows account on this computer can decrypt it. No extra module, no vault password. A copy of the file on another computer or account cannot be read |
| Linux, macOS | SecretManagement, in its default vault | On these systems `Export-Clixml` does **not** encrypt a SecureString: the file would hold the secret as plain hex. NexusFleet never stores a secret there silently. Without SecretManagement, `Save-NexusStoredToken` refuses (`NexusFleet.SecretManagementMissing`) and you pass the secrets as parameters, or `Connect-NexusInfra` asks the token again in the next session |

On Windows a secret stored earlier with SecretManagement is still found when there is no file. `Secrets.Store =
'SecretManagement'` uses a vault on Windows too; `'File'` on Linux or macOS is refused
(`NexusFleet.SecretFileUnsupported`). The choice and the options it was weighed against: K20 in
[ontwerpkeuzes.md](ontwerpkeuzes.md) (Dutch).

To set up a vault on Linux or macOS:

```powershell
Install-Module Microsoft.PowerShell.SecretManagement, Microsoft.PowerShell.SecretStore -Scope CurrentUser
Register-SecretVault -Name NexusFleet -ModuleName Microsoft.PowerShell.SecretStore -DefaultVault
```

Rules the code follows (and tests):

- **Always a `SecureString`** in parameters and in memory. The plain text exists only at the moment it is sent, and
  the bytes sent to ssh are cleared right after.
- **Never on a command line.** A secret on the command line of ssh or of `docker run` would show in the process list
  of the admin machine or the host. NexusFleet sends secrets over the **stdin** of ssh, one line each. On the host,
  bash reads them and writes `/etc/nexusinfra/agent.env`: folder mode 700, file mode 600, owner root. The agent gets
  them with `docker run --env-file`.
- **Never in a log.** Every run knows its secrets (`Initialize-NexusRunContext -Secret`), and `Write-NexusLog`
  replaces them with `***` (and any `nxi_...` token with `nxi_***`) before a line is written. The broker password is
  registered on its own too, because an error can show it without the rest of the URL, and the longest secret is
  replaced first, so a secret inside another one never leaves part of it behind. A test checks every log file of an
  install run for the test secrets. A log line that cannot be written gives a warning; it never fails the run.
- **Never in the repository.** Your config (`config/*.local.*`) and inventory (`config/inventory.json`) are
  git-ignored, and so are the lab keys (`lab/**/.keys/`). Being ignored is not secret storage, though: the secrets
  themselves belong in the secret store.
- **Never read back.** The check of the agent step reads only `NODE_ID` and `AGENT_URL` from the container on the
  host. The secrets never leave the host. That is also why a changed secret needs `Install-NexusNode -Force`.

What remains visible: root on a host can read the env file, and anyone allowed to run `docker inspect` there sees the
agent's environment. That is inherent to how the NexusInfra agent takes its configuration.

## The API token over HTTP

`Invoke-RestMethod` refuses to send a bearer token over `http://`. NexusFleet allows it only to this machine
(`localhost`, `127.0.0.1`, `::1`), where nothing leaves the machine. For any other `http://` address you must set
`Api.AllowUnencryptedHttp = $true` in your local config, and `Connect-NexusInfra` then warns once for the whole session
(the cmdlets after it do not repeat it on every request). Without that setting
the request is refused before anything is sent (`NexusApi.UnencryptedNotAllowed`). Use `https://` for a panel on
another machine.

The token needs `write` and `admin`. Create a separate token for NexusFleet in the panel, so it can be revoked without
touching anything else.

## SSH

- **Keys only.** ssh runs with `BatchMode=yes`, so it never asks for a password and never waits for input. The one
  exception is preparing a freshly installed machine (K24): one login with the user's password, which puts NexusFleet's
  key on it. After that, the machine is reached with the key only.
- **Host keys:** `StrictHostKeyChecking=accept-new`. A host seen for the first time is trusted and remembered. A
  **changed** host key is refused, which is what protects against a machine that pretends to be your host. Never use
  `no`.
- **Jump hosts** ([deployment.md](deployment.md#a-jump-host)): the jump host only forwards one TCP connection. The
  login, the host key check and every secret on stdin go end to end to the host, encrypted, so the jump host never
  sees them. The jump's own ssh gets the same rules (BatchMode, accept-new). A host behind a jump host has its key in
  `known_hosts` under `<address>:<port>@<jump host>:<port>`, so a second network that reuses the same private address
  cannot pass as the first.
- **No VPN** is needed or set up: SSH from NexusFleet, the broker and the agent link from the nodes.
- **Input is validated** before it reaches ssh. Host names, addresses and user names have strict patterns (a host
  name starting with `-` would become an ssh option), and every value put into a remote command goes through
  `ConvertTo-NexusShellArgument`, which single-quotes it for bash.
- The host user needs `sudo` without a password: NexusFleet installs packages and runs Docker. Preparing a fresh
  machine gives that right to the user you log in with (`/etc/sudoers.d/nexusfleet-<user>`, checked with `visudo`),
  as a cloud VM's `ubuntu` or `azureuser` has it. That user then is as powerful as root: protect its key. On a machine
  that also has other uses, a dedicated user (for example `fleet`) with an SSH key only is safer.

## The network

- The agent speaks **plain HTTP** on port 9100. Its `/health` route is open; everything else needs the
  `INTERNAL_API_TOKEN`. Allow port 9100 only from the orchestrator's address.
- A host with **`reach: outbound`** publishes no port at all: its agent connects to the gateway itself, over
  `wss://` (TLS), with a link token for that node only. One node's token cannot open another node's link. A `ws://`
  link (no TLS) is refused unless `Api.AllowUnencryptedHttp` is set, which is for a lab
  ([agent-link.md](agent-link.md)).
- **Docker-published ports bypass `ufw`**, because Docker writes its own iptables rules. Do not rely on `ufw` alone to
  close 9100: turn on the agent proxy (below), or restrict it at the network level.
- The broker must not use NexusInfra's default `guest/guest` credentials on any network the hosts share.

### The agent proxy

The "secured connection" extra (K33 in [ontwerpkeuzes.md](ontwerpkeuzes.md), Dutch). Off by default; turn it on in your
config:

```powershell
@{ Agent = @{ Proxy = @{ Enabled = $true; AllowFrom = @('192.168.1.10') } } }
```

For every `reach: direct` host the next `Install-NexusNode` (or `Sync-NexusFleet`) then:
- publishes the agent's port on `127.0.0.1` only (`-p 127.0.0.1:9100:9100`), so nothing outside the host reaches it;
- runs Caddy (`Agent.Proxy.Image`, a pinned version) on the host's own network, on `Agent.Proxy.Port` (9101). A
  connection from an address in `Agent.Proxy.AllowFrom` goes through to the agent; every other connection is closed at
  once, without an answer, `/health` included. Caddy's admin API and automatic HTTPS are off;
- gives the node the agent URL `http://<address>:9101`, and checks (step AgentReachable) that NexusInfra still reaches
  the agent through the proxy. A failure there rolls everything back, the proxy that ran before included.

`AllowFrom` is the address the orchestrator connects **from**, as the node sees it: on the same LAN the control plane's
address; behind NAT its public (or gateway) address. NexusFleet does not guess it. Because Caddy runs on the host
network and not behind a Docker-published port, `ufw` on the host applies to port 9101 as well.

What it does not do (yet):
- **No TLS** between the orchestrator and the proxy: the `INTERNAL_API_TOKEN` still crosses the network readable, only
  to and from the allowlisted address. The orchestrator accepts an `https://` agent URL but checks the certificate
  against Node's public CAs, so a certificate NexusFleet makes would need the orchestrator to trust NexusFleet's CA
  (K34). For a node outside your own network, use `reach: outbound`: its agent link is `wss://`.
- **Docker before version 28** could let a machine on the same network segment reach a port published on `127.0.0.1`
  (by sending packets for `127.0.0.1` to the host's MAC address). Check `docker version` on your hosts.
- A host with an explicit `agentUrl` in the inventory keeps it: put the proxy's port in it.

### The broker

- **TLS:** `Broker.Tls = $true` makes NexusFleet build the broker URL as `amqps://` (K35), on `Broker.Port`. The agent
  (amqplib) then checks the broker's certificate against Node's public CAs. That needs a broker with a TLS listener;
  the broker of NexusInfra's bundle has none (it would need a `fleet-support:` change: a `rabbitmq.conf` with
  `listeners.ssl`, certificates, and `5671` published), so this is off by default.
- **A user per node:** see below (K45). Off by default: then every agent uses the broker user of NexusInfra's `.env`.

### A broker user per node

With `Broker.PerNodeUser = $true` (K45), every node gets a RabbitMQ user of its own, `nexusfleet-<node>`:

- **Made on the control plane.** NexusFleet logs in over ssh with the `ControlPlane` settings and runs `rabbitmqctl` in
  the broker container (`Broker.ContainerName`), as that user or with `sudo -n docker`. Nothing new is published: the
  Management API stays closed, as NexusInfra's bundle has it.
- **A random password per node** (48 hex characters). It goes to `rabbitmqctl add_user` on stdin, never on a command
  line, and to the agent's env file (mode 600) on stdin. NexusFleet keeps no copy: the broker is the source of truth,
  and a second run asks the broker (`list_users`, `list_user_permissions`) and reads which user the agent's env file
  names.
- **Only the rights an agent needs** on `/`: configure and write on its own queue `nexusinfra.node-agent.<node>` and
  on the shared `finvault.events`, `finvault.events.dlx` and `finvault.events.dlq`; read on its own queue and the two
  exchanges. A node cannot read or delete another node's queue. These are the same rules NexusInfra documents in its
  `docs/security.md` ("What an agent needs from the broker", NexusInfra #605).
- **Revoked at once.** `Remove-NexusNode` deletes the user after deregistering the node and before removing the agent
  (also with `-IgnoreUnreachableHost`, for a machine that is gone). RabbitMQ closes the user's connections, and the old
  password is refused from then on.
- **What it needs:** ssh to the control plane as a user that is in the group `docker` there or may use `sudo` without
  a password. That is more than reading the `.env` (K23): such a user is root on the control plane in practice.
  `Test-NexusHost` checks it (`BrokerUsers`, with a `Fix:`).

What it does **not** do yet:
- The agent still declares the shared exchanges, so it keeps configure rights on them: a node that is taken over could
  delete `finvault.events` (NexusInfra #603). What it gains: its access can be revoked alone.
- **Commands are broadcast.** Every agent's queue is bound to `infra.server.*`, and an agent drops the commands for other
  nodes by their `nodeId` (NexusInfra #604). So a node still *sees* every command in its own queue; it cannot act on
  another node, but it learns what is sent.
- The routing keys a node publishes are not limited yet (RabbitMQ topic permissions): a node can still publish a
  heartbeat or report in another node's name. NexusInfra #605 documents the topic rules (`set_topic_permissions` on
  `finvault.events`); they are not verified on a real broker yet, so NexusFleet does not set them (#298).
- **The `INTERNAL_API_TOKEN` is still shared** by every agent: a node that is taken over can call every other agent with
  it, and removing one node does not revoke it. NexusInfra #602 (merged 2026-12-17, on NexusInfra `dev`, not released)
  adds a per-node agent token (`POST /nodes/:id/agent-token`, `AGENT_TOKEN`); NexusFleet does not use it yet (#299).

## The pipeline

The build and the release are protected too (details in [testing.md](testing.md)):
- Every GitHub Action is pinned to a full commit SHA, so a moved tag cannot change what runs. Dependabot keeps the
  SHAs current, and a quality test fails on an action that is not pinned.
- gitleaks scans the commits of every pull request, and the whole history on `dev`, `main` and every week, for
  anything shaped like a secret.
- Every workflow starts with read-only permissions; a job gets more only for what it does.
- A release carries `SHA256SUMS` and a build provenance attestation. Check a download with
  `gh attestation verify NexusFleet-<version>.zip --repo Tombomeke-Studios/NexusFleet`.
- OpenSSF Scorecard rates these practices weekly: see the badge in the README.
