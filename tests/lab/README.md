# tests/lab — tests for the lab scripts

The lab scripts are not part of the module, but CI and the demo depend on them. Each test runs a script against a
fake (mocked `Invoke-RestMethod`), so nothing leaves this machine.

| File | What it proves |
|---|---|
| `Invoke-NexusDemo.Tests.ps1` | Criterion 2 of the demo only holds when a host was installed and did not change in the second run (#355) |
| `Invoke-NexusLabRetry.Tests.ps1` | A docker command that failed for a moment runs again, with a pause that grows; one that keeps failing throws with its exit code (#309) |
| `New-NexusLabServer.Tests.ps1` | The server is asked for with its data directory and `autoRestart`; the script returns only when the server runs in the container that stays and its data directory can be read there (#307); a failed server stops at once with its events; a server of the same name is used again; `-Remove` deletes it |
| `Start-Lab.Tests.ps1` | Both start scripts, up to their first docker command: the host keys of an earlier lab are forgotten (a rebuilt image has new ones), and `-Remove` without a lab does nothing |
