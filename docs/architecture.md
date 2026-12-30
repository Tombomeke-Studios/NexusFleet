# NexusFleet — Architecture

How the module is built: its parts, the contracts between them and how data flows through a run.
The design follows the [proposal](projectvoorstel.md). How to work on it is in [development.md](development.md),
how it is tested in [testing.md](testing.md), and how to use it in the [user guide](user-guide.md).

## Overview

A PowerShell 7.6 module that talks to NexusInfra over its REST API (`Invoke-NexusApi`) and to hosts over SSH
(`Invoke-NexusHostCommand`), and turns an inventory of hosts into healthy nodes by running a sequence of steps per
host (`Invoke-NexusStepSequence`). The public cmdlets that tie this together come in phase 3.

## Module loading

The manifest (`NexusFleet.psd1`) requires PowerShell 7.6+ (Core, LTS) and exports an explicit list of public
cmdlets. The loader (`NexusFleet.psm1`) dot-sources `src/` folder by folder in a fixed order:
`core` → `utils` → `transports` → `api` → `steps` → `connectors` → `tui` → `public` (files sorted by full path, and found in
the subfolders too: `src/connectors/<Name>/`).

## Components

One responsibility per folder in `src/`. All functions below are internal (not exported); the public cmdlets in
`src/public/` (phase 3) are built on them.

| Folder | Functions | Responsibility |
|---|---|---|
| `core` | `ConvertTo-NexusCommandResult`, `Register-NexusStep`, `Get-NexusStep`, `Invoke-NexusStepSequence`, `Invoke-NexusStepCommand`, `Invoke-NexusStepApi`, `Invoke-NexusHostPreflight`, `Invoke-NexusHostInstall`, `ConvertTo-NexusPreflightFailure`, `ConvertTo-NexusInstallFailure`, `Get-NexusHostStatus`, `ConvertTo-NexusNodeStatus` | The two contracts, the step runner, the helpers steps use, the per-host engines, and the status merge |
| `utils` | `Initialize-NexusRunContext`, `Write-NexusLog`, `Get-NexusConfig`, `Merge-NexusHashtable`, `Get-NexusSession`, `Get-NexusStoredToken`, `Save-NexusStoredToken`, `ConvertTo-NexusShellArgument` | Run context, logging, configuration, session, secrets, shell quoting |
| `transports` | `Invoke-NexusHostCommand`, `Invoke-NexusSshClient`, `Get-NexusSshProxyCommand`, `Get-NexusSshPath` | Running a command on a host (native ssh), straight or through a jump host |
| `api` | `Invoke-NexusApi` | The only caller of a platform's REST API (NexusInfra; Portainer through `Invoke-NexusPortainerApi`) |
| `connectors` | `NexusInfra/`, `Portainer/` (`Invoke-NexusPortainerApi`) | One folder per platform: its operations and its steps ([connectors.md](connectors.md)) |
| `steps` | `Docker` (10), `RegisterNode` (20), `BrokerUser` (26, NexusInfra connector, only with `Broker.PerNodeUser`), `AgentToken` (27, NexusInfra connector), `AgentAuthority` (28, NexusInfra connector), `AgentContainer` (30), `AgentProxy` (35, NexusInfra connector), `VerifyHealthy` (40), `AgentReachable` (50) | One file per installation step, each calling `Register-NexusStep` |
| `tui` | `Select-NexusItem`, `Format-NexusMenu`, `Write-NexusScreen`, `Read-NexusKey`, `Format-NexusProgress`, `Write-NexusProgressBoard`, `Invoke-NexusScreenAction`, `Show-NexusNodeScreen`, `Show-NexusServerScreen` | The menus of `Show-NexusFleet` and of every choice in a terminal (K47); no logic of the module itself |
| `public` | `Show-NexusFleet`, `Connect-NexusInfra`, `Import-NexusInventory`, `Test-NexusHost`, `Install-NexusNode`, `Get-NexusFleetStatus`, `Export-NexusFleetStatus`, `Get-NexusServer`, `Invoke-NexusFleetAction`, `Remove-NexusNode`, `Sync-NexusFleet`, `Update-NexusNode` | The exported cmdlets |

## Contracts

### Step

A step is registered with `Register-NexusStep -Name -Order -Description -Test -Apply -Rollback -Complete`; each file
in `src/steps/` registers one step when the module loads (the loader loads `core` before `steps`). Names and
`Order` values are unique. With `-Switch 'Section.Key'` a step runs only when that config value is `$true`:
`Get-NexusStep -Config` leaves it out otherwise, so a run with the switch off is the run without the step
(`BrokerUser`, `Broker.PerNodeUser`, K45). All four script blocks receive one argument, the step context:

