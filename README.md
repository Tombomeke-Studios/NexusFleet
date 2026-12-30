<img src="https://capsule-render.vercel.app/api?type=waving&color=0:1a1a2e,50:16213e,100:0f3460&height=200&section=header&text=NexusFleet&fontSize=60&fontColor=e94560&fontAlignY=38&desc=Turn%20Linux%20hosts%20into%20NexusInfra%20nodes%2C%20as%20a%20fleet&descAlignY=60&descSize=18&descColor=a8b2d8" alt="NexusFleet header banner: turn Linux hosts into NexusInfra nodes, as a fleet" width="100%" />

<div align="center">

[![CI](https://github.com/Tombomeke-Studios/NexusFleet/actions/workflows/ci.yml/badge.svg?branch=dev)](https://github.com/Tombomeke-Studios/NexusFleet/actions/workflows/ci.yml)
[![Integration](https://github.com/Tombomeke-Studios/NexusFleet/actions/workflows/integration.yml/badge.svg?branch=dev)](https://github.com/Tombomeke-Studios/NexusFleet/actions/workflows/integration.yml)
[![Secrets](https://github.com/Tombomeke-Studios/NexusFleet/actions/workflows/secrets.yml/badge.svg?branch=dev)](https://github.com/Tombomeke-Studios/NexusFleet/actions/workflows/secrets.yml)
[![OpenSSF Scorecard](https://api.scorecard.dev/projects/github.com/Tombomeke-Studios/NexusFleet/badge)](https://scorecard.dev/viewer/?uri=github.com/Tombomeke-Studios/NexusFleet)
![PowerShell 7.6+](https://img.shields.io/badge/PowerShell-7.6%2B-5391FE?logo=powershell&logoColor=white)
![Tested with Pester 5](https://img.shields.io/badge/tested%20with-Pester%205-1f6feb)
![Windows | Linux | macOS](https://img.shields.io/badge/runs%20on-Windows%20%7C%20Linux%20%7C%20macOS-0f3460)
![Status: MVP](https://img.shields.io/badge/status-MVP%2C%20phase%204-e94560)

**A PowerShell 7 module that turns fresh Linux machines into healthy [NexusInfra](https://github.com/Tombomeke-Studios/NexusInfra) nodes,
and keeps an eye on them as a fleet.**

**New here? [Getting started](docs/getting-started.md): your first node on an Azure VM, with the guided setup.**
From your PC or from the NexusInfra server, for machines on your LAN, in another datacenter or in Azure, without a VPN:
[deployment.md](docs/deployment.md).

[Getting started](docs/getting-started.md) · [Quick start](#quick-start) · [What it does](#what-it-does) · [User guide](docs/user-guide.md) · [Documentation](#documentation) · [Development](#development)

</div>

---

## Why

Adding a machine to NexusInfra by hand takes four jobs:
- install Docker;
- start the agent container with four environment variables and five options, three of which fail **silently** when
  forgotten;
- register the node;
- check that it sends heartbeats.

That is tedious for one machine, error-prone for ten and unworkable for a hundred.

NexusFleet does it for a whole list of machines with **one command**. The same command can run again at any time:
whatever is already in order is left alone.

```powershell
Import-NexusInventory ./config/inventory.json | Install-NexusNode
```

## What it does

```mermaid
flowchart LR
    con["Connect-NexusInfra<br/><sub>token and rights</sub>"] --> imp["Import-NexusInventory<br/><sub>read and check</sub>"]
    inv[/"inventory.json"/] --> imp
    imp --> test["Test-NexusHost<br/><sub>ready?</sub>"]
    test --> inst["Install-NexusNode<br/><sub>Docker · register · agent · healthy</sub>"]
    inst --> stat["Get-NexusFleetStatus<br/><sub>NexusInfra + the host itself</sub>"]
    stat --> exp[/"status.json / .csv"/]
```

| Feature | What it means |
|---|---|
| **Idempotent** | Every step checks first whether it is still needed. A second run changes nothing. |
| **Rollback** | When a step fails on a host, what that run changed on that host is undone. |
| **Parallel** | Many hosts at the same time. One failing host never stops the others. |
| **Dry run** | `-WhatIf` shows the plan per host and changes nothing. |
| **A result per host** | Objects, not text: filter, sort, group and export them like any PowerShell output. |
| **Secrets stay secret** | Stored encrypted for your account (on Windows with nothing to install, on Linux and macOS with SecretManagement) and sent to a host over stdin, never on a command line. Redacted from every log. |
| **Readable logs** | One line per event, one file per host, for every run, a dry run included. |

### The installation, per host

| Step | Checks first | Then |
|---|---|---|
| **Preflight** | ssh login, Ubuntu, `sudo`, free disk space, Docker, the broker reachable from the host (and for `reach: outbound`, the agent link) | a host that is not ready is left untouched |
| **Docker** | is Docker installed and running? | installs Ubuntu's `docker.io` |
| **RegisterNode** | is the node in NexusInfra, with the same name, location and agent URL? | `POST /nodes` |
| **BrokerUser** | only with `Broker.PerNodeUser`: does the node have its own broker user with only the agent's rights? | creates it with `rabbitmqctl` on the control plane ([security](docs/security.md#a-broker-user-per-node)) |
| **AgentToken** | when NexusInfra supports it: does this node's agent have a token of its own? | NexusInfra makes one, so a node that is taken over opens no other agent ([security](docs/security.md#a-token-per-node)) |
| **AgentAuthority** | with TLS, when NexusInfra supports it: does NexusInfra trust this node's certificate? | gives it the NexusFleet CA through its API, for this node only |
| **AgentContainer** | does the agent run with every setting, including the three that fail silently? | writes `/etc/nexusinfra/agent.env` (mode 600) and starts the agent; for `reach: outbound` with the agent link and no open port |
| **AgentProxy** | on by default: does Caddy run in front of the agent with the current allowlist? | starts it (the agent then listens on `127.0.0.1` only); with `Agent.Proxy.Tls` also a valid certificate of the NexusFleet CA, served over https; off: removes a proxy that still runs ([security](docs/security.md#the-agent-proxy), [TLS](docs/security.md#tls-to-the-agent-proxy)) |
| **VerifyHealthy** | does NexusInfra report the node healthy? | waits until it does, or rolls back |
| **AgentReachable** | can NexusInfra call the agent, not only hear its heartbeats? | fails with what to check, and rolls back |

A host behind NAT (a laptop on Wi-Fi, a home server) gets `"reach": "outbound"` in the inventory: its agent connects
to the control plane itself, so no port has to be opened on it. See [docs/agent-link.md](docs/agent-link.md).

## Quick start

You need PowerShell 7.6+, `ssh`, and a NexusInfra panel (v0.4.0+) with an API token of a platform administrator. A
host needs Ubuntu with SSH on: a freshly installed one is prepared with its user's password by `Add-NexusNode` or the
guided setup ([how](docs/user-guide.md#a-freshly-installed-machine)). A hundred at once:
`Get-Content machines.txt | Add-NexusNode -User tom` ([how](docs/user-guide.md#many-machines-at-once)). All requirements: [user guide](docs/user-guide.md#before-you-start).

```powershell
git clone https://github.com/Tombomeke-Studios/NexusFleet.git
cd NexusFleet
Import-Module ./NexusFleet.psd1
```

**1. Tell NexusFleet where your panel and broker are.** Create `config/nexusinfra.local.psd1` (git-ignored):

```powershell
@{
    Api    = @{ BaseUrl = 'https://panel.example.com' }
    Broker = @{ Host = '10.0.0.2' }      # the broker as the hosts reach it
}
```

**2. Connect, and describe your hosts** in `config/inventory.json`
([format](docs/inventory.md), example in [config/inventory.example.json](config/inventory.example.json)):

```powershell
Connect-NexusInfra -Token (Read-Host -AsSecureString 'API token') -Save
$hosts = Import-NexusInventory ./config/inventory.json
```

**3. Check, plan, install:**

```powershell
$hosts | Test-NexusHost   | Format-Table Host, Success, Step, Error
$hosts | Install-NexusNode -WhatIf
$hosts | Install-NexusNode | Format-Table Host, Success, Changed, Step, Error
```

```text
Host        Success Changed Step      Error
----        ------- ------- ----      -----
node-home01    True    True
node-home02    True    True
node-vps01    False   False Reachable preflight failed, nothing was changed: cannot reach 203.0.113.10:2222 ...
```

**4. See how the fleet is doing:**

```powershell
$hosts | Get-NexusFleetStatus | Format-Table Name, Ok, Health, AgentState, Problem
```

```text
Name        Ok    Health  AgentState Problem
----        --    ------  ---------- -------
node-home01 True  healthy running
node-home02 False offline exited     NexusInfra reports it offline; the agent container is exited
```

The agent's two secrets (`RABBITMQ_URL`, `INTERNAL_API_TOKEN`) are stored once with `Set-NexusAgentSecret` (it asks
for each part and builds the URL), or passed as parameters. The [user guide](docs/user-guide.md) walks through every step.

**Not only NexusInfra.** Everything that belongs to a platform sits behind a connector ([connectors.md](docs/connectors.md)).
With `Platform = 'Portainer'` in the config, the same cmdlets turn hosts into agent environments of
[Portainer CE](https://www.portainer.io/) ([user guide](docs/user-guide.md#portainer)).

## Cmdlets

| Cmdlet | What it does |
|---|---|
| [`Show-NexusFleet`](docs/user-guide.md#show-nexusfleet) | NexusFleet as a menu in the terminal: machines and servers, check, repair, update, remove, with the arrow keys; shows the command behind every action |
| [`Start-NexusFleetSetup`](docs/user-guide.md#start-nexusfleetsetup) | The guided setup: asks one question at a time, checks each answer, explains every failed check, and installs after you saw the plan |
| [`Connect-NexusInfra`](docs/user-guide.md#connect-nexusinfra) | Connects to the panel and checks, before anything else, that the token may manage nodes |
| [`Connect-NexusFleet`](docs/user-guide.md#connect-nexusfleet) | The same for any platform with a connector (`-Platform`); `Connect-NexusInfra` is its short form |
| [`Import-NexusInventory`](docs/user-guide.md#import-nexusinventory) | Reads and checks the list of hosts, and reports every problem at once |
| [`Test-NexusHost`](docs/user-guide.md#test-nexushost) | Checks whether each host is ready, in parallel, without changing anything |
| [`Install-NexusNode`](docs/user-guide.md#install-nexusnode) | Turns hosts into healthy nodes: idempotent, with rollback and `-WhatIf` |
| [`Get-NexusFleetStatus`](docs/user-guide.md#get-nexusfleetstatus) | NexusInfra's view of every node, merged with what ssh sees on the host; without input, your recorded hosts |
| [`Export-NexusFleetStatus`](docs/user-guide.md#export-nexusfleetstatus) | Writes that status to JSON or CSV |
| [`Get-NexusServer`](docs/user-guide.md#get-nexusserver) | Lists the servers NexusInfra runs, by node, status or name |
| [`Invoke-NexusFleetAction`](docs/user-guide.md#invoke-nexusfleetaction) | Starts, stops or restarts a group of servers, with a result per server and `-WhatIf` |
| [`Sync-NexusFleet`](docs/user-guide.md#sync-nexusfleet) | Finds nodes that drifted from the inventory, says what differs, and repairs them |
| [`Update-NexusNode`](docs/user-guide.md#update-nexusnode) | Rolling maintenance: upgrades the agent one node at a time, each in maintenance, and stops at the first failure |
| [`Get-NexusBackup`](docs/user-guide.md#get-nexusbackup) | Lists the backups NexusInfra keeps of every server, with the server and node |
| [`Backup-NexusFleet`](docs/user-guide.md#backup-nexusfleet) | Backs up the running servers across the fleet now, one result per server, with `-WhatIf` |
| [`Test-NexusBackupRetention`](docs/user-guide.md#test-nexusbackupretention) | Checks every server's backup retention policy against the config, and the backups beyond it |
| [`Set-NexusBackupRetention`](docs/user-guide.md#set-nexusbackupretention) | Sets that policy where it differs; NexusInfra then removes the backups it no longer keeps |
| [`Remove-NexusNode`](docs/user-guide.md#remove-nexusnode) | Deregisters nodes and removes the agent from their hosts; a second run changes nothing |
| [`Add-NexusNode`](docs/user-guide.md#add-nexusnode) | Turns one or a few machines into nodes by their address, without an inventory file, and records them |
| [`Export-NexusFleetCertificate`](docs/user-guide.md#export-nexusfleetcertificate) | Writes the NexusFleet CA's certificate, or with `-ServerFolder` every file the NexusInfra server needs for TLS to the agents and the broker |
| [`Set-NexusAgentSecret`](docs/user-guide.md#set-nexusagentsecret) | Asks the broker user, password and `INTERNAL_API_TOKEN`, builds the broker URL and stores the agent's secrets; for Portainer `-AgentSecret` stores its `AGENT_SECRET` |

In the shell: `Get-Help about_NexusFleet` (also `about_NexusFleet_Inventory` and `about_NexusFleet_Troubleshooting`), and `Get-Help <cmdlet> -Full` for every cmdlet.

## Proven

Every pull request runs the whole flow for real in CI. The flow runs against a NexusInfra control plane and two fresh
Ubuntu hosts in Docker, plus one host that cannot be reached. The three criteria of the MVP are checked on every run.
From the demo script ([lab/demo/](lab/demo/README.md)):

```text
Phase                          Seconds
-----                          -------
Preflight (Test-NexusHost)         2.7
Plan (Install-NexusNode -WhatIf)   2.6
Install (Install-NexusNode)       14.9
Second run (Install-NexusNode)     2.6
Status (Get-NexusFleetStatus)      2.7

Criterion                                         Holds Detail
---------                                         ----- ------
1. one command turns the hosts into healthy nodes  True 2 of 3 host(s) installed; healthy now: node-lab1, node-lab2
2. a second run changes nothing                    True changed in the second run:
3. one failing host does not stop the others       True failed on their own: node-lab-broken (Reachable)
```

## Documentation

| For | Read |
|---|---|
| **Using NexusFleet** | [User guide](docs/user-guide.md) · [Where it runs and how it reaches machines](docs/deployment.md) · [Inventory format](docs/inventory.md) · [Configuration](docs/configuration.md) · [Security](docs/security.md) · [Troubleshooting](docs/troubleshooting.md) |
| **Working on it** | [Architecture](docs/architecture.md) · [Development](docs/development.md) · [Testing](docs/testing.md) · [Labs](lab/README.md) |
| **The course (Dutch)** | [Project proposal](docs/projectvoorstel.md) · [Design decisions](docs/ontwerpkeuzes.md) · [Changes in NexusInfra](docs/nexusinfra-wijzigingen.md) · [Explanations per topic](docs/uitleg/README.md) |

Index of everything: [docs/README.md](docs/README.md).

## Development

```powershell
./tools/Install-NexusTooling.ps1              # once: the pinned Pester 5, PSScriptAnalyzer and SecretManagement
./tools/Invoke-NexusTests.ps1                 # unit tests with coverage, as CI runs them; report in TestResults/
./tools/Invoke-NexusLint.ps1                  # PSScriptAnalyzer with the repository's rules
./tools/Build-NexusModule.ps1                 # the shippable module in out/
```

| Workflow | Runs | What you see |
|---|---|---|
| [CI](.github/workflows/ci.yml) | pull requests and pushes to `dev`/`main` | lint, the unit tests on Linux **and** Windows (totals, every failure with its reason and `file:line`, coverage per file), and the build of the module |
| [Integration](.github/workflows/integration.yml) | pull requests, pushes to `dev`/`main`, every night | the real flow against the labs in Docker (NexusInfra 0.4.0, 0.4.1 and `dev`), with every log kept as an artifact; and the demo, with the three "Klaar als" criteria as a table in the run's summary |
| [Release](.github/workflows/release.yml) | a `v*` tag on `main` | the checks, the build, and a GitHub release with the zip, its `SHA256SUMS` and a build provenance attestation; notes grouped by change type |
| [Secrets](.github/workflows/secrets.yml) | pull requests, pushes to `dev`/`main`, weekly | gitleaks over the commits; a leaked token fails the run |
| [Scorecard](.github/workflows/scorecard.yml) | pushes to `dev`, weekly | the OpenSSF Scorecard of the repository's supply-chain practices, in the Security tab and the badge |

Branches: `feature/<topic>` → `dev` (always green) → `main` (milestones, tagged). More in
[development.md](docs/development.md) and [testing.md](docs/testing.md).

## Repository layout

```text
NexusFleet/
├── NexusFleet.psd1 / .psm1   manifest (explicit exports) and loader
├── NexusFleet.format.ps1xml  default table views of the results (no Format-Table needed)
├── src/
│   ├── core/                 the step runner, contracts and the per-host engines (preflight, install, status)
│   ├── steps/                one file per installation step: Docker … AgentReachable
│   ├── transports/           running a command on a host over ssh
│   ├── api/                  the only caller of the NexusInfra REST API
│   ├── utils/                config, logging, secrets, the shared per-host loop
│   └── public/               the exported cmdlets
├── config/                   every NexusInfra-specific value, and an example inventory
├── en-US/                    the about topics
├── tests/                    Pester 5, mirroring src/, plus tests about the tests
├── tools/                    lint, tests, report, build, tooling: the same locally and in CI
├── lab/                      the experiments, the node lab and the demo (not part of the module)
└── docs/                     English documentation and the Dutch course documents
```

Every folder has its own README with the details.

## About

A school project for *System Automation & Scripting* (EhB, Toegepaste Informatica) by Tom Dekoning, from
[Tombomeke Studios](https://github.com/Tombomeke-Studios). [NexusInfra](https://github.com/Tombomeke-Studios/NexusInfra) is
a separate project, and not part of this module.

<img src="https://capsule-render.vercel.app/api?type=waving&color=0:0f3460,50:16213e,100:1a1a2e&height=120&section=footer" alt="" width="100%" />
