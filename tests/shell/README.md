# tests/shell — the host scripts, run for real

NexusFleet sends bash scripts to a host. The other unit tests mock the transport, so they only see the text of a script.
Here bash runs it on this computer, with a small fake `docker` and `sudo` in front of the `PATH`, and the test looks at what
is left: which container has which name, and what is in the files. Linux only; skipped elsewhere.

| File | What it is |
|---|---|
| `LocalShell.ps1` | The fake programs, a config whose Linux paths are inside the test's folder, and the replacement of `Invoke-NexusHostCommand` |
| `HostScripts.Tests.ps1` | Replacing a container (`AgentContainer`, `AgentProxy`, `PortainerAgent`) and its rollback at every moment it can fail; preparing a fresh machine; broker users of several nodes at once; removing a node without sudo |
| `ServerFiles.Tests.ps1` | The step on the NexusInfra server (K55): the files and their rights, every refusal that changes nothing, and everything put back after a failure |

The fake `sudo` runs a command as you. So a script under test may only change paths inside the test's folder: set them in
`Get-LocalConfig`.
