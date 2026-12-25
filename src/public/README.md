# src/public — the exported cmdlets

The commands a user runs. Each one is listed in `FunctionsToExport` in the manifest, and the export test fails
when the two do not match.

| File | Cmdlet | In short |
|---|---|---|
| `Connect-NexusFleet.ps1` | `Connect-NexusFleet` | Connects to the platform of the config: `-Platform` must agree with it (`NexusFleet.PlatformMismatch`); the token check is the connector's `Connect` operation. Keeps the session (with its `Platform`). Asks for the token when none is given or stored, and stores it; remembers `-BaseUrl`. `-Save` stores a given token |
| `Connect-NexusInfra.ps1` | `Connect-NexusInfra` | The short form: `Connect-NexusFleet -Platform NexusInfra` with the same parameters. NexusInfra's check (account role, the token's `admin` scope, features) is in its connector |
| `Import-NexusInventory.ps1` | `Import-NexusInventory` | Reads the inventory JSON into `NexusFleet.Host` objects. Checks every field and reports every problem at once |
| `Test-NexusHost.ps1` | `Test-NexusHost` | The preflight of every host, in parallel; changes nothing |
| `Install-NexusNode.ps1` | `Install-NexusNode` | Turns hosts into healthy nodes, idempotent and with rollback. `-WhatIf` shows the plan; `-Force` is for after a secret changed |
| `Get-NexusFleetStatus.ps1` | `Get-NexusFleetStatus` | NexusInfra's view of every node, merged with what the host itself says over ssh |
| `Export-NexusFleetStatus.ps1` | `Export-NexusFleetStatus` | Writes that status to JSON or CSV |
| `Export-NexusFleetCertificate.ps1` | `Export-NexusFleetCertificate` | Writes the NexusFleet CA's certificate (made the first time) for the orchestrator to trust: TLS to the agent proxy (K34) |
| `Get-NexusServer.ps1` | `Get-NexusServer` | Lists NexusInfra's servers (`GET /deployments`, every page), filtered by node, status or name |
| `Invoke-NexusFleetAction.ps1` | `Invoke-NexusFleetAction` | One action for a group of servers (`POST /deployments/bulk`), in batches of at most 100, with a result per server |
| `Update-NexusNode.ps1` | `Update-NexusNode` | Rolling maintenance: one node after the other, `Invoke-NexusHostMaintenance` per node, stops at the first failure (the rest `NotRun`) |
| `Sync-NexusFleet.ps1` | `Sync-NexusFleet` | Drift detection: the install's dry run per host, the differences in words, unmanaged nodes, and the repair through `Install-NexusNode` |
| `Show-NexusFleet.ps1` | `Show-NexusFleet` | The start menu of the TUI; the lists and the drawing are in [`../tui/`](../tui/README.md). No logic of its own: every action is one of the other cmdlets (K47) |
| `Start-NexusFleetSetup.ps1` | `Start-NexusFleetSetup` | The guided setup in the terminal: requirements, panel, agent secrets, the machines one by one with `Test-NexusHost`, the plan, install, status; only calls the other cmdlets, asks through `Read-NexusAnswer` |
| `Add-NexusNode.ps1` | `Add-NexusNode` | One or a few hosts by address, without an inventory file: the same hosts and the same `Install-NexusNode`; records the new nodes in the user inventory |
| `Set-NexusAgentSecret.ps1` | `Set-NexusAgentSecret` | Asks the broker user, password and `INTERNAL_API_TOKEN` (only what is not passed), builds and checks the broker URL, stores both agent secrets |
| `Remove-NexusNode.ps1` | `Remove-NexusNode` | Deregisters nodes and removes the agent from their hosts, in parallel; asks per host, `-WhatIf` shows the plan |
| `Get-NexusBackup.ps1` | `Get-NexusBackup` | The backups the platform keeps of each server (the connector's `GetBackups`); one server that cannot be read is an error of its own |
| `Backup-NexusFleet.ps1` | `Backup-NexusFleet` | A backup of each server now (the connector's `InvokeBackup`), one after the other; without input the running servers; `ShouldProcess` per server (K30, K32) |
| `Test-NexusBackupRetention.ps1` | `Test-NexusBackupRetention` | Every server's retention policy against the configured one, and the backups beyond it, through `Get-NexusServerRetention`; changes nothing (K31) |
| `Set-NexusBackupRetention.ps1` | `Set-NexusBackupRetention` | Sets the policy where it differs (the connector's `SetBackupRetention`); the platform removes what it no longer keeps; `ConfirmImpact High` (K31) |

## How a cmdlet is built

- **Collect, then work.** A cmdlet that works per host collects the hosts in `process`. It does the work in `end`
  through `Invoke-NexusHostLoop` ([`../utils/`](../utils/README.md)). The work for one host lives in
  [`../core/`](../core/README.md), so it can be tested directly.
- **`-WhatIf` is decided first.** A changing cmdlet has `SupportsShouldProcess`. `ShouldProcess` does not work inside
  the parallel loop, so the cmdlet decides per host before the loop starts.
- **Objects, never text.** Every result is a `[pscustomobject]` with a `PSTypeName`.
- **Full help.** Every cmdlet has comment-based help: a description, every parameter, at least two explained
  examples, inputs, outputs, notes and links. `tests/NexusFleet.Tests.ps1` checks all of it.

User documentation: [docs/user-guide.md](../../docs/user-guide.md). Tests: [`tests/public/`](../../tests/public/README.md).
