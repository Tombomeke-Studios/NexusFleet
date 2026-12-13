# src/connectors/NexusInfra — the NexusInfra connector

The first connector (K15). Its config sections: `Api`, `Agent`, `Broker`, `Health`, `Servers`, `Backup`
([configuration.md](../../../docs/configuration.md)). Tests: `tests/connectors/NexusInfra/`.

| Order | File | Ensures | Rollback |
|---|---|---|---|
| — | `Connector.ps1` | Registers the connector `NexusInfra`, names its config sections, and holds its platform operations: `GetHostChecks` (the preflight checks Broker and, for `reach: outbound`, AgentLink), `Connect` (the token check of `Connect-NexusFleet`: `GET /me`, `GET /users`, `GET /config`), `GetServers` (`GET /deployments`, page after page), `InvokeServerAction` (`POST /deployments/bulk` in batches), `GetNodes` (`GET /nodes` as `NexusFleet.PlatformNode` objects) and `RemoveNode` (`DELETE /nodes/<id>`; a `409` is `NexusFleet.NodeInUse`); for backups (K30, K31) `GetBackups` (`GET /deployments/<id>/backups`), `InvokeBackup` (`POST /deployments/<id>/backups`, time-out `Backup.TimeoutSeconds`), `GetBackupRetention` (`backupRetention` of `GET /deployments/<id>`) and `SetBackupRetention` (`PUT /deployments/<id>/backups/retention`) | — |
| 20 | `RegisterNode.ps1` | NexusInfra has a node record with the host's name, location and agent URL (`POST /nodes`) | deletes the record, but only when this run created it |
| 30 | `AgentContainer.ps1` | The agent runs with every setting, including the three that fail silently (restart policy, port, backups volume); with the agent proxy on, the port only on `127.0.0.1`. Its secrets go to `/etc/nexusinfra/agent.env` (mode 600) over stdin | removes the container and the env file; never the backups volume |
| 35 | `AgentProxy.ps1` | With `Agent.Proxy.Enabled` (K33), for a `reach: direct` host: Caddy runs on the host network on `Agent.Proxy.Port`, in front of the agent (published on `127.0.0.1` only by `AgentContainer`), and lets only `Agent.Proxy.AllowFrom` through. Test compares image, restart policy, network and the SHA-256 of the Caddyfile (label and file). Off, or outbound: makes sure no proxy runs | removes the new proxy and brings back the one (and Caddyfile) that ran before |
| 40 | `VerifyHealthy.ps1` | NexusInfra reports the node healthy. After a new agent started, it first waits until the old agent's last heartbeat no longer counts | nothing to undo |
| 50 | `AgentReachable.ps1` | NexusInfra can call the agent: `GET /nodes/<id>/disk` makes the orchestrator call it with the `INTERNAL_API_TOKEN`. Healthy only proves that heartbeats arrive (node → broker); deploying goes the other way | nothing to undo |

The shared step `Docker` (10) runs first: [src/steps/](../../steps/README.md).
