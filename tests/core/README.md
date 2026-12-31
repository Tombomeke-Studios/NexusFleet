# tests/core — tests for src/core

| File | What it proves |
|---|---|
| `Register-NexusStep.Tests.ps1`, `ConvertTo-NexusCommandResult.Tests.ps1` | The two contracts: a step needs a unique name and order among the steps that run together; a transport result says whether ssh itself failed |
| `Register-NexusConnector.Tests.ps1` | The connector registry: unique names, operations (unknown names refused), and a clear error for a platform no connector has |
| `Invoke-NexusPlatformOperation.Tests.ps1` | With a test connector: the operation of the configured platform runs with its values and the config; a missing operation and an unknown platform give clear error ids; an operation's own error id passes through |
| `Invoke-NexusStepSequence.Tests.ps1` | The step runner: Test, then Apply where needed. On a failure it rolls back only what this run applied, in reverse. `-PlanOnly` runs only the Tests |
| `Invoke-NexusStepCommand.Tests.ps1`, `Invoke-NexusStepApi.Tests.ps1` | The helpers steps use, with the settings of the step context |
| `Invoke-NexusHostPreflight.Tests.ps1` | Every preflight check, passing and failing, from one fact at a time; the platform's own checks (NexusInfra's, another platform's, none) |
| `Get-NexusHostReadiness.Tests.ps1` | Each answer of the quick check, and the fallback to NexusFleet's own key |
| `Invoke-NexusHostBootstrap.Tests.ps1` | What it sends (password to the transport, key and sudo password on stdin), every outcome, and the script itself run by a real `sh` with `HOME` in TestDrive |
| `Invoke-NexusHostInstall.Tests.ps1` | A whole install against the fake fleet: twice in a row (the second run changes nothing), a failure at each step (with rollback), and the dry run |
| `Invoke-NexusHostMaintenance.Tests.ps1` | One node's maintenance against a small fake panel (Install-NexusNode mocked): the order drain, stop, upgrade, undrain, start; servers that do not stop; a failed upgrade; a node already in maintenance; the plan |
| `Invoke-NexusHostRemoval.Tests.ps1` | A removal against the fake fleet: the order (deregister, agent, deregister again after a last heartbeat), a second run, a node NexusInfra refuses, an unreachable host, the dry run |
| `Get-NexusHostStatus.Tests.ps1` | The facts one host reports about itself, an unreachable host, and odd answers |
| `ConvertTo-NexusNodeStatus.Tests.ps1` | Merging the platform's view (a `NexusFleet.PlatformNode`) and the host's view: `Ok` and a `Problem` in plain words, with the platform's name and the connector's own problems |
| `Get-NexusServerRetention.Tests.ps1` | One server's retention against the fake backup platform: in order with or without a configured policy, a different policy, backups left beyond its own, a server that cannot be read |
| `ConvertTo-Nexus*Failure.Tests.ps1` | The failure results that keep "one result per host" true |
| `ConvertTo-NexusInstallFailure.Tests.ps1`, `ConvertTo-NexusHostStatusFailure.Tests.ps1` | An unexpected error becomes a result with the same properties as a normal one |
| `Get-NexusAgentConfig.Tests.ps1` | The agent section of the chosen platform |
| `Invoke-NexusHostBootstrap.Integration.Tests.ps1` | Preparing a real fresh host with its password, a wrong password, and a second time that changes nothing |

## The fake fleet

`FakeFleet.ps1` is not a test file, but the helper the install tests share. It mocks `Invoke-NexusHostCommand` and
`Invoke-NexusApi` with functions that read and change a hashtable: fake hosts and a fake panel that remember what
was installed. With it, the **real** steps run through the **real** step runner, and a test can:
- run twice and check that nothing changed;
- make any step fail on any host;
- look afterwards at what "happened" on the host and in NexusInfra.
