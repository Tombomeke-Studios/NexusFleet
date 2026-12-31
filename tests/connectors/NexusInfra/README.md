# tests/connectors/NexusInfra — tests for src/connectors/NexusInfra

One test file per NexusInfra installation step, like [`tests/steps/`](../../steps/README.md) for the shared ones. They
use the shared helper `tests/steps/TestStepContext.ps1`.

| File | Notable cases |
|---|---|
| `Connector.Tests.ps1` | The connector is registered with its config sections, and its steps are the ones a NexusInfra run uses. `GetNodes`: every field of a `NexusFleet.PlatformNode`, a heartbeat that is a `[datetime]` or never (1970), an outbound node's link. `RemoveNode`: the `DELETE`, a `409` as `NexusFleet.NodeInUse`, other errors as they are. The four backup operations: their routes, the escaped server id, the backup time-out, a policy limit that is not set as 0 (and sent as null). With `Broker.PerNodeUser`: `RemoveNodeAccess` and the check `BrokerUsers`. `GetHostChecks`, `Connect`, `GetServers` and `InvokeServerAction` are tested through `Invoke-NexusHostPreflight`, `Connect-NexusInfra`, `Get-NexusServer` and `Invoke-NexusFleetAction` in `tests/public/` |
| `Invoke-NexusBrokerCommand.Tests.ps1` | The ssh to the control plane, `docker` or `sudo -n docker`, nothing on stdin (`rmq_import` through a mode-600 file), and each error id with its `Fix:` (K45) |
| `ConvertTo-NexusBrokerPasswordHash.Tests.ps1` | RabbitMQ's own example hash (test12, salt 908DC60A), the structure, a new salt each time (K45) |
| `Get-NexusBrokerUser.Tests.ps1` | The user name, the JSON of `list_users`/`list_user_permissions`, a missing user, and the rights: own queue yes, `node2` and `node10` no (K45). The step `BrokerUser` itself runs through the fake broker in `tests/core/Invoke-NexusHostInstall.Tests.ps1` |
| `RegisterNode.Tests.ps1` | A node that exists with other values; a rollback that deletes only a record this run created |
| `AgentContainer.Tests.ps1` | Every setting the Test inspects, including the three that fail silently, and the port on `127.0.0.1` only with the agent proxy on. The secrets go over stdin and never appear on the command line. `-Force`. The rollback keeps the backups volume |
| `AgentProxy.Tests.ps1` | The proxy's Test (each setting, the Caddyfile hash as label and file), off and outbound wanting no proxy, Apply writing the Caddyfile and running Caddy on the host network, keeping the old proxy, Rollback and Complete (K33). The whole install with the proxy is in `tests/core/Invoke-NexusHostInstall.Tests.ps1` |
| `VerifyHealthy.Tests.ps1` | Waiting for healthy, a time-out, and the wait for a new agent, so an old heartbeat cannot count |
| `AgentReachable.Tests.ps1` | NexusInfra reaching the agent, and the advice when it cannot |
| `Get-NexusTrafficWarning.Tests.ps1` | Each warning only for the nodes it is about, with how to fix it, and none when everything is protected |
| `Install-NexusServerFile.Integration.Tests.ps1` | The step on the NexusInfra server (K55) with the real docker compose: the broker listens with TLS, and a port that is taken puts everything back |
