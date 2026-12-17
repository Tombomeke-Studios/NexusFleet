# runner — NexusFleet behind the panel's "New node" button

The runner of K22 (confirmed 2026-12-09): a small HTTP service in a container next to the NexusInfra
control plane. The panel asks it to add a machine; it runs `Add-NexusNode`, the same cmdlet you run in a terminal,
and reports the results. Design, contract and environment: [docs/panel-integration.md](../docs/panel-integration.md).
Not part of the module: the build does not ship it; it is linted and tested (`tests/runner/`).

| File | What |
|---|---|
| `NexusFleetRunner.ps1` | The functions: settings from the environment, the data folder (SSH key, config), the routes (`Invoke-NexusRunnerRequest`), sending an answer without ever stopping the runner (`Send-NexusRunnerAnswer`, #288), the job queue, and the work of one job (`Invoke-NexusRunnerInstall`: `Connect-NexusInfra`, then `Add-NexusNode`, with `-Password`/`-SudoPassword` when the panel sent the passwords of a fresh machine, K24) |
| `Start-NexusFleetRunner.ps1` | The entry point: prepares the folder, then an `HttpListener` loop that answers requests and moves the queue along once a second; one job at a time in a `Start-ThreadJob` thread |
| `Dockerfile` | Ubuntu 24.04 (by digest), PowerShell from Microsoft's package repository, the ssh client, the module and these two scripts; runs as user `runner`, data in the volume `/data` |

Try it on your own machine (PowerShell 7.6, ssh, the variables of docs/panel-integration.md set):

```powershell
./runner/Start-NexusFleetRunner.ps1 -Port 9501 -DataFolder ./runner-data -ManifestPath ./NexusFleet.psd1
# In another terminal:
Invoke-RestMethod http://localhost:9501/health
Invoke-RestMethod http://localhost:9501/ssh-key -Headers @{ Authorization = "Bearer $env:INTERNAL_API_TOKEN" }
```
