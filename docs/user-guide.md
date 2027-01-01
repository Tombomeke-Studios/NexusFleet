# User guide

This guide takes you from a fresh admin machine to a fleet of healthy NexusInfra nodes. For a first node with the
guided setup, [getting started](getting-started.md) is shorter. Each cmdlet's full
reference is in its help: `Get-Help <cmdlet> -Full`, and the overview is in `Get-Help about_NexusFleet`.

- [What NexusFleet does](#what-nexusfleet-does)
- [Before you start](#before-you-start)
- [Install the module](#install-the-module)
- [Show-NexusFleet](#show-nexusfleet): everything from a menu in the terminal
- [Start-NexusFleetSetup](#start-nexusfleetsetup): the guided setup
- [Connect-NexusInfra](#connect-nexusinfra)
- [Connect-NexusFleet](#connect-nexusfleet)
- [Import-NexusInventory](#import-nexusinventory)
- [Test-NexusHost](#test-nexushost)
- [Install-NexusNode](#install-nexusnode)
- [Get-NexusFleetStatus](#get-nexusfleetstatus)
- [Export-NexusFleetStatus](#export-nexusfleetstatus)
- [Export-NexusFleetCertificate](#export-nexusfleetcertificate): TLS to the agent proxy
- [Logs](#logs)
- [Results are objects](#results-are-objects)

Related: [configuration](configuration.md) · [inventory format](inventory.md) · [security](security.md) ·
[troubleshooting](troubleshooting.md)

## What NexusFleet does

A machine becomes a [NexusInfra](https://github.com/Tombomeke-Studios/NexusInfra) node when the NexusInfra node agent
runs on it. The agent sends heartbeats to NexusInfra's broker, and NexusInfra then shows the node as *healthy* and
places servers on it. By hand that means, per machine: install Docker, start the agent container with four
environment variables and five options (three of which fail silently when forgotten), register the node, and check
that it becomes healthy.

NexusFleet does that for a list of machines at once:

```text
inventory.json ─► Import-NexusInventory ─► Test-NexusHost ─► Install-NexusNode ─► Get-NexusFleetStatus
                  (read and check)         (ready?)          (Docker, register,     (NexusInfra + host)
                                                              agent, healthy)
```

- **Idempotent:** every step checks first whether it is still needed. Run it twice, and the second run changes
  nothing.
- **Rollback:** when a step fails on a host, what that run changed on the host is undone.
- **Parallel:** hosts are handled at the same time. One failing host never stops the others.
- **A result per host:** every cmdlet returns objects you can filter, sort and export.
- **Dry run:** `-WhatIf` shows what would happen and changes nothing.

## Before you start

**On your admin machine** (Windows, Linux or macOS):

- PowerShell 7.6 or later (`pwsh`).
- The OpenSSH client (`ssh`), with a key the hosts accept.
- To store secrets: **nothing on Windows**: NexusFleet keeps them in a file in your user folder that only your
  Windows account can decrypt (`Secrets.Store = 'Auto'`, K20). On Linux and macOS: SecretManagement and a vault.
  Without one, pass the secrets on every run, or let the cmdlets ask for them.

  ```powershell
  # Linux and macOS only:
  Install-Module Microsoft.PowerShell.SecretManagement, Microsoft.PowerShell.SecretStore -Scope CurrentUser
  Register-SecretVault -Name NexusFleet -ModuleName Microsoft.PowerShell.SecretStore -DefaultVault
  ```

**A NexusInfra control plane** (v0.4.0 or later; v0.4.1 or later for a host with `reach: outbound`) that the hosts can reach:

- The **broker** (RabbitMQ, port 5672) must be reachable **from the hosts**. NexusInfra's bundles publish it on
  `127.0.0.1` only. NexusInfra's installer asks for the address to publish it on (`BROKER_BIND` in `.env`): the
  control plane's own address, which a router may forward to from the internet.
  The broker needs a user of its own (`RABBITMQ_USER`/`RABBITMQ_PASS`; NexusInfra's installer generates them),
  because RabbitMQ refuses `guest` from another machine. Before these NexusInfra changes, publish the port by hand.
- The **orchestrator** must reach each host's agent proxy on port 9101 (it calls the agent to deploy; `Install-NexusNode`
  checks this). For hosts on other networks, see [the demo guide](../lab/demo/README.md#over-the-internet-without-a-vpn).
  A host behind NAT, which the orchestrator can never call, gets `"reach": "outbound"` in the inventory: its agent
  then connects to the control plane itself and needs no open port. That needs a NexusInfra with the agent link
  ([agent-link.md](agent-link.md)). Which combination fits your network (your PC or the NexusInfra server; the same
  LAN, another datacenter, Azure): [deployment.md](deployment.md).
- You need its `INTERNAL_API_TOKEN` (from its `.env`) and the broker URL `amqp://user:password@host:5672`.
- An **API token** of a platform administrator, with the scopes `write` and `admin`.

**Each host:**

- Ubuntu (tested on 24.04), with at least 2 GB free on `/`, and internet access for `apt` and `ghcr.io`. Docker is
  installed by NexusFleet when it is missing.
- A user that logs in with an SSH key and may use `sudo` without a password. A cloud VM has one from the start
  (`azureuser` on Azure, `ubuntu` on AWS). A freshly installed Ubuntu does not, but you do not have to change it by
  hand: `Add-NexusNode` and the guided setup prepare it with that user's password (see
  [a freshly installed machine](#a-freshly-installed-machine)). For an inventory and `Install-NexusNode`, the user
  must be ready; by hand, as root:

  ```bash
  echo 'tom ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/tom && chmod 440 /etc/sudoers.d/tom
  install -d -m 700 -o tom -g tom /home/tom/.ssh
  echo '<your public key>' >> /home/tom/.ssh/authorized_keys
  chown tom:tom /home/tom/.ssh/authorized_keys && chmod 600 /home/tom/.ssh/authorized_keys
  ```

## Install the module

From a release ([GitHub releases](https://github.com/Tombomeke-Studios/NexusFleet/releases)): unzip
`NexusFleet-<version>.zip` into a folder in `$env:PSModulePath`, or anywhere, and import it by path:

```powershell
Import-Module ./NexusFleet/NexusFleet.psd1
Get-Command -Module NexusFleet
```

From the repository: `Import-Module ./NexusFleet.psd1`.

Then tell NexusFleet where things are, in `config/nexusinfra.local.psd1` next to the module's own config:

```powershell
@{
    Api    = @{ BaseUrl = 'https://panel.example.com' }
    Broker = @{ Host = '10.0.0.2' }            # the broker as the hosts reach it
}
```

Every value is described in [configuration.md](configuration.md).

## Show-NexusFleet

NexusFleet as a menu, for when you do not want to remember the cmdlets:

```powershell
Show-NexusFleet                                                # the machines you added before
Import-NexusInventory -Path ./inventory.json | Show-NexusFleet # the machines of your own file
```

| Key | Does |
|---|---|
| Up, Down, PageUp, PageDown, Home, End | move |
| the start of a name | jump to it |
| Space, Ctrl+A | mark one, mark all or none (in the lists of machines and servers) |
| Enter | choose; in a list the marked items, or else the current one |
| F5 | read the list of machines or servers again |
| Esc | back; on the start menu: close |

- **Machines:** the status of every node, problems in words. Details, check (`Test-NexusHost`), repair
  (`Sync-NexusFleet`), update (`Update-NexusNode`), remove (`Remove-NexusNode`), and the log: what
  NexusFleet last did on that machine. A node that is not in your inventory
  can only be looked at.
- **Servers:** start, stop, restart (`Invoke-NexusFleetAction`), and on NexusInfra make and list backups
  and check how long they are kept.
- **Add machines:** the [guided setup](#start-nexusfleetsetup), only for NexusInfra.
- **Add from a file:** every machine of an inventory file at once (`Add-NexusNode -Path`), on any platform.
- **Connect:** the address and the token. When they were stored before, it connects by itself.

Every action shows the PowerShell command that does the same, so you can copy it into a script. An action that changes
something first shows its plan and asks; the default is no. The lists do not refresh by themselves: they are read when you
open them, after a change, and with F5.

### Live progress

While machines are handled in parallel, a terminal shows where each one is, in the menu and with every cmdlet:

```text
NexusFleet install  2 of 4 done, 1 failed  0:47
[##########################--------------] 65%

  node-web01  [####################]   0:41  done
  node-web02  [############--------]   0:47  4/6 VerifyHealthy
  node-web03  [xxxxxxxxxxxxxxxxxxxx]   0:12  FAILED  Docker: ...
  node-web04  [--------------------]         waiting
```

A bar shows finished steps, not an estimate, so it stands still during a long step such as downloading an image; the time
goes on. In a script or in CI it is PowerShell's own progress.

It needs a person at a terminal; elsewhere it stops with `NexusFleet.NoScreen`. Set the environment variable `NO_COLOR` to
turn the colours off.

## Start-NexusFleetSetup

The easiest start: one command that asks everything it needs, one question at a time, and checks every answer at once.

```powershell
Start-NexusFleetSetup
```

It goes through six steps and only calls the cmdlets below, so the result is exactly what they would do:

1. **What this computer needs:** PowerShell 7.6 or later and an ssh client. For what is missing, it says how to
   install it, and stops.
2. **Your panel:** its address and an API token (typed hidden). `Connect-NexusInfra` checks them at once and
   remembers the address. A wrong token or address can be typed again. An `http://` address of another machine is
   only accepted when you say it is a lab on a network you trust.
3. **The agent's secrets:** the broker user and password and `INTERNAL_API_TOKEN` from NexusInfra's `.env`. The
   broker URL is built and checked for you (no `<` `>` of an example).
4. **The machines, one by one:** address, SSH user, port, key file, node name, location, and whether the panel can
   reach the agent (`direct`) or the agent connects out (`outbound`, behind NAT or a cloud firewall). Each answer is
   checked with the rules of an inventory. Then `Test-NexusHost` checks the machine; for every failed check you see
   its `Fix:` sentence, fix it, and choose `retry`, or `skip` the machine.
   The agent of a `direct` machine is always behind [Caddy](security.md#the-agent-proxy), so only the NexusInfra server
   reaches it. The setup also asks, with `yes` as the default (K52):
   - *Encrypt that traffic?* This turns on [TLS to the broker](security.md#tls-to-the-broker), and for a `direct` machine
     with NexusInfra 0.4 also [TLS to the agent](security.md#tls-to-the-agent-proxy) (a newer one does that by itself). That needs a few
     files on the NexusInfra server. NexusFleet [puts them there itself](security.md#letting-nexusfleet-do-it-on-the-server-k55)
     after your `yes`, when it reaches that server over ssh. Otherwise it writes them to `for-nexusinfra` in your user
     folder and shows the commands to run. With `later` the machine
     is installed without encryption for now.

   The choice is saved and counts for every node. A server that does not trust the
   certificate yet fails at AgentReachable, and the machine is put back as it was.
5. **The plan:** what `Install-NexusNode -WhatIf` would do per machine. Nothing changes before you answer `yes`.
6. **Install:** `Install-NexusNode`, then the status (`Get-NexusFleetStatus`). It offers to save the machines in
   `inventory.json` of your [user folder](configuration.md#your-user-folder), so next time
   `Get-NexusFleetStatus` shows them without the wizard.

Secrets are only stored when this computer can already store them (SecretManagement with a vault, see
[security.md](security.md)) and you say yes; otherwise they are used for this run only and asked again next time. The
wizard never installs a module or creates a vault.

A choice such as `yes`/`no` is a small menu: move with the arrow keys or type the word, and press Enter. When you are
already connected, it offers to keep that connection.

The wizard is the interactive path: it needs a person at the keyboard, and `Ctrl+C` stops it at any question. For
scripts, use the cmdlets below with parameters; they never ask anything when every parameter is given.

## Connect-NexusInfra

Connects to the panel and checks, before anything else, that the token may manage nodes. It checks that the account
is `admin` or `owner`, and that the token has the `admin` scope.

The first time, give the panel's address. Connect-NexusInfra asks for the API token itself (hidden: never type it as
the prompt of `Read-Host`), and after a successful connection it remembers the address in your
[user folder](configuration.md#your-user-folder) and stores the token (with SecretManagement, when it and a vault
are there; otherwise the next session asks again):

```powershell
Connect-NexusInfra -BaseUrl https://panel.example.com
```

```text
API token for https://panel.example.com: ********

Platform     : NexusInfra
BaseUrl      : https://panel.example.com
User         : admin@example.com
PlatformRole : owner
TokenSaved   : True
Remembered   : True
RunId        : 20261205T073500Z-1a2b3c
```

In a later session, `Connect-NexusInfra` alone is enough. The connection lasts for the PowerShell session.

- A lab panel without TLS on a trusted network: `Connect-NexusInfra -BaseUrl http://192.168.0.117:9400
  -AllowUnencryptedHttp` (remembered too; one warning per session).
- In a script, pass the token: `Connect-NexusInfra -Token $token`; `-Save` stores a given token as well.
- A `config/nexusinfra.local.psd1` that sets `Api.BaseUrl` wins over the remembered address; Connect-NexusInfra warns
  when that happens.

## Set-NexusAgentSecret

Not needed when NexusFleet reads NexusInfra's `.env` itself (`ControlPlane`, see
[Install-NexusNode](#install-nexusnode)): use it to set the values by hand, which then win over the `.env`.

Stores the two secrets every node agent needs: the broker URL (`RABBITMQ_URL`) and NexusInfra's `INTERNAL_API_TOKEN`.
You never put the URL together yourself: it asks the broker user (`RABBITMQ_USER` in the control plane's `.env`,
default `nexusinfra`), the broker password (`RABBITMQ_PASS`) and the token, the secrets hidden, and builds
`amqp://<user>:<password>@<Broker.Host>:<Broker.Port>` with the user and password URL-encoded.

```powershell
Set-NexusAgentSecret
```

```text
BrokerHost BrokerPort BrokerUser Store            Saved
---------- ---------- ---------- -----            -----
10.0.0.2         5672 nexusinfra SecretManagement  True
```

With all three parameters it asks nothing (for scripts):

```powershell
Set-NexusAgentSecret -BrokerUser nexusinfra -BrokerPassword $brokerPassword -InternalApiToken $internalToken
```

For Portainer (`Platform = 'Portainer'`) the agent has one secret instead, the `AGENT_SECRET` of the Portainer server;
it asks nothing:

```powershell
Set-NexusAgentSecret -AgentSecret (Read-Host -AsSecureString -Prompt 'AGENT_SECRET of the Portainer server')
```

Where the secrets go depends on `Secrets.Store` ([configuration.md](configuration.md#secrets-where-secrets-are-kept)):
by default SecretManagement (a vault); with `File` on Windows a file in your user folder that only your Windows account
can decrypt.
`Install-NexusNode` reads them from there. The broker URL is checked before any host is touched: no `<` or `>` of an
example, a user and a password, `amqp://` or `amqps://` (`NexusFleet.BrokerUrlInvalid` otherwise).

## Connect-NexusFleet

The general form of `Connect-NexusInfra`, for any platform NexusFleet has a connector for
([connectors.md](connectors.md)). `Connect-NexusInfra` is exactly `Connect-NexusFleet -Platform NexusInfra`.

```powershell
Connect-NexusFleet -Platform NexusInfra -BaseUrl https://panel.example.com
```

The platform's own check of the token runs (for NexusInfra the one above), and the connection remembers the
platform. `-Platform` must be the platform the config chooses (the key `Platform`), because every cmdlet after it
uses that platform's connector: another one stops with `NexusFleet.PlatformMismatch`. Without `-Platform`, the
config's platform is used. It asks for the token, remembers the address and takes `-AllowUnencryptedHttp` exactly
like `Connect-NexusInfra` above.

### Portainer

NexusFleet can also turn hosts into **agent environments of Portainer CE** ([connectors.md](connectors.md#portainer)).
Set the platform and the Portainer address (with `/api`) in your user folder's `config.psd1`
([configuration.md](configuration.md#portainer-and-portaineragent-only-for-platform-portainer)):

```powershell
@{
    Platform = 'Portainer'
    Api      = @{ BaseUrl = 'https://portainer.example.com:9443/api'; SecretName = 'NexusFleet-PortainerApiKey' }
}
```

Then the same cmdlets work for Portainer:

```powershell
Connect-NexusFleet -Platform Portainer -Save                  # the API key of a Portainer administrator (My account > Access tokens)
Set-NexusAgentSecret -AgentSecret (Read-Host -AsSecureString)  # the AGENT_SECRET the Portainer server runs with
Import-NexusInventory | Install-NexusNode -WhatIf              # the plan: Docker, PortainerAgent, RegisterEnvironment, VerifyEnvironmentUp
Import-NexusInventory | Install-NexusNode
Get-NexusFleetStatus                                           # healthy = Portainer reports the environment up
Get-NexusServer -Node node-web01                               # the containers of that environment
```

The Portainer server must run with that same `AGENT_SECRET` (`-e AGENT_SECRET=...`), and reach every host on port 9001.
`Update-NexusNode` upgrades the Portainer agents one host at a time too (set `PortainerAgent.Image` first), without a
drain: Portainer has no maintenance mode, and the other containers keep running while the agent is recreated (K39).
A host with `reach: outbound` fails the preflight (Portainer's Edge agent is not supported). For a host that Portainer
reaches on another address than you do (a port forward, NAT), put that address in the inventory's `agentUrl`, e.g.
`https://203.0.113.7:19001` (K38). A Portainer with its own self-signed certificate (port 9443) needs
`Api.SkipCertificateCheck = $true` (K40, see [security.md](security.md)). `Add-NexusNode`, `Install-NexusNode` and
`Sync-NexusFleet` take the agent's secret as `-AgentSecret`.

## Many machines at once

A hundred machines are added the same way as one. Put their addresses in a text file, one per line:

```text
# the classroom
192.168.10.11
192.168.10.12
...
```

```powershell
Connect-NexusInfra
Get-Content ./machines.txt | Add-NexusNode -User tom -ThrottleLimit 20
```

- **Fresh machines** (only a password): `Add-NexusNode` checks every machine first, asks the password once, and
  prepares the ones that need it one after the other (a few seconds each). Give `-Password` to ask nothing at all.
- **The installation** then runs `-ThrottleLimit` machines at a time (default `Install.ThrottleLimit`, 5). Each one
  downloads Docker and the agent image, so the network of the machines sets how high that can usefully go.
- **Every machine gets its own result**; one that fails stops none of the others. Run the same line again
  afterwards: the machines that are already nodes change nothing, the others are tried again.

Machines that differ in user, port, key or name: an [inventory](inventory.md) file, where only the address and the
user are needed (the name defaults to `node-<address>`, the location to `default`):

```json
{
  "defaults": { "user": "tom", "location": "classroom" },
  "hosts": [
    { "address": "192.168.10.11" },
    { "address": "192.168.10.12", "port": 2222 },
    { "address": "vps.example.com", "user": "ubuntu", "keyFile": "~/.ssh/vps.pem", "name": "node-vps" }
  ]
}
```

```powershell
Add-NexusNode -Path ./classroom.json -ThrottleLimit 20
```

`Add-NexusNode -Path` prepares fresh hosts first; `Import-NexusInventory -Path ./classroom.json | Install-NexusNode`
does the same installation for hosts that are ready already, and never asks anything.

## Add-NexusNode

Turns one or a few machines into nodes without an inventory file: the address, the SSH user and the key are enough.
It builds the same hosts as `Import-NexusInventory` and runs `Install-NexusNode` on them, so the preflight, the steps,
the rollback and the results are exactly the same.

```powershell
Add-NexusNode -Address 20.31.4.5 -User azureuser -KeyFile ~/.ssh/azure.pem
```

```text
Host            Success Changed PlanOnly Step Error
----            ------- ------- -------- ---- -----
node-20-31-4-5     True    True    False
```

- The node is named `node-<address>`; give `-Name` for one machine to choose it, and `-Location` for what NexusInfra
  shows. `-Address 20.31.4.5, 20.31.4.6` adds several at once.
- `-WhatIf` shows the plan and changes nothing.
- A machine with only a private address (another datacenter, an Azure VM without a public IP): add
  `-JumpHost azureuser@bastion.example.com`, and `-Reach outbound`. See [deployment.md](deployment.md#a-jump-host).
- Many machines at once: pipe the addresses in, one per line of a text file (empty lines and `#` comments are
  skipped), or give an inventory with `-Path`. See [many machines at once](#many-machines-at-once).
- A machine that became a node is recorded in `inventory.json` in your [user folder](configuration.md#your-user-folder),
  so `Get-NexusFleetStatus`, `Test-NexusHost` and `Sync-NexusFleet` use it when you give them no hosts, and
  `Import-NexusInventory` without `-Path` returns it:

  ```powershell
  Get-NexusFleetStatus
  Sync-NexusFleet -WhatIf
  Import-NexusInventory | Remove-NexusNode -WhatIf   # removing always takes the hosts explicitly
  ```

### A freshly installed machine

Install Ubuntu (Server or Desktop) with OpenSSH on, and add it right away with the user you made during the
installation:

```powershell
Add-NexusNode -Address 192.168.0.50 -User tom
```

```text
node-192-168-0-50 is not prepared for NexusFleet yet (it does not know the key yet). Prepare it now with the password of tom (yes/no) [yes]:
Password of tom on 192.168.0.50: ********
```

Add-NexusNode first asks each machine, in one quick ssh call, whether it is ready (`sudo -n true` with the key). A
machine that refuses the key, or where `sudo` asks for a password, is prepared once with that user's password
(K24 in [ontwerpkeuzes.md](ontwerpkeuzes.md)):

- NexusFleet's key goes into `~/.ssh/authorized_keys`. Without `-KeyFile` that is NexusFleet's own key,
  `ssh/nexusfleet_ed25519` in your [user folder](configuration.md#your-user-folder), made the first time.
- `/etc/sudoers.d/nexusfleet-<user>` lets the user use `sudo` without a password, after `visudo` checked the rule.
  Logged in as root on an image without `sudo`, `sudo` is installed.

Then the installation runs as usual, with the key, and the host is recorded with that key. The password is asked once
per call, is never stored, logged or put on a command line, and is never needed again for that machine.

- `-Password` (a SecureString) prepares without asking; `-SudoPassword` when sudo's password differs.
- Where nobody can answer (a script, CI, the panel's runner without a password), Add-NexusNode does not ask: the
  preflight then fails on `SshAuth` or `Sudo`, with a `Fix:`.
- With `-WhatIf` it only says which machines it would prepare.
- The machine must allow password logins (`PasswordAuthentication yes`, the default on Ubuntu Server), and this
  computer needs OpenSSH 8.4 or newer.

## Import-NexusInventory

Reads the list of hosts, checks every field, and reports every problem at once. The format is in
[inventory.md](inventory.md).

```powershell
$hosts = Import-NexusInventory -Path ./config/inventory.json
$hosts | Format-Table Name, Address, Port, User, Location
```

## Test-NexusHost

Checks every host in parallel, and changes nothing: Reachable, SshAuth, OS, Sudo, DiskSpace, Docker (a warning only)
and Broker (from the host itself).

```powershell
$hosts | Test-NexusHost | Format-Table Host, Success, Step, Error
Test-NexusHost      # no hosts given: the ones recorded in your user folder
```

```text
Host        Success Step      Error
----        ------- ----      -----
node-home01    True
node-home02   False Sudo      fleet cannot use sudo without a password (needed to install Docker and the agent)
node-vps01    False Reachable cannot reach 203.0.113.10:2222 over ssh: ... Connection timed out
```

`($hosts | Test-NexusHost)[0].Checks` shows every check of a host. Fix what fails, then check again.

## Install-NexusNode

For Portainer the agent's one secret is the `AGENT_SECRET`: `-AgentSecret`, else the one
[`Set-NexusAgentSecret -AgentSecret`](#set-nexusagentsecret) stored ([Portainer](#portainer)).

The agent needs two secrets, built from three values in NexusInfra's `.env`. Install-NexusNode finds them itself, in
this order: the parameters `-RabbitMqUrl` and `-InternalApiToken`; else what [`Set-NexusAgentSecret`](#set-nexusagentsecret)
stored (a value set by hand); else NexusInfra's own `.env`, read on every run when `ControlPlane.EnvFile` says where it
is ([configuration.md](configuration.md#controlplane-where-nexusinfras-env-is)). `Start-NexusFleetSetup` sets that
place for you; by hand, in your user folder's `config.psd1`:

```powershell
@{ ControlPlane = @{ EnvFile = '/home/admin/nexusinfra/community/.env'; Host = 'panel.example.com'; User = 'admin' } }
```

First the plan, then the installation:

```powershell
$hosts | Install-NexusNode -WhatIf | ForEach-Object { $_.Host; $_.Steps | Format-Table Step, Outcome }
$hosts | Install-NexusNode | Format-Table Host, Success, Changed, Step, Error
```

Per host:

| Step | Checks first | Then |
|---|---|---|
| Preflight | the checks of `Test-NexusHost` | a host that is not ready is not touched |
| Docker | is Docker there and running? | installs `docker.io` and starts it |
| RegisterNode | is the node in NexusInfra, with the same name, location and agentUrl? | `POST /nodes` |
| BrokerUser | only with `Broker.PerNodeUser` (K45): does the broker have `nexusfleet-<node>` with exactly the agent's rights, and does the agent use it? | creates the user (random password; the broker gets only its hash) or gives it the right rights, over ssh on the control plane ([security.md](security.md#a-broker-user-per-node)) |
| AgentAuthority | with TLS, when NexusInfra supports it (K54): does NexusInfra trust the certificates of this NexusFleet for this node? | gives it the public certificate of the CA through its API |
| AgentToken | when NexusInfra supports it (K50): do NexusInfra and the agent have a token for this node alone? | NexusInfra makes one; `Agent.PerNodeToken` off: back to the shared token ([security.md](security.md#a-token-per-node)) |
| AgentContainer | does the agent run with every setting, including the restart policy, the port and the backups volume? | writes the env file (secrets over stdin, mode 600) and (re)creates the container |
| AgentProxy | with `Agent.Proxy.Enabled`: does Caddy run in front of the agent, with the current allowlist? Off: is there no proxy? | starts the proxy (the agent is published on `127.0.0.1` only, [security.md](security.md#the-agent-proxy)); off: removes a proxy that still runs |
| VerifyHealthy | does NexusInfra report the node healthy? | waits until it does, or until `Health.VerifyTimeoutSeconds` |
| AgentReachable | can NexusInfra call the agent (`GET /nodes/<id>/disk`)? | nothing to change: checks once more, and fails with what to look at |

Each step reports one of these outcomes:
- `AlreadyDone`: nothing was needed.
- `Applied`: the step changed the host.
- `WouldApply`: the step would change the host (`-WhatIf`).
- `Failed`: the step failed.
- `NotRun`: the step was not reached because an earlier step failed.

When a step fails, the steps this run applied are rolled back in reverse order, and `Rollback` says `Done` per step.
Anything that was there before the run is left alone, or put back as it was: an agent that ran before (replaced with
`-Force`, by `Update-NexusNode` or by `Sync-NexusFleet`) runs again, and a node record gets its old labels back. Until
the new agent is healthy the old one waits, stopped, as `nexusinfra-node-agent-previous`; it is removed when the
installation succeeds.

Run it again: every host reports `Changed = False`. After changing the broker password or the `INTERNAL_API_TOKEN`,
run it with `-Force` to recreate the agents with the new secrets.

## Get-NexusFleetStatus

What NexusInfra says about every node, merged with what the host itself says over SSH:

```powershell
$hosts | Get-NexusFleetStatus | Format-Table Name, Ok, Health, LastHeartbeat, AgentState, Problem
Get-NexusFleetStatus      # no hosts given: the ones recorded in your user folder, then the nodes only the panel knows
```

```text
Name        Ok    Health  LastHeartbeat        AgentState Problem
----        --    ------  -------------        ---------- -------
node-home01 True  healthy 04/11/2026 07:49:54  running
node-home02 False offline 04/11/2026 07:20:11  exited     NexusInfra reports it offline; the agent container is exited
```

- Without an inventory (`Get-NexusFleetStatus` alone), you get NexusInfra's view only.
- Nodes NexusInfra knows but the inventory does not are listed after the inventory.
- `Where-Object { -not $_.Ok }` lists what needs attention.
- An unreachable host, or even an unreachable panel, is reported in the result and never stops the command.

## Export-NexusFleetStatus

```powershell
$hosts | Get-NexusFleetStatus | Export-NexusFleetStatus -Path ./status.csv
Get-NexusFleetStatus | Export-NexusFleetStatus -Path ./status.json
```

JSON holds `generatedAt` and every field of every node. CSV has one row per node. Times are ISO-8601 UTC in both.

## Get-NexusServer

The servers NexusInfra runs, one object per server. NexusInfra answers in pages; `Get-NexusServer` reads them all.

```powershell
Get-NexusServer | Format-Table Name, Status, Node
Get-NexusServer -Node node-home01 -Status running
Get-NexusServer -Name minecraft
```

The filters (`-Node`, `-Status`, `-Name`) are applied by NexusInfra. Nothing is changed.

## Invoke-NexusFleetAction

Starts, stops, restarts or kills a group of servers in one go. The servers come from `Get-NexusServer`:

```powershell
Get-NexusServer -Node node-home01 -Status running | Invoke-NexusFleetAction -Action stop -WhatIf
Get-NexusServer -Node node-home01 -Status running | Invoke-NexusFleetAction -Action stop
```

```text
Id       Name       Action Success PlanOnly Status Error
--       ----       ------ ------- -------- ------ -----
8f2c...  survival   stop      True    False    200
41aa...  creative   stop     False    False    409 server is not running
```

- Every server gets its own result; one that fails does not stop the others.
- NexusInfra takes at most 100 servers per request. A larger group is sent in batches (`Servers.BulkMaxIds`).
- When a whole request fails, the servers of that batch get that error and the next batch is still sent.
- `-WhatIf` sends nothing. `Where-Object { -not $_.Success }` lists what failed.

## Remove-NexusNode

The opposite of `Install-NexusNode`: deregisters the node in NexusInfra and removes the agent from the host.

```powershell
$hosts | Where-Object Name -EQ 'node-home01' | Remove-NexusNode -WhatIf
$hosts | Where-Object Name -EQ 'node-home01' | Remove-NexusNode
```

```text
Host        Success Changed Node    Agent   BrokerUser Error
----        ------- ------- ----    -----   ---------- -----
node-home01    True    True Removed Removed NotUsed
```

- You are asked per host; `-Confirm:$false` removes without asking.
- NexusInfra refuses a node that still hosts a running server. That host is then not touched, and nothing was
  changed. Stop its servers first: `Get-NexusServer -Node node-home01 -Status running | Invoke-NexusFleetAction -Action stop`.
- Only what is there is removed, so a second run changes nothing.
- The agent container and its env file (with the secrets) are removed. Docker and the backups volume stay.
- A machine that is gone: `-IgnoreUnreachableHost` deregisters the node without the host.
- The machine stays in your inventory file. As long as it is there, `Get-NexusFleetStatus` shows it as `not registered`;
  delete its entry when you do not want it back.
- With `Broker.PerNodeUser` (K45) the node's own broker user `nexusfleet-<node>` is deleted right after the node, before
  the agent: `BrokerUser` is then `Removed`, and that node's broker password stops working at once, also for a
  machine that is gone. Without the switch it says `NotUsed`.

### A broker user per node

Turn it on in your config (user folder `config.psd1` or `config/nexusinfra.local.psd1`):

```powershell
@{
    Broker       = @{ PerNodeUser = $true }
    ControlPlane = @{ Host = 'nexus.example.com'; User = 'admin'; KeyFile = '~/.ssh/id_ed25519' }
}
```

`Test-NexusHost` then also checks `BrokerUsers`: that NexusFleet can log in on the control plane and run `docker`
there. `Install-NexusNode` gives each node its user (step `BrokerUser`) and the agent its own broker URL; a second run
changes nothing. A node that already ran with the shared user gets its own user and a new agent container on the next
install. Details and limits: [security.md](security.md#a-broker-user-per-node).

## Sync-NexusFleet

Nodes drift: someone edits a label in the panel, an agent container is recreated by hand, a node disappears.
`Sync-NexusFleet` compares every host with the inventory and the config, reports the differences, and repairs them.

```powershell
$hosts | Sync-NexusFleet -WhatIf | Format-Table Host, InSync, Differences
Sync-NexusFleet -WhatIf   # no hosts given: the ones recorded in your user folder
```

```text
Host        InSync Differences
----        ------ -----------
node-home01   True {}
node-home02  False {RegisterNode: location is 'attic', not 'home'}
node-home03  False {AgentContainer: there is no agent container, VerifyHealthy: NexusInfra reports the node offline}
node-old     False {Unmanaged: NexusInfra knows this node, the inventory does not}
```

```powershell
$hosts | Sync-NexusFleet                  # asks per host, showing its differences
$hosts | Sync-NexusFleet -Confirm:$false  # repairs without asking
```

- The comparison is the dry run of the installation: the same checks, nothing changed, no secrets needed.
- The repair is `Install-NexusNode` on the hosts that drifted. It applies only the steps that are not in order.
- A node NexusInfra knows but the inventory does not is reported as `Unmanaged` and never removed. Use
  `Remove-NexusNode` when it should go.
- A host that cannot be compared (unreachable, no sudo) is reported with an `Error`; the others still run.
- A changed agent secret is not visible as drift. Use `Install-NexusNode -Force` after changing one.

## Update-NexusNode

Rolling maintenance: a new agent version on every node, without taking the fleet down. The nodes are done one after
the other, so at most one node is out of the pool, and a bad version stops the run on the first node.

```powershell
$hosts | Update-NexusNode -WhatIf                # the plan per node, nothing changes
$hosts | Update-NexusNode                        # asks per node
$hosts | Update-NexusNode -Confirm:$false        # does every node without asking
$hosts | Update-NexusNode -Servers Stop          # stops each node's servers during its upgrade
$hosts[0] | Update-NexusNode -Servers Move       # moves that node's servers to other nodes first
$hosts | Update-NexusNode -AgentSecret $secret   # Portainer: the AGENT_SECRET, when it is not stored
```

```text
Host        Success Outcome  Detail                                                        Error
----        ------- -------  ------                                                        -----
node-home01    True Upgraded agent upgraded to ghcr.io/tombomeke-studios/nexusinfra/no…
node-home02   False Failed                                                                 the agent upgrade failed: …
node-home03   False NotRun                                                                 not run: node-home02 failed first, …
```

Per node:

1. **Drain**: the node goes into maintenance. NexusInfra places no new servers on it; what runs keeps running.
2. **Servers**: only with `-Servers Stop` (or `Maintenance.Servers = 'Stop'`): its running servers are stopped, and
   it waits until NexusInfra reports them stopped (`Maintenance.StopTimeoutSeconds`). With `-Servers Move` they are
   moved to other nodes instead, one after the other.
3. **Upgrade**: `Install-NexusNode -Force` for that host: the image in `Agent.Image` is pulled, the agent container
   recreated, and the node must be healthy and reachable again.
4. **Undrain**: the node comes out of maintenance; the servers `-Servers Stop` stopped are started again.

- To move to a new agent version, set `Agent.Image` in your config first. With the same image name (`:community`)
  the newest image under that name is pulled.
- The default keeps the servers running: they are containers of their own, and the new agent reports what runs when
  it starts.
- `-Servers Move` stops a server, lets NexusInfra copy its data and backups to another healthy node, and starts it there
  at once. A server is down only while its own data is copied (at most `Maintenance.MoveTimeoutSeconds`). It stays on its
  new node, so in a run over the whole fleet a server can move more than once. The node with the fewest servers is tried
  first, then the next one when it refuses. NexusInfra cannot move a server with databases, on an imported directory or
  in a container group: it is started again where it was, and the run stops there. Portainer cannot move servers.
- Stopped with Ctrl+C, the node goes out of maintenance again, and a warning names the servers that are still stopped.
- A node that is already in maintenance when the run starts is skipped (`Skipped`): someone drained it on purpose.
- The failed node is taken out of maintenance again; after a failed upgrade it is offline, and NexusInfra places
  nothing on a node that is not healthy. Servers stopped for it stay stopped; its result lists them in `Servers`.

## Backups

NexusInfra already backs up servers: a backup is a tar of a server's data directory, written by the node's agent into
its backups volume (`nexusinfra-backups`, which `Install-NexusNode` always mounts), and copied off-site when the node
has an off-site bucket. NexusInfra also keeps a **retention policy** per server (keep the last *n*, none older than
*d* days) and removes what that policy no longer keeps, after every backup and every hour. NexusFleet does not make
or delete backups itself: it starts them across the fleet and gives every server the same policy. Why: K30–K32 in
[ontwerpkeuzes.md](ontwerpkeuzes.md) (Dutch).

The four backup cmdlets take servers from the pipeline (`Get-NexusServer`), or, without input, ask NexusInfra for
them (`-Node`, `-Name`). An empty pipeline means no servers, never "every server". One server that fails always gets
its own result; the others go on.

### Get-NexusBackup

The backups of every server, one object per backup. Nothing is changed.

```powershell
Get-NexusBackup | Format-Table Server, Node, Name, CreatedAt, SizeBytes, Offsite
Get-NexusServer -Name minecraft | Get-NexusBackup
Get-NexusBackup -Node node-home01 | Measure-Object -Property SizeBytes -Sum
```

`Offsite` is `stored` or `failed` for a node with an off-site bucket, and empty for one without. A server whose
backups cannot be read gives an error (`NexusFleet.BackupListFailed`); the others are still listed.

### Backup-NexusFleet

Backs up servers now. Without input: every **running** server (a stopped one cannot be backed up).

```powershell
Backup-NexusFleet -WhatIf                         # which servers, nothing is backed up
Backup-NexusFleet -Node node-home01               # asks per server
Backup-NexusFleet -Confirm:$false | Where-Object { -not $_.Success }
```

```text
Server   Node        Success PlanOnly Backup                             Expired Error
------   ----        ------- -------- ------                             ------- -----
survival node-home01    True    False backup-2026-12-13T10-00-01-123Z          1
creative node-home02   False    False                                          0 NexusInfra API POST … deployment is not running
```

- The servers are backed up one after the other. NexusInfra answers only when the node has written the tar, so each
  backup has its own time-out, `Backup.TimeoutSeconds` (300 s). After a time-out the node may still finish it:
  look with `Get-NexusBackup`.
- `Expired` is how many old backups NexusInfra removed right after, because of that server's policy.
- A backup whose off-site copy failed still counts as made (it is on the node), with a warning.
- For backups on a schedule, use NexusInfra's own schedules (action `backup`) in the panel: NexusFleet is not a
  scheduler.

### Test-NexusBackupRetention

Checks every server against the configured policy, `Backup.KeepLast` and `Backup.KeepDays` (or `-KeepLast`,
`-KeepDays`). Nothing is changed.

```powershell
Test-NexusBackupRetention | Where-Object { -not $_.Ok } | Format-List Server, Policy, Wanted, Expired, Problem
Test-NexusBackupRetention -KeepLast 7 -KeepDays 30
```

A server is not `Ok` when its own policy differs from the configured one, or when it keeps backups beyond the policy
(older than `KeepDays` days, or beyond the newest `KeepLast`; the newest backup is always kept, as in NexusInfra).
Without a configured policy (both `0`) each server is checked against its own: a backup beyond it is one NexusInfra
could not remove yet, for example because its node did not answer.

### Set-NexusBackupRetention

Gives every server that is not `Ok` the configured policy. NexusInfra applies it at once and removes the backups it
no longer keeps, from the node and off-site; `Removed` says how many. This cannot be undone, so it asks per server.

```powershell
Set-NexusBackupRetention -WhatIf                               # how many backups each server would lose
Set-NexusBackupRetention -KeepLast 7 -KeepDays 30 -Confirm:$false
```

- A server that already has the policy and keeps nothing beyond it is left alone: a second run changes nothing.
- Without `-KeepLast`/`-KeepDays` and with both config values `0` there is nothing to set
  (`NexusFleet.BackupRetentionNotSet`).
- NexusInfra can also hold a server's owner to a plan ceiling on backups per server. It does not show that ceiling,
  so such a server may keep fewer backups than its policy says; NexusFleet does not see it.

## Export-NexusFleetCertificate

For TLS between NexusInfra's orchestrator and the agent proxy (`Agent.Proxy.Tls`, K34). Writes the certificate of the
NexusFleet CA, which signs every node's certificate; the CA is made in your user folder the first time.

```powershell
Export-NexusFleetCertificate -Path ./nexusfleet-ca.pem
Export-NexusFleetCertificate -Path ./nexusfleet-ca.pem | Select-Object Thumbprint, NotAfter
```

For everything the NexusInfra server needs at once, also for [TLS to the broker](security.md#tls-to-the-broker) (K53):

```powershell
Export-NexusFleetCertificate -ServerFolder ./for-nexusinfra
```

That folder holds the broker's private key: delete it after copying.

The file of `-Path` holds only the public certificate. Give it to the orchestrator with a `docker-compose.override.yml` next to
NexusInfra's compose file, step by step in [security.md](security.md#tls-to-the-agent-proxy), and only then turn on
`Agent.Proxy.Tls.Enabled`. `Install-NexusNode` and `Sync-NexusFleet` then give every node a certificate, check it on
every run, and renew it 30 days (`Agent.Proxy.Tls.RenewDays`) before it ends.

## Logs

Every run writes to `logs/<RunId>/` in your NexusFleet user folder (`%APPDATA%\NexusFleet` on Windows,
`~/.config/nexusfleet` on Linux and macOS), or under `Log.Directory` when you set that in your config
(see [configuration](configuration.md#log-the-run-logs)): `run.log` for the run, and one file per host. One line per
event, with secrets replaced by `***`:

```text
2026-11-04T07:34:06.512Z INFO    run=20261104T073356Z-c117f1 host=node-lab1 step=AgentContainer applied
2026-11-04T07:34:09.640Z INFO    run=20261104T073356Z-c117f1 host=node-lab1 step=VerifyHealthy applied
```

A dry run is logged too. Add `-Verbose` to see the lines while the cmdlet runs.

**One command, one folder.** Every cmdlet logs its run, also the ones that only read (`Get-NexusServer`,
`Export-NexusFleetStatus`). A command that calls other cmdlets keeps everything in its own folder:
`Add-NexusNode` (preparing machines, the installation, what it recorded), `Update-NexusNode` (every node's
maintenance and reinstallation), `Sync-NexusFleet` (the comparison and the repair) and `Start-NexusFleetSetup` (what
it showed on the screen, never your answers, and every check and installation). So the newest folder in `logs/` is
always the whole story of the last command:

```powershell
$last = Get-ChildItem (Join-Path $env:APPDATA 'NexusFleet/logs') -Directory | Sort-Object Name | Select-Object -Last 1
Get-Content (Join-Path $last.FullName 'run.log')
```

Each cmdlet's help says what it logs (`Get-Help Add-NexusNode -Full`, under NOTES).

## Results are objects

Every cmdlet returns objects, not text. Filter, sort, group and export them like any PowerShell output (their default
view is a table with the columns that matter, so no `Format-Table` is needed; `Format-List *` shows every property):

```powershell
$results = $hosts | Install-NexusNode
$results | Where-Object { -not $_.Success } | Format-List Host, Step, Error
$results | Group-Object Success
($results | Where-Object Host -EQ 'node-home02').Steps
```