| Block | Contract |
|---|---|
| `Test` | Returns `$true` when the host is already in the desired state, else `$false` (anything else is an error) |
| `Apply` | Brings the host into that state; throws on failure. Output is discarded |
| `Rollback` | Undoes `Apply`: puts back what was there before, not only removes what it added; must be safe after a half-finished `Apply`. Default: nothing |
| `Complete` | Runs once every step of the host succeeded, only for a step this run applied: removes what `Apply` kept for a `Rollback`. A failure is logged as a warning and changes nothing else. Default: nothing |

`Invoke-NexusStepSequence` runs the steps for one host in `Order`: `Test`, then `Apply` when needed. On a failure
it stops, and rolls back the failed step (if its `Apply` started) and every step it applied in this run, in
reverse order; steps that were already in order are left alone. When every step succeeded, each applied step's
`Complete` runs. `-PlanOnly` (the dry run) runs only `Test`.
Result: one `NexusFleet.StepRunResult` with `Host`, `Success`, `PlanOnly`, `Step`, `Error` and per step
`Step`, `Outcome` (`AlreadyDone`, `Applied`, `WouldApply`, `Failed`, `NotRun`), `Rollback` (`Done`, `Failed`)
and `Error`.

### Transport

A transport runs one shell command on one host and returns a `NexusFleet.CommandResult`
(`ConvertTo-NexusCommandResult`): `HostName`, `ExitCode`, `StdOut`, `StdErr`, `Succeeded` (exit 0) and
`TransportFailed` (the transport itself failed; for ssh exit code 255). Steps only use these properties, so another
transport is another file in `src/transports/` returning the same object.

The SSH transport, `Invoke-NexusHostCommand`, calls native `ssh` (experiment E1) with `BatchMode=yes`,
`ConnectTimeout`, an optional keepalive (`ServerAliveInterval`, `ServerAliveCountMax` from `Ssh.ServerAliveIntervalSeconds`/`Ssh.ServerAliveCountMax`), `StrictHostKeyChecking=accept-new` and `LogLevel=INFO` (the only harmless INFO line, the known-hosts notice of a new host, is filtered out; Windows OpenSSH 9.5 reports a refused connection only at INFO); stdin is closed (`-n`) unless a secret is
sent, and secrets go to stdin as bytes, one line each ending in LF only (never on a command line). Host and user names are validated so
an inventory value can never become an ssh option.

