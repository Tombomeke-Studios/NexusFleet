# tests/connectors/Portainer — tests for src/connectors/Portainer

| File | Notable cases |
|---|---|
| `FakePortainer.ps1` | Not a test: a fake host and a fake Portainer (environments, snapshot status, an agent it cannot reach), the pattern of `tests/core/FakeFleet.ps1` |
| `Connector.Tests.ps1` | The connector, its operations and its steps. `Connect`: administrator, standard user, an address without `/api`. `GetNodes`: every field. `GetServers`: only agent environments, without the agent, the filters, an environment that cannot be asked. `InvokeServerAction`: per server, `304`, a failure, an id that is not Portainer's. `GetHostChecks`, `GetSecrets` |
| `PortainerAgent.Tests.ps1` | Every setting the agent Test inspects; the secret over stdin only; `-Force`; rollback and `Complete`. `VerifyEnvironmentUp`: a new agent, up, down, missing, polling, the time-out |
| `Install.Tests.ps1` | End to end with the real runner: a fresh host, a second run that changes nothing, `-WhatIf`, an agent Portainer cannot reach, rollbacks (environment deleted, old URL back, old agent back), another kind of environment under the same name, `Remove-NexusNode`, and `Install-NexusNode -AgentSecret` with the secret redacted |
| `Portainer.Integration.Tests.ps1` | Everything a user runs against a real Portainer in the Portainer lab: the three criteria, status, drift, a container action and removal |
