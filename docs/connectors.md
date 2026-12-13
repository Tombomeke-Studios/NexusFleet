# Connectors

NexusFleet turns Linux hosts into nodes of a platform and manages them as a fleet. The engine (inventory, ssh,
preflight, steps with rollback, the parallel loop, logs, `-WhatIf`, results) does not depend on the platform.
Everything that does lives in a **connector**. NexusInfra is the first connector; a platform is added by adding a
connector, not by changing the engine.

> **Status:** design (decision K15 in [ontwerpkeuzes.md](ontwerpkeuzes.md), Dutch). The engine is being moved onto
> this contract in small steps, each without changing what NexusFleet does for NexusInfra. The tasks are in
> [TODO.md](../TODO.md), group `feature/connectors`. This page is updated as each part lands.

## What a connector is

**Built so far:** the connector registry (`Register-NexusConnector`, `Get-NexusConnector`), steps per platform
(`Register-NexusStep -Connector`, `Get-NexusStep -Connector`), the config key `Platform`, and the platform operations
`Connect`, `GetNodes`, `RemoveNode`, `GetServers` and `InvokeServerAction` (`Register-NexusConnector -Operation`,
`Invoke-NexusPlatformOperation`), which `Connect-NexusFleet`, status, drift, removal and the server cmdlets use.
and `GetHostChecks` (the preflight), and the backup operations `GetBackups`, `InvokeBackup`, `GetBackupRetention` and
`SetBackupRetention` (the backup cmdlets, K30–K32). Every operation of the contract exists now.

A folder `src/connectors/<Name>/` with:

| File | What |
|---|---|
| `Connector.ps1` | Calls `Register-NexusConnector` once: the name, the config sections it owns, and its platform operations |
| one file per step | The installation steps of this platform, each calling `Register-NexusStep -Connector '<Name>'` |
| `README.md` | What the platform is, what it needs, and one line per file (like every folder in `src/`) |

The config key `Platform` (default `'NexusInfra'`) chooses the connector. A run uses the steps without a connector
(today: `Docker`) plus the steps of the chosen connector, in `Order`.

## The platform operations

Script blocks, each with one argument: a hashtable with the session (`Session`), the config (`Config`) and the
operation's own values. An operation talks to the platform's API; it never uses ssh (that is what steps are for).

| Operation | Gets | Returns | Used by |
|---|---|---|---|
| `Connect` | `Api` (the `Invoke-NexusApi` splat: `BaseUrl`, `Token`, time-out, retries, `AllowUnencryptedHttp`), `Config` | an object with `User`, `Role`, `Features`; throws a clear error when the token may not manage nodes | `Connect-NexusFleet` |
| `GetNodes` | `Session`, `Config` | `NexusFleet.PlatformNode` objects (below) | status, drift, removal, `VerifyHealthy`-like steps |
| `RemoveNode` | `Session`, `Config`, `Id` | `Removed`; throws `NexusFleet.NodeInUse` when the platform refuses (for example: servers still run on it) | `Remove-NexusNode` |
| `GetServers` | `Session`, `Config`, the filters `Node`, `Status`, `Name` (each may be empty) | `NexusFleet.Server` objects (`Id`, `Name`, `Status`, `Node`, `Type`) | `Get-NexusServer` |
| `InvokeServerAction` | `Session`, `Config`, `Action` (`start`, `stop`, `restart`, `kill`), `Ids` | one answer per id: `Id`, `Name`, `Success`, `Status`, `Error`; never throws for one server or one failed request | `Invoke-NexusFleetAction`, which makes the `NexusFleet.ActionResult`s and handles `-WhatIf` |
| `GetBackups` | `Session`, `Config`, `ServerId` | the server's backups: `Id`, `Name`, `Path`, `SizeBytes`, `CreatedAt` (UTC), `Offsite` | `Get-NexusBackup`, the retention check |
| `InvokeBackup` | `Session`, `Config`, `ServerId` | the new backup (as above) plus `Expired`, how many old backups the platform's retention removed; throws when the platform refuses | `Backup-NexusFleet` |
| `GetBackupRetention` | `Session`, `Config`, `ServerId` | the server's policy: `KeepLast`, `KeepDays` (`0` = no limit) | the retention check |
| `SetBackupRetention` | `Session`, `Config`, `ServerId`, `KeepLast`, `KeepDays` | `KeepLast`, `KeepDays`, `Expired` (how many backups the platform removed when it applied the policy) | `Set-NexusBackupRetention` |
| `GetHostChecks` | `Config`, `HostInfo`, `LinkUrl`, `LinkUnsupported` | extra preflight checks, each with `Name`, `Test` (a shell condition that succeeds when all is well, or `$null` for a check that fails without asking the host), `Pass` and `Fail` (the details), and `Fix` (the sentence that says what to do) | `Test-NexusHost`, `Install-NexusNode` (the preflight) |

An operation the platform does not have is left out. The engine runs an operation with
`Invoke-NexusPlatformOperation -Name <Operation> -Config $config -Context @{ ... }`: it picks the connector the config
key `Platform` names, adds `Config` to the context, and runs the script block. A missing operation stops with
`NexusFleet.OperationNotSupported`, which names the platform and the operation. Errors of the operation itself pass
through unchanged, so `NexusFleet.NodeInUse` reaches `Remove-NexusNode` as it is.

`Register-NexusConnector` refuses an operation name that is not in the table above, so a typo cannot hide an
operation.

```powershell
Register-NexusConnector -Name 'NexusInfra' -ConfigSection 'Api', 'Agent' -Operation @{
    GetNodes   = { param([hashtable]$Context) ... }   # NexusFleet.PlatformNode objects
    RemoveNode = { param([hashtable]$Context) ... }   # $Context.Id; 'Removed', or throws NexusFleet.NodeInUse
}
```

