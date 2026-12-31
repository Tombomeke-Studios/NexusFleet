# src/core — the step runner, the contracts and the per-host engines

The heart of the module. Nothing here is exported: the cmdlets in [`../public/`](../public/README.md) call it.

## Files

| File | What it is |
|---|---|
| **Contracts** | |
| `ConvertTo-NexusCommandResult.ps1` | Builds the `NexusFleet.CommandResult` every transport returns: `HostName`, `ExitCode`, `StdOut`, `StdErr`, `Succeeded`, and `TransportFailed` (ssh's exit 255) |
| `Register-NexusStep.ps1` | What an installation step is: a `Name`, a unique `Order`, and three script blocks (`Test`, `Apply`, `Rollback`). Called once by every file in [`../steps/`](../steps/README.md), and by the steps of a platform with `-Connector` |
| `Get-NexusStep.ps1` | The registered steps, sorted by `Order`; with `-Connector` the shared steps plus those of one platform |
| `Register-NexusConnector.ps1` | What a connector is: a platform's name, its config sections and its platform operations (K15). Called once by every `Connector.ps1` in [`../connectors/`](../connectors/README.md) |
| `Get-NexusConnector.ps1` | The registered connectors, or one by name (`NexusFleet.UnknownPlatform` for a name no connector has) |
| `Invoke-NexusPlatformOperation.ps1` | Runs one platform operation (`GetNodes`, `RemoveNode`, ...) of the connector the config chooses; `NexusFleet.OperationNotSupported` when the platform does not have it |
| **The step runner** | |
| `Invoke-NexusStepSequence.ps1` | Runs the steps for one host: each `Test`, then `Apply` where needed. When a step fails, it rolls back what this run applied, in reverse order. With `-PlanOnly` (the dry run) it runs only the Tests |
| `Invoke-NexusStepCommand.ps1` | Runs a command on the step's host, with the ssh settings of the step context. Throws on a failure, naming the host |
| `Invoke-NexusStepApi.ps1` | Calls the NexusInfra API with the connection of the step context |
| **Per-host engines** (each never throws) | |
| `Invoke-NexusHostPreflight.ps1` | Is one host ready? Two ssh calls: a login, then one script that prints every fact as `key=value`. The platform's own checks (NexusInfra: Broker, AgentLink) come from the connector's `GetHostChecks` |
| `Get-NexusHostReadiness.ps1` | Is a host ready for NexusFleet, or must it be prepared first (K24)? One ssh call, `sudo -n true`: Ready, NeedsKey, NeedsSudo or Unreachable; tries NexusFleet's own key when the host refuses ssh's own |
| `Invoke-NexusHostBootstrap.ps1` | Prepares a fresh host over a password login (K24): the key in `authorized_keys`, sudo without a password (checked with `visudo`), sudo installed for root. Never stores a password; never throws |
| `Invoke-NexusHostInstall.ps1` | Turns one host into a node: the preflight, then the step runner with the full step context |
| `Get-NexusHostStatus.ps1` | What one host says about itself: uptime, disk, Docker, the agent container. One ssh call, changes nothing |
| `Invoke-NexusHostMaintenance.ps1` | Upgrades the agent of one node in maintenance: drain, optionally stop its servers and wait, `Install-NexusNode -Force`, undrain, start the servers again. A node already in maintenance is skipped; on a failure the node is undrained and stopped servers are listed |
| `Invoke-NexusHostRemoval.ps1` | Removes one node: deregisters it first with the connector's `RemoveNode` (NexusInfra refuses a node with running servers), then removes the agent container and its env file. Only what is there, so a second run changes nothing |
| `Invoke-NexusServerStop.ps1`, `Invoke-NexusServerMove.ps1`, `Get-NexusMoveTarget.ps1` | The servers of a node in maintenance: stop them and wait, or move them to the best other node (K49) |
| `Get-NexusAgentConfig.ps1` | The config section of the agent container of the chosen platform (`Agent`, or `PortainerAgent`) |
| **Failure results and the merge** | |
| `ConvertTo-NexusPreflightFailure.ps1`, `ConvertTo-NexusInstallFailure.ps1`, `ConvertTo-NexusRemoveFailure.ps1`, `ConvertTo-NexusHostStatusFailure.ps1` | The result of a host whose work failed unexpectedly, so every host still gets a result |
| `ConvertTo-NexusSyncResult.ps1` | Reads the install plan of one host as drift: every step that would be applied is a difference, in words. Also builds the result of an unmanaged node |
| `ConvertTo-NexusNodeStatus.ps1` | Merges what the platform (a `NexusFleet.PlatformNode`) and the host say into one `NexusFleet.NodeStatus`, with `Ok` and a `Problem` in plain words |
| `Get-NexusServerRetention.ps1` | The backup retention of one server: its policy and backups from the connector, the backups beyond the configured (or its own) policy, `Ok` and `Problem` in words; never throws (K31) |

## How the pieces fit

```text
public cmdlet ──► Invoke-NexusHostLoop (utils) ──► per host: Invoke-NexusHostInstall
                                                     ├─ Invoke-NexusHostPreflight
                                                     └─ Invoke-NexusStepSequence ──► the steps (src/steps)
                                                          └─ Invoke-NexusStepCommand / Invoke-NexusStepApi
```

The engines get everything as parameters: the config, the session and the run context. They also run in parallel
runspaces, where module variables do not exist. More: [docs/architecture.md](../../docs/architecture.md).
Tests: [`tests/core/`](../../tests/core/README.md).
