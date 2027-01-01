# Security

NexusFleet logs in to your machines with sudo rights and handles three secrets. This page says what it does with
them, and what it deliberately does not do.

## The secrets

| Secret | What it is | Where NexusFleet keeps it |
|---|---|---|
| API token (`nxi_...`) | NexusInfra token of a platform administrator, with the scopes `write` and `admin` | The secret store (`Api.SecretName`, see below) or the `-Token` parameter |
| Broker URL | `amqp://user:password@host:5672`, so it contains the broker's password | Nowhere by default: built on every run from NexusInfra's own `.env` (`ControlPlane`, K23). A value set by hand: the secret store (`Agent.SecretNames.RabbitMqUrl`) or `-RabbitMqUrl`. Checked before any host is touched |
| `INTERNAL_API_TOKEN` | NexusInfra's shared token between the orchestrator and the agents that have no [token of their own](#a-token-per-node) | Nowhere by default: read on every run from NexusInfra's `.env`. A value set by hand: the secret store (`Agent.SecretNames.InternalApiToken`) or `-InternalApiToken` |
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

On Windows with `Auto`, a secret stored earlier with SecretManagement is still found when there is no file. NexusFleet
warns first, because the vault may ask for its password; `'File'` leaves the vault alone. `Secrets.Store =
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

### A self-signed certificate (K40)

Over `https://` NexusFleet checks the server's certificate, like every `Invoke-RestMethod` call. Portainer serves its
own self-signed certificate on port 9443 at first, which fails that check. `Api.SkipCertificateCheck = $true` turns
the check off for the platform's API, and `Connect-NexusFleet` then warns once for the whole session: without the
check, NexusFleet cannot tell the server from another one that pretends to be it, and would hand that one the API key.
Off by default, and never needed for NexusInfra behind a real certificate. Better: give the server a certificate this
computer trusts (Portainer's `--sslcert`/`--sslkey`, or a proxy with a public certificate in front of it).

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

**A node is protected without any setting** (K54). For a `direct` host NexusFleet closes the agent's port, puts Caddy in
front of it, lets only your NexusInfra server in, and encrypts that traffic when NexusInfra supports it. What it cannot do
by itself, `Install-NexusNode` says as a warning with a `Fix:`.

| Route | Who reaches the agent | NexusInfra's calls to it encrypted |
|---|---|---|
| `outbound`, panel on `https://` | nobody: no port is open | yes |
| `direct`, NexusInfra with `agent-ca` (its `dev`, not in a release yet) | only the NexusInfra server | yes, by itself |
| `direct`, NexusInfra 0.4 | only the NexusInfra server | after [one step on that server](#tls-to-the-agent-proxy), which the guided setup offers |
| `direct`, with `Agent.Proxy.Enabled = $false` | everyone who can reach the machine | no |

Whatever the route, every agent also connects to the broker; [TLS to the broker](#tls-to-the-broker) encrypts that.

- The agent speaks **plain HTTP** on port 9100. Its `/health` route is open; everything else needs the
  `INTERNAL_API_TOKEN`. That is why only the proxy on the same machine reaches it. In a cloud firewall, open port **9101**
  for the NexusInfra server, never 9100.
- A host with **`reach: outbound`** publishes no port at all: its agent connects to the gateway itself, over
  `wss://` (TLS), with a link token for that node only. One node's token cannot open another node's link. A `ws://`
  link (no TLS) is refused unless `Api.AllowUnencryptedHttp` is set, which is for a lab
  ([agent-link.md](agent-link.md)).
- **Docker-published ports bypass `ufw`**, because Docker writes its own iptables rules. Do not rely on `ufw` alone to
  close 9100 when you turn the agent proxy off.
- The broker must not use NexusInfra's default `guest/guest` credentials on any network the hosts share.

### The agent proxy

The "secured connection" extra (K33 in [ontwerpkeuzes.md](ontwerpkeuzes.md), Dutch). On by default since K54. For every
`reach: direct` host, `Install-NexusNode` (or `Sync-NexusFleet`, for a node from before):
- publishes the agent's port on `127.0.0.1` only (`-p 127.0.0.1:9100:9100`), so nothing outside the host reaches it;
- runs Caddy (`Agent.Proxy.Image`, a pinned version) on the host's own network, on `Agent.Proxy.Port` (9101). A
  connection from an address in `Agent.Proxy.AllowFrom` goes through to the agent; every other connection is closed at
  once, without an answer, `/health` included. Caddy's admin API and automatic HTTPS are off;
- gives the node the agent URL `http://<address>:9101`, and checks (step AgentReachable) that NexusInfra still reaches
  the agent through the proxy. A failure there rolls everything back, the proxy that ran before included.

`AllowFrom` is the address the orchestrator connects **from**, as the node sees it: on the same LAN the control plane's
address; behind NAT its public (or gateway) address. Left empty, NexusFleet fills in every IP address of the NexusInfra
server it knows (`ControlPlane.Host` and `Broker.Host`). When NexusInfra comes from another address, the last step fails,
everything is undone, and the error names the address that was refused, ready to put in your config:

```powershell
@{ Agent = @{ Proxy = @{ AllowFrom = @('10.8.0.1') } } }
```

For that, Caddy logs the connections it refuses (at most 1 MB, without the headers, so never a token). Because Caddy runs
on the host network and not behind a Docker-published port, `ufw` on the host applies to port 9101 as well.

What it does not do on its own:
- **TLS** between the orchestrator and the proxy with NexusInfra 0.4: see
  [TLS to the agent proxy](#tls-to-the-agent-proxy). Without it the `INTERNAL_API_TOKEN` crosses the network readable,
  only to and from the allowlisted address. For a node outside your own network, `reach: outbound` is the other way:
  its agent link is `wss://`.
- **Docker before version 28** could let a machine on the same network segment reach a port published on `127.0.0.1`
  (by sending packets for `127.0.0.1` to the host's MAC address). Check `docker version` on your hosts.
- An `agentUrl` in the inventory on the agent's own port (9100) is moved to the proxy's port. One on any other port is
  yours (port forwarding) and stays: let it end at port 9101 of the machine. With your own https proxy in front of the
  agent, set `Agent.Proxy.Enabled = $false`.

### TLS to the agent proxy

K34 and K43 in [ontwerpkeuzes.md](ontwerpkeuzes.md) (Dutch). With `Agent.Proxy.Tls.Enabled` the agent proxy speaks
**https only**, so the `INTERNAL_API_TOKEN` in every request of the orchestrator is encrypted on the network. It needs
the proxy (`Agent.Proxy.Enabled`).

**With a NexusInfra that lists `agent-ca` it is on by itself** (`'Auto'`, K54; NexusInfra #608, on its `dev` branch, not in a
release yet). The step AgentAuthority gives NexusInfra the certificate of the NexusFleet CA through its API, for that one
node: no file, no restart. NexusInfra then accepts only a certificate of that CA for that node, and the CA counts for
nothing else. The rest of this section, from "The orchestrator must trust the CA first", is only for NexusInfra 0.4.

**How it works.**
- NexusFleet has **one CA** of its own, made the first time it is needed in `<user folder>/tls`
  ([configuration.md](configuration.md#your-user-folder)): an ECDSA P-256 key, valid for 10 years, that may only
  sign certificates. It is made with .NET, the same on Windows, Linux and macOS (no openssl).
- **Its private key never leaves that folder.** Windows: `nexusfleet-ca.key.clixml`, encrypted with DPAPI (only your
  Windows account on this computer can read it). Linux and macOS: `nexusfleet-ca.key`, mode `600` in a folder with mode
  `700`, like an SSH key; NexusFleet refuses to use it when other users may read it (`NexusFleet.CaKeyUnprotected`).
  **Back up that folder**: a new CA means giving the orchestrator a new file and a new certificate to every node.
- Every node gets **its own certificate and key** (ECDSA P-256, `Agent.Proxy.Tls.ValidDays`, 365 by default), for the
  address of its agentUrl as subject alternative name (an IP address or a DNS name), only for a server. Both go to the
  host over the stdin of ssh, never on a command line or in a log, into `Agent.Proxy.Tls.CertificateFile` and `KeyFile`
  (mode `600`, owned by root), and Caddy serves them with `tls <cert> <key>`.
- A host's default agentUrl becomes `https://<address>:<Agent.Proxy.Port>`. An inventory entry with an `http://`
  agentUrl is refused (`NexusFleet.AgentUrlNotHttps`): remove it or write `https://`.
- The step AgentProxy reads the certificate on the host back and checks it as the orchestrator does: signed by this
  CA, for that address, and valid for at least `Agent.Proxy.Tls.RenewDays` (30) more days. Otherwise it makes a new one.
  So a second run changes nothing, and **`Sync-NexusFleet` renews certificates**: it reports one that is about to expire
  as drift and repairs it. Running `Sync-NexusFleet` once a month (a scheduled task) is enough.
- Turning TLS off again gives the proxy plain `http` back and removes the certificate and key from the host.

**The easy way:** `Start-NexusFleetSetup` offers this for a direct machine, and can
[do it on the server itself](#letting-nexusfleet-do-it-on-the-server-k55). `Export-NexusFleetCertificate -ServerFolder` writes the same files without the setup. By hand:

**The orchestrator must trust the CA first.** NexusInfra's orchestrator calls the agents with Node's `fetch` (checked
in NexusInfra's `services/orchestrator/src/api.ts`: `agentFetch` uses the global `fetch` with Node's default trust; no
own dispatcher, no `rejectUnauthorized`). Node trusts an extra CA only through the environment variable
`NODE_EXTRA_CA_CERTS`, read when the process starts. NexusInfra's bundles do not set it, but Docker Compose reads a
`docker-compose.override.yml` next to `docker-compose.yml` by itself, so you add it there. This works with every
released NexusInfra and changes nothing of NexusInfra itself. Do this **before** the first installation with TLS, or the
step AgentReachable fails ("NexusInfra cannot reach the agent") and the installation is rolled back.

1. On the computer that runs NexusFleet, write the CA's certificate (the public part only; the CA is made the first
   time):

   ```powershell
   Export-NexusFleetCertificate -Path ./nexusfleet-ca.pem
   ```

2. Copy it to the NexusInfra server, into the folder of the bundle: the one with `docker-compose.yml` and `.env`
   (`community/` or `hosted/` where you unpacked NexusInfra):

   ```bash
   scp ./nexusfleet-ca.pem admin@panel.example.com:~/nexusinfra/community/
   ```

3. In that folder, create `docker-compose.override.yml`. The service is called `orchestrator` in both bundles:

   ```yaml
   # NexusFleet: the orchestrator trusts the NexusFleet CA, for TLS to the agent proxies (docs/security.md).
   services:
     orchestrator:
       environment:
         - NODE_EXTRA_CA_CERTS=/etc/nexusfleet/nexusfleet-ca.pem
       volumes:
         - ./nexusfleet-ca.pem:/etc/nexusfleet/nexusfleet-ca.pem:ro
   ```

   Compose adds this to the service: the bundle's own environment and volumes stay.

4. **If `.env` has a line `COMPOSE_FILE=...`** (NexusInfra's installer writes one on a machine with an NVIDIA GPU),
   Compose reads only the files named there. Add the override at the end of that line:
   `COMPOSE_FILE=docker-compose.yml:docker-compose.gpu.yml:docker-compose.override.yml`.

5. Recreate the orchestrator, so Node starts with the variable, and check it:

   ```bash
   docker compose up -d orchestrator
   docker compose exec orchestrator printenv NODE_EXTRA_CA_CERTS
   docker compose logs orchestrator | grep -i 'extra certs'   # nothing: Node read the file
   ```

   Node only warns ("Ignoring extra certs from ...") when it cannot read the file; it then trusts only the public CAs.

6. Turn TLS on in your NexusFleet config and install (or `Sync-NexusFleet`) as usual:

   ```powershell
   @{ Agent = @{ Proxy = @{ Enabled = $true; AllowFrom = @('192.168.1.10'); Tls = @{ Enabled = $true } } } }
   ```

   Every node is then reached on `https://<address>:9101`, and AgentReachable proves that NexusInfra trusts its
   certificate.

The node lab does exactly this (`lab/node-lab/docker-compose.yml`), and CI's integration test
(`tests/public/Install-NexusNode.Tls.Integration.Tests.ps1`) checks it against NexusInfra 0.4.0, 0.4.1 and `dev`.

**Two routes, by NexusInfra version.**

| NexusInfra | How the orchestrator gets the CA |
|---|---|
| Every released version (0.4.0, 0.4.1) | The `docker-compose.override.yml` of steps 3 and 4 above. |
| The next release after 0.4.1 (on NexusInfra `dev` since PR #584, a `fleet-support:` change) | No override file. The bundles already pass `NODE_EXTRA_CA_CERTS` to the orchestrator and mount the bundle's `certs/` folder read-only at `/certs` (another folder with `EXTRA_CA_CERTS_DIR`). Put `nexusfleet-ca.pem` in `certs/`, add `NODE_EXTRA_CA_CERTS=/certs/nexusfleet-ca.pem` to `.env`, and recreate the orchestrator (`docker compose up -d orchestrator`). |

Both routes cover the orchestrator's calls to the agent (`agentFetch`) and the terminal (`ws`/`wss`). Do not use both
at once: with the override file on the newer version, the two settings name different paths and the last one read wins.

**The cost of either route.** Node adds the NexusFleet CA to the CAs it trusts for **every** name, not only for the
nodes: whoever has the CA's key could make a certificate the orchestrator accepts for any address it calls. That is why
the key never leaves your user folder (K43), and why you guard the `tls` folder like your SSH keys.

**What it does not do.** The orchestrator does not check whether a node certificate was revoked (a NexusFleet CA
publishes no revocation list): a node you remove keeps a valid certificate until it expires, which is why it is valid
for a year and not longer. Anyone who has the CA's key can make a certificate for any node: guard the `tls` folder like
your SSH keys.

### The broker

- **TLS:** see [TLS to the broker](#tls-to-the-broker) (K53). Off by default, because the broker needs a certificate first.
- **A user per node:** see below (K45). Off by default: then every agent uses the broker user of NexusInfra's `.env`.

### TLS to the broker

Every agent keeps a connection to the broker: its password, the commands and the heartbeats go over it. With
`Broker.Tls = $true` (K53) that connection is encrypted, and the agent checks that it talks to the real broker.

**The easy way:** `Start-NexusFleetSetup` offers it, and can
[do it on the server itself](#letting-nexusfleet-do-it-on-the-server-k55). By hand:

1. Write the files for the NexusInfra server. The certificate is only valid for `Broker.Host`, or for `-BrokerHost`:

   ```powershell
   Export-NexusFleetCertificate -ServerFolder ./for-nexusinfra
   ```

2. Copy `nexusfleet-ca.pem`, `docker-compose.override.yml` and the folder `broker-tls` next to NexusInfra's
   `docker-compose.yml`. Is there a `docker-compose.override.yml` already? Add the lines to it.
3. On that server, in that folder. The broker restarts; the servers of your users keep running, and the agents connect
   again by themselves:

   ```bash
   chmod 700 broker-tls && chmod 644 broker-tls/* && docker compose up -d
   ```

4. Let port **5671** through the firewall, for the nodes only.
5. Turn it on and install, or run `Sync-NexusFleet`. Every agent starts again once:

   ```powershell
   @{ Broker = @{ Tls = $true; Port = 5671 } }
   ```

6. When every node is moved, set `BROKER_BIND=127.0.0.1` in NexusInfra's `.env` and run `docker compose up -d`. That closes
   the plain port to the outside; NexusInfra's own services do not use it from there.

This is a Compose override, so it works with every released NexusInfra and changes nothing in NexusInfra itself. The same
file also makes the orchestrator trust the CA, for [TLS to the agent proxy](#tls-to-the-agent-proxy).

Good to know:
- **The private key** of the broker is in `broker-tls`. Its files are readable (`644`) because the broker runs as its own
  user in the container; the folder (`700`) keeps other users out. Delete the folder on your own computer after copying.
- **The certificate is valid for five years** and does not renew itself: NexusFleet does not manage that server. Do steps
  1 to 3 again before then, and also when the broker's address changes.
- **A stored or given `amqp://` URL** becomes `amqps://` on `Broker.Port`, so you do not store it again.
- A broker with a public certificate works too: skip steps 1 to 3.

### Letting NexusFleet do it on the server (K55)

The setup offers steps 1 to 3 when it already reads NexusInfra's `.env` on that server over ssh (`ControlPlane` in the
config). It asks first, because the broker and the panel are gone for about a minute; the game servers keep running.

- **It only touches its own files:** `nexusfleet-ca.pem`, `docker-compose.override.yml` and `broker-tls/`, next to the
  `.env`. It starts only `rabbitmq` and `orchestrator` again, and never downloads another version.
- **It changes nothing when the server is not as expected:** no `docker-compose.yml` there, NexusInfra not started from that
  folder, a `docker-compose.override.yml` that is not NexusFleet's, or a `COMPOSE_FILE` in the `.env` that leaves it out.
- **It puts everything back** when compose refuses or the broker does not listen on 5671 within 90 seconds.
- The user needs docker there, or sudo without a password. The private key goes over stdin, and is deleted from your
  computer when it worked.

On a no or an error the setup shows the commands to do it by hand. The firewall (step 4) stays yours.

### A broker user per node

With `Broker.PerNodeUser = $true` (K45), every node gets a RabbitMQ user of its own, `nexusfleet-<node>`:

- **Made on the control plane.** NexusFleet logs in over ssh with the `ControlPlane` settings and runs `rabbitmqctl` in
  the broker container (`Broker.ContainerName`), as that user or with `sudo -n docker`. Nothing new is published: the
  Management API stays closed, as NexusInfra's bundle has it.
- **A random password per node** (48 hex characters). It goes only to the agent's env file (mode 600), on stdin. The
  broker gets the salted hash RabbitMQ itself stores (`rabbit_password_hashing_sha256`), made by NexusFleet and given
  with `rabbitmqctl import_definitions`: the password never reaches the control plane. (`add_user` with the password on
  stdin waited for its input until the time-out in the lab's broker, so it is not used.) NexusFleet keeps no copy: the
  broker is the source of truth,
  and a second run asks the broker (`list_users`, `list_user_permissions`) and reads which user the agent's env file
  names.
- **Only the rights an agent needs** (K51), with a NexusInfra that names `node-routing` in `GET /config` (its `dev`
  branch, #603 and #604; not in a release yet). There every queue and routing key carries the node's name, so a node can
  - declare only its own queue `nexusinfra.node-commands.<node>`: it cannot delete anything the fleet shares;
  - publish only heartbeats, statistics and reports that end in its own name (RabbitMQ topic permissions);
  - listen only for commands that end in its own name.

  NexusFleet then also sets `REPORT_KEYS=node` on the agent, and deletes the queue the agent used before. The same rules
  are in NexusInfra's `docs/security.md`, where its CI runs an agent with exactly these rights.
- **Revoked at once.** `Remove-NexusNode` deletes the user after deregistering the node and before removing the agent
  (also with `-IgnoreUnreachableHost`, for a machine that is gone). RabbitMQ closes the user's connections, and the old
  password is refused from then on.
- **What it needs:** ssh to the control plane as a user that is in the group `docker` there or may use `sudo` without
  a password. That is more than reading the `.env` (K23): such a user is root on the control plane in practice.
  `Test-NexusHost` checks it (`BrokerUsers`, with a `Fix:`).

**With NexusInfra 0.4** (no `node-routing`) the rights are wider, because the agent declares the shared exchanges itself
and every command goes to every node: a node that is taken over can delete `finvault.events`, sees the commands for other
nodes, and can publish in their name. What a broker user per node gives you there is that its access can be revoked alone.
After an upgrade of NexusInfra, run `Install-NexusNode` again: it narrows the rights and restarts the agent.

## A token per node

NexusInfra proves to an agent that it may give orders with a token. With one shared `INTERNAL_API_TOKEN`, whoever takes
over one node can call every other agent it can reach. So every node gets a token of its own (K50), as soon as NexusInfra
supports it (NexusInfra #602, on its `dev` branch, not in a release yet):

- **On by default** (`Agent.PerNodeToken`), and detected per run: a NexusInfra that names no `agentToken` in `GET /nodes`
  (0.4) keeps using the shared token.
- **NexusInfra makes the token** (`POST /nodes/<id>/agent-token`) and shows it once. NexusFleet sends it over stdin into the
  agent's env file (mode `600`) and keeps no copy. The shared token is then not on the host at all.
- **Revoked with the node:** NexusInfra forgets the token when `Remove-NexusNode` deletes the node.
- **It needs `SECRETS_KEY`** in NexusInfra's `.env` (its installer makes one): the token is stored sealed with it. Without it
  the installation stops and says so, instead of quietly using the shared token.
- **A new token:** a token that works is kept, also with `-Force`; one NexusInfra cannot use is replaced by
  `Install-NexusNode -Force`. Between the new token and the restarted agent (while the image is pulled), NexusInfra cannot
  give that agent orders for a moment; its servers keep running.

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