### The preflight: `GetHostChecks`

The checks every host needs (Reachable, SshAuth, OS, Sudo, DiskSpace, Docker) are the engine's. A platform adds its
own: `Invoke-NexusHostPreflight` puts each `Test` on a line of the facts script, as
`if <Test> 2>/dev/null; then echo "<name>=yes"; else echo "<name>=no"; fi` (name in lower case), and the check
passes when the host answered `yes`. A failed check ends with its `Fix`. A `Test` runs on the host as it is, so a
connector only puts validated values in it (config values that `Get-NexusConfig` checked, a host name that matches
a strict pattern). NexusInfra's checks: `Broker` (the host reaches `Broker.Host:Broker.Port`) and, for `reach:
outbound`, `AgentLink`.

### Connecting: `Connect-NexusFleet`

`Connect-NexusFleet -Platform <Name>` runs the connector's `Connect` and keeps the session, with its `Platform`, for
the rest of the PowerShell session. `-Platform` must be the platform the config chooses (the key `Platform`), because
every cmdlet after it uses the config's connector: another one stops with `NexusFleet.PlatformMismatch` before
anything is sent (K18, a proposal). `Connect-NexusInfra` is the short form: `Connect-NexusFleet -Platform NexusInfra`
with the same parameters.

### `NexusFleet.PlatformNode`

The one shape in which every connector reports a node, so the engine never reads a platform's own fields:

| Property | Meaning |
|---|---|
| `Id` | The platform's id of the node. NexusInfra: the node id (= inventory name). Portainer: the environment id |
| `Name` | The name, matched against the inventory |
| `Location` | The location label, or `$null` when the platform has none |
| `Health` | `healthy`, `degraded`, `offline` or `unknown` |
| `LastSeen` | The last sign of life (UTC), or `$null` for never or unknown |
| `Maintenance` | `$true` when the platform keeps new work off the node, or `$null` when the platform has no such mode |
| `Connection` | How the platform reaches the agent: `direct` or `outbound` (the agent dials out), or `$null` when it does not say |
| `Linked` | For `outbound`: is the agent's link up; otherwise `$null` |
| `AgentUrl` | The address the platform calls the agent at, or `$null` |
| `CpuPercent`, `RamUsedMb`, `RamTotalMb` | What the platform last heard about the node's use, or `$null` |
| `Problem` | What the platform alone can see is wrong, in plain words (a list, often empty). NexusInfra: an outbound node whose agent link is down |
| `Raw` | The platform's own object, for a connector's own steps |

The status (`ConvertTo-NexusNodeStatus`) reads only these fields. It adds the generic problems (not registered, not
healthy, the inventory's `reach` against `Connection`, the host and its agent container) to the connector's `Problem`.
Why these fields and not just `Raw`: K17 in [ontwerpkeuzes.md](ontwerpkeuzes.md) (a proposal for Tom to confirm).

## The steps of a connector

The same contract as every step ([architecture.md](architecture.md), "Step"): `Test`, `Apply`, `Rollback`, `Complete`, an
`Order`, and `State.Detail` for what differs. A connector's steps get the same step context and talk to the platform
through the connector's operations or the API helper, and to the host through `Invoke-NexusStepCommand`.

Typical steps for a platform with an agent container:

| Order | NexusInfra | Portainer (planned) |
|---|---|---|
| 10 | `Docker` (shared) | `Docker` (shared) |
| 20 | `RegisterNode` (`POST /nodes`) | `AgentContainer` (`portainer/agent`, port 9001) |
| 30 | `AgentContainer` (node agent, env file with the secrets) | `RegisterEnvironment` (`POST /api/endpoints`, type agent) |
| 40 | `VerifyHealthy` (heartbeats) | `VerifyUp` (environment status up) |
| 50 | `AgentReachable` (`GET /nodes/<id>/disk`) | — |

The order differs per platform on purpose: NexusInfra wants the record before the first heartbeat (K6); Portainer
can only register an environment whose agent already answers.

## Writing a connector

1. Make `src/connectors/<Name>/` with `Connector.ps1`, the steps and a `README.md`.
2. Put every value of the platform (API paths that may change, image, ports, names) in the config, in a section the
   connector names as its own. No hard-coded infrastructure values.
3. Write the tests in `tests/connectors/<Name>/`: the operations with a mocked API, the steps with the fake fleet
   (`tests/core/FakeFleet.ps1`).
4. Add a lab for the integration test when the platform can run in Docker.
5. Document it here, in the table of connectors below.

## Connectors

| Name | Platform | Status |
|---|---|---|
| `NexusInfra` | [NexusInfra](https://github.com/Tombomeke-Studios/NexusInfra) | `src/connectors/NexusInfra/`: registered, with its four steps and the operations `GetNodes` (`GET /nodes`) `RemoveNode` (`DELETE /nodes/<id>`, `409` = `NexusFleet.NodeInUse`), `Connect` (`GET /me`, `GET /users`, `GET /config`), `GetHostChecks` (Broker, AgentLink), `GetServers` (`GET /deployments`) and `InvokeServerAction` (`POST /deployments/bulk`), and for backups `GetBackups`, `InvokeBackup`, `GetBackupRetention` and `SetBackupRetention` (K30, K31); its steps `RegisterNode`, `VerifyHealthy` and `AgentReachable` call its API directly, which is fine inside a connector; the other operations follow |
| `Portainer` | [Portainer CE](https://www.portainer.io/) | planned, as the proof that the contract fits a second platform |