A host with a `JumpHost` (a private network, [deployment.md](deployment.md#a-jump-host)) is reached through a
`ProxyCommand`: a second ssh to the jump host with `-W`, built by `Get-NexusSshProxyCommand` with the same rules
(BatchMode, ConnectTimeout, accept-new, the key and known_hosts file), the ssh program by its full path
(`Get-NexusSshPath`) and every path quoted, so it works the same on Windows and Linux. Not `ssh -J`: that starts the
second ssh without these options. The host key is then kept under `HostKeyAlias=<host>:<port>@<jump>:<port>`, because
private addresses repeat across networks. `Get-NexusSshParameter` adds the jump settings from the inventory host, so
every caller of the transport gets them without knowing about jump hosts.

### Step context

`Invoke-NexusHostInstall` builds one context per host and passes it to every `Test`, `Apply` and `Rollback`. It holds
everything a step needs, because module variables do not exist in a parallel runspace:

| Key | Contents |
|---|---|
| `HostInfo` | The `NexusFleet.Host` from the inventory (name = node id, location, reach, agentUrl) |
| `LinkUrl` | For a host with `reach: outbound`: the `ws(s)://` URL its agent dials (`Get-NexusAgentLinkUrl`); else `$null` |
| `Config` | The validated config |
| `Ssh` | Arguments for `Invoke-NexusHostCommand` (address, port, user, key, known_hosts, time-out) |
| `Api` | Arguments for `Invoke-NexusApi` (base URL, token, time-out, retries), from the session |
| `Secrets` | What the connector's `GetSecrets` gave (SecureStrings): `RabbitMqUrl` and `InternalApiToken` for NexusInfra, `AgentSecret` for Portainer; `$null` in a dry run |
| `RunContext` | For logging |
| `State` | A hashtable a step uses to remember something between its `Test` and its `Rollback` |

Steps talk to the host with `Invoke-NexusStepCommand` (throws on an ssh failure, and on a failed command unless
`-AllowFailure`) and to the panel with `Invoke-NexusStepApi`. Every value put into a remote command goes through
`ConvertTo-NexusShellArgument`.

## Data flow of `Install-NexusNode`

```
Import-NexusInventory ──► Install-NexusNode (process: collect hosts)
                          end: Get-NexusSession, Get-NexusConfig
                               per host ShouldProcess  ──► PlanOnly yes/no   (-WhatIf / -Confirm, decided here)
                               secrets (parameters or SecretManagement), only when something is installed
                               Initialize-NexusRunContext (all secrets redacted)
                               Invoke-NexusHostLoop -ThrottleLimit N ──► per host, in its runspace:
                                   Invoke-NexusHostInstall
                                     Invoke-NexusHostPreflight ── not ready ──► result (nothing touched)
                                     Invoke-NexusStepSequence (Get-NexusStep -Config: a switched step only when on)
                                       Docker → RegisterNode → [BrokerUser] → AgentContainer → AgentProxy → VerifyHealthy → AgentReachable
                                       failure ──► rollback of what this run applied, in reverse
                                     NexusFleet.InstallResult
                          one result per host, summary in run.log
```

`NexusFleet.InstallResult`: `Host`, `Success`, `PlanOnly`, `Changed` (did this run apply anything), `Step`, `Error`,
`Steps` (as in the step runner) and `Preflight` (the checks).

## Data flow of `Remove-NexusNode`

```
Import-NexusInventory ──► Remove-NexusNode (process: collect hosts)
                          end: ShouldProcess per host ──► PlanOnly per host
                               Invoke-NexusHostLoop ──► Invoke-NexusHostRemoval per host (never throws)
                                 Host   one ssh call: agent container? env file?   unreachable ──► result (nothing touched)
                                 Node   GetNodes: registered?                       PlanOnly stops here
                                 Node   RemoveNode            NexusFleet.NodeInUse ──► result (nothing touched)
                                 Agent  remove the container and the env file
                                 Node   back because of a last heartbeat? RemoveNode again
                                 NexusFleet.RemoveResult
                          one result per host, summary in run.log
```

`GetNodes` and `RemoveNode` are operations of the active connector ([connectors.md](connectors.md)); for NexusInfra
they are `GET /nodes` and `DELETE /nodes/<name>`, and a `409` (running servers) is `NexusFleet.NodeInUse`.

The node is deregistered before the agent is removed: only the `DELETE` tells whether NexusInfra refuses the node, and
a refused node must keep its agent. NexusInfra creates a node again from a heartbeat, so an agent that still runs
brings the record back; that is why the node is looked up once more after the agent is gone.

`NexusFleet.RemoveResult`: `Host`, `Success`, `PlanOnly`, `Changed`, `Step` (`Host`, `Node` or `Agent`), `Error`,
`Node` and `Agent` (`Absent`, `Present`, `Removed`, `WouldRemove`, `Unknown`).

## Data flow of `Invoke-NexusFleetAction`

```
Get-NexusServer ──► GET /deployments?limit=&offset=&nodeId=&status=&q=   page after page until total ──► NexusFleet.Server
      │
      ▼
Invoke-NexusFleetAction (process: collect ids, each once)
      end: ShouldProcess once for the group ──► PlanOnly
           per batch of Servers.BulkMaxIds: POST /deployments/bulk { action, ids }
             answer: one result per server          request failed ──► that error for every server of the batch
           NexusFleet.ActionResult per server, in the order given
```

No ssh and no parallel loop here: NexusInfra handles the servers of one request itself, one by one.

## Data flow of `Sync-NexusFleet`

```
Import-NexusInventory ──► Sync-NexusFleet (process: collect hosts)
                          end: Invoke-NexusHostLoop ──► Invoke-NexusHostInstall -PlanOnly per host
                                 each step's Test; a Test that is not in order leaves State.Detail (what differs)
                               ConvertTo-NexusSyncResult: WouldApply steps ──► Differences; failed preflight ──► Error
                               GetNodes ──► nodes not in the inventory ──► Unmanaged results
                               ShouldProcess per host with differences      -WhatIf stops here
                               approved hosts ──► Install-NexusNode -Confirm:$false ──► Repaired / Error
                          one NexusFleet.SyncResult per host, then per unmanaged node
```

The desired state is the inventory plus the config: there is no second file. Drift detection and repair reuse the
steps: a step's `Test` is the comparison and its `Apply` is the repair, so a new step is checked for drift at once.

`NexusFleet.SyncResult`: `Host`, `InSync`, `Differences` (one line per difference), `Repairable`, `Repaired`,
`Success`, `Error`.

## Data flow of `Update-NexusNode`

```
Import-NexusInventory ──► Update-NexusNode (process: collect hosts)
                          end: one host after the other, in this runspace (never in parallel)
                               after a failed node: the rest get Outcome NotRun, nothing is called
                               ShouldProcess per node                       -WhatIf: the plan only
                               Invoke-NexusHostMaintenance
                                 GET /nodes                 not a node ──► Failed; in maintenance ──► Skipped
                                 PATCH maintenance true
                                 -Servers Stop: Get-NexusServer ──► Invoke-NexusFleetAction stop ──► wait
                                 -Servers Move: per server stop ──► Invoke-NexusServerMove ──► start on the new node
                                 Install-NexusNode -Force for this host (pull, recreate, healthy, reachable)
                                 PATCH maintenance false ──► Invoke-NexusFleetAction start
                                 on a failure: PATCH maintenance false, stopped servers stay stopped
                          one NexusFleet.MaintenanceResult per host
```

Rolling maintenance adds no installation logic: the upgrade is the installation with `-Force`, so the agent is
recreated with exactly the settings `Install-NexusNode` and `Sync-NexusFleet` check.

`NexusFleet.MaintenanceResult`: `Host`, `Success`, `Outcome` (Upgraded, Skipped, Planned, Failed, NotRun), `Step`,
`Detail`, `Error`, `Servers`, `Install`.

## Data flow of `Get-NexusFleetStatus`

```
Import-NexusInventory ──► Get-NexusFleetStatus (process: collect hosts; none is fine)
                          end: GetNodes once (failure → warning, Health 'unknown', hosts still checked)
                               Invoke-NexusHostLoop ──► Get-NexusHostStatus per host (one ssh call, never throws)
                               ConvertTo-NexusNodeStatus per node: inventory order first, then nodes only the platform knows
                          NexusFleet.NodeStatus: Ok + Problem in plain words, platform fields, host fields
                          ──► Export-NexusFleetStatus -Path x.json | x.csv
```

`GetNodes` is the active connector's operation ([connectors.md](connectors.md)): it gives every node as a
`NexusFleet.PlatformNode`, with the problems only the platform can see (for NexusInfra: an agent link that is down).
`ConvertTo-NexusNodeStatus` reads only those generic fields, never a platform's own.

## Configuration

`config/nexusinfra.psd1` holds every NexusInfra-specific value (`Api`, `Agent`, `Docker`, `Broker`, `Ssh`, `Preflight`, `Install`, `Health`). An optional, git-ignored
`config/nexusinfra.local.psd1` overrides only what differs (deep merge; unknown keys give a warning).
`Get-NexusConfig` validates every value against a list of rules and reports all problems in one error.

## Reach: how the control plane reaches an agent

A host's `reach` decides the direction of the control plane → agent connection ([agent-link.md](agent-link.md)):

| | `direct` | `outbound` |
|---|---|---|
| `RegisterNode` | `POST /nodes` with `agentUrl` | `POST /nodes` with `connection: outbound` |
| `AgentContainer` | publishes `Agent.Port`, sets `AGENT_URL` | publishes nothing; mints a link token (`POST /nodes/<id>/link-token`), sets `AGENT_LINK_URL` and the token (stdin, env file) |
| Preflight | — | `AgentLink`: the control plane lists `agent-link` (`GET /config`, kept on the session by `Connect-NexusInfra`), and the host reaches the link's host and port |
| `AgentReachable` | the same `GET /nodes/<id>/disk` for both: NexusInfra calls the agent, directly or over the link | |
| Status | `Connection = direct` | `Connection = outbound`, `Linked` |

## REST API

`Invoke-NexusApi` sends the API token as a bearer token (SecureString) with a time-out; it retries a 429 (the
gateway's rate limit, refused before NexusInfra sees it) for every method, and only `GET` after network errors or 502-504,
with a doubling delay. Errors get ids: `NexusApi.Unauthorized` (401),
`Forbidden` (403), `NotFound` (404), `Conflict` (409), `RateLimited` (429), `Unavailable` (502-504), `Unreachable` (no answer),
`RequestFailed` (other), `UnencryptedNotAllowed` (token over `http://` to a non-loopback host without
`Api.AllowUnencryptedHttp`), `NotModified` (304, Docker behind Portainer).

For another platform (K27) it takes `-TokenHeader` (the token in that header, Portainer: `X-API-Key`, instead of as a
bearer token), `-Form` (a multipart form instead of JSON) and `-Platform` (the name in its error messages); it reads
an error body `{ error }` (NexusInfra) or `{ message, details }` (Portainer).

## Results, errors and rollback

One result object per host: `NexusFleet.StepRunResult` (see Step above). Rollback runs in reverse order and only
for what the run itself changed, and it restores what was there before (#243, #244, K26):

| Step | `Apply` keeps | `Rollback` | `Complete` |
|---|---|---|---|
| `Docker` | — | removes the package only when this run installed it (a Docker that was there but stopped is only started, and stays, #249) | — |
| `RegisterNode` | the record as it was (`State.PreviousRecord`) | deletes a record this run created; gives a record it changed its old name, location, connection and agentUrl back | — |
| `AgentContainer` | the running agent, stopped, as `<name>-previous`, and its env file as `.previous`; first pulls the image on its own, so a failed pull changes nothing (#279) | nothing when Apply stopped before the agent was touched (`State.AgentChanged` not set); else removes the new container, renames the old one back, puts its env file back and starts it; without one, removes the new env file | removes `<name>-previous` and `.previous` |
| `BrokerUser` (K45) | — | deletes the broker user only when this run created it (`State.BrokerUserCreated`); a user that existed keeps its new password (the agent before the run did not use it) and gets its old rights back (`State.PreviousPermission`, K51) | with `node-routing`: deletes the queue the agent used before |
| `AgentProxy` (K33) | the running proxy, stopped, as `<name>-previous`, and its Caddyfile as `.previous` | removes the new proxy; puts the old Caddyfile back (or removes the new one) and renames and starts the old proxy | removes `<name>-previous` and `.previous` |
| `VerifyHealthy`, `AgentReachable` | — | nothing (they change nothing) | — |

For an outbound host whose agent link is up, `AgentContainer` keeps the agent's own link token (read on the host
from that agent, by then kept as `<name>-previous`) instead of minting a new one: a new token would cut the old agent's link, and the
rollback could not bring it back. `Remove-NexusNode` also removes a `<name>-previous` that an interrupted run left. The per-host engines never throw, and the host loop (below) catches anything that
still escapes, so one failing host never stops the others.

## Parallelism

`Test-NexusHost`, `Install-NexusNode` and `Get-NexusFleetStatus` share one loop, `Invoke-NexusHostLoop`:

- Its input is one hashtable of parameters per host. The shared parameters (config, run context, session) are added
  to it, and a per-host function (`Invoke-NexusHostPreflight`, `Invoke-NexusHostInstall`, `Get-NexusHostStatus`) is
  called with the result. That function is tested directly, with mocks.
- `-ThrottleLimit 1` runs the hosts one after the other in the caller's runspace, where mocks work (E3).
- Otherwise `ForEach-Object -Parallel`. Inside a runspace the module is imported by path and the internal function
  is called in the module's scope (`& $module { ... }`). Module variables do not carry over, so everything comes in
  as parameters.
- When the function throws, or the module cannot be loaded in a runspace, the runspace returns a marker. Back in the
  caller's runspace a failure function (`ConvertTo-NexusPreflightFailure`, `ConvertTo-NexusInstallFailure`,
  `ConvertTo-NexusHostStatusFailure`) turns it into a normal failed result: one result per host, always.
- In a terminal a live board shows every host: its bar, step and time. The hosts note it in the run context
  (`Write-NexusProgress`); only the main runspace draws. Elsewhere `Write-Progress` moves with every finished host.

## Logging

`Initialize-NexusRunContext` creates a RunId and the folder `logs/<RunId>/`. `Write-NexusLog` writes one line per
event (UTC time, level, RunId, host, step, message) to `<host>.log` (one file per host, so parallel runspaces never
share a file) or `run.log`, redacting the context's secrets and `nxi_` tokens. Logging also happens under `-WhatIf`.

## Testing

Pester 5 tests in `tests/`, mirroring `src/`; no network, SSH or real NexusInfra in unit tests. Tests tagged
`LocalHttp` use a real HTTP listener on loopback and run with the unit tests. Tests tagged `Integration` need the
lab (for now the E1 Docker target) and are run by hand. CI runs `tools/Invoke-NexusLint.ps1` and Pester as
separate jobs on every pull request and every push to `dev` and `main`, with a build of the module.
