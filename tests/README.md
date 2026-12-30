# tests — the Pester 5 tests

The folders mirror `src/`: `src/steps/Docker.ps1` is tested in `tests/steps/Docker.Tests.ps1`. Every bug fix starts
with a test that shows the bug.

```powershell
./tools/Invoke-NexusTests.ps1                      # the unit tests, with coverage, as CI runs them
./tools/Invoke-NexusTests.ps1 -NoCoverage          # faster
./tools/Invoke-NexusTests.ps1 -Suite Integration   # against the labs (start them first)
```

The run writes `TestResults/report-<suite>.md`, with every failure, its reason and its `file:line`.

## Folders and files

| Path | What it tests |
|---|---|
| `NexusFleet.Tests.ps1` | The module as a whole: the manifest, the loader, the exports, and the **help test**. Every cmdlet needs a real description, every parameter, two explained examples that parse, inputs, outputs, notes, links and the about topic |
| `Quality.Tests.ps1` | **Tests about the tests.** Every config value has a validation rule, every error id is asserted somewhere, every link in the docs works, and every cmdlet passes the log settings |
| `NoPrompt.Tests.ps1` | **Callable by other tools** (#181): the only `Read-Host` is in `Read-NexusAnswer` (checked in the syntax tree of every file), and every exported cmdlet, called with all its parameters and `-Confirm:$false`, asks nothing, even with a person at the keyboard. A new cmdlet must be added to its table. `Start-NexusFleetSetup` and `Show-NexusFleet` are the exceptions: interactive by design |
| [`core/`](core/README.md) | The step runner, the per-host engines, the contracts |
| [`steps/`](steps/README.md) | Each shared installation step |
| [`connectors/NexusInfra/`](connectors/NexusInfra/README.md) | The NexusInfra connector and its installation steps |
| [`transports/`](transports/README.md) | Running commands over ssh |
| [`api/`](api/README.md) | The REST client, also against a real local HTTP server |
| [`utils/`](utils/README.md) | Config, logging, secrets, the per-host loop |
| [`public/`](public/README.md) | The cmdlets, and the scale tests with 50 and 100 hosts |
| [`shell/`](shell/README.md) | The bash scripts for a host, run for real against a fake `docker` (Linux only) |
| [`tui/`](tui/README.md) | The menus: their text and their keys |
| [`runner/`](runner/README.md) | The runner behind the panel's "New node" button (prototype, K22) |
| [`tools/`](tools/README.md) | The scripts in `tools/`: lint, build, the test report |
| [`lab/`](lab/README.md) | The lab scripts CI and the demo rely on: `New-NexusLabServer.ps1` against a fake NexusInfra, `Invoke-NexusLabRetry.ps1` |

## Tags

| Tag | Runs | Needs |
|---|---|---|
| none | always | nothing: no network, no ssh, no NexusInfra |
| `LocalHttp` | always | a free loopback port (a real `HttpListener`) |
| `LocalSsh` | always | the `ssh` client and closed loopback ports: real parallel runspaces, every connection refused at once |
| `LocalShell` | on Linux | `bash`. The fake `docker` and `sudo` are made by the test, and every path is inside its own folder |
| `Integration` | `-Suite Integration`, and in CI by `integration.yml` | the E1 lab and the node lab in Docker |

## Rules

- **Mock the edges.** Unit tests mock `Invoke-NexusHostCommand`, `Invoke-NexusSshClient` and `Invoke-NexusApi`, and
  check the calls with `Should -Invoke`.
- **Mocks and runspaces.** A mock does not reach into a `ForEach-Object -Parallel` runspace. So the work for one host
  is tested directly, and the cmdlets with `-ThrottleLimit 1`.
- **Load Pester 5 explicitly** (`Import-Module Pester -MinimumVersion 5.0 -MaximumVersion 5.99`). Otherwise Pester 6
  or Windows' Pester 3.4 loads.
- **Helpers are not tests.** Shared helpers are plain `.ps1` files, without `.Tests`: `core/FakeFleet.ps1` and
  `steps/TestStepContext.ps1`.

More: [docs/testing.md](../docs/testing.md).
