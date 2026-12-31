# src/connectors/NexusInfra — the NexusInfra connector

The first connector (K15). Its config sections: `Api`, `Agent`, `Broker`, `Health`, `Servers`, `Backup`
([configuration.md](../../../docs/configuration.md)). Tests: `tests/connectors/NexusInfra/`.

| Order | File | Ensures | Rollback |
|---|---|---|---|
| — | `Connector.ps1` | Registers the connector `NexusInfra`, names its config sections, and holds its platform operations: `GetHostChecks` (the preflight checks Broker, for `reach: outbound` AgentLink, and with `Broker.PerNodeUser` BrokerUsers), `RemoveNodeAccess` (deletes the node's broker user, K45), `Connect` (the token check of `Connect-NexusFleet`: `GET /me`, `GET /users`, `GET /config`), `GetServers` (`GET /deployments`, page after page), `InvokeServerAction` (`POST /deployments/bulk` in batches), `GetNodes` (`GET /nodes` as `NexusFleet.PlatformNode` objects) and `RemoveNode` (`DELETE /nodes/<id>`; a `409` is `NexusFleet.NodeInUse`); for backups (K30, K31) `GetBackups` (`GET /deployments/<id>/backups`), `InvokeBackup` (`POST /deployments/<id>/backups`, time-out `Backup.TimeoutSeconds`), `GetBackupRetention` (`backupRetention` of `GET /deployments/<id>`) and `SetBackupRetention` (`PUT /deployments/<id>/backups/retention`) | — |
| 20 | `RegisterNode.ps1` | NexusInfra has a node record with the host's name, location and agent URL (`POST /nodes`) | deletes the record, but only when this run created it |
| 26 | `BrokerUser.ps1` | Only with `Broker.PerNodeUser` (K45, `-Switch`): the broker has the user `nexusfleet-<node>` with exactly the rights of `Get-NexusBrokerPermission`, and the agent's env file names it. Test asks the broker (`list_users`, `list_user_permissions`) and reads the env file; Apply creates the user (or gives it a new password when the agent has none for it): the broker gets only the password's hash (`rmq_import`), sets the rights, and hands the URL to `AgentContainer` (`State.BrokerUrl`, `BrokerUrlChanging`) | deletes the user, but only when this run created it |
| — | `Invoke-NexusBrokerCommand.ps1` | The only place that runs `rabbitmqctl`: over ssh on the control plane (`ControlPlane`), `docker` or `sudo -n docker`, in `Broker.ContainerName`; shell functions `rmq` and `rmq_import` (`import_definitions` from a mode-600 file, removed after), each with `timeout`; errors `ControlPlaneUnreachable`, `ControlPlaneDockerDenied`, `BrokerContainerNotFound`, `BrokerCommandFailed`, each with a `Fix:` | — |
| — | `Get-NexusBrokerUser.ps1` | `Get-NexusBrokerUserName` (`nexusfleet-<node>`) and `Get-NexusBrokerUser` (exists, rights on `/`; one ssh call, JSON) | — |
| — | `ConvertTo-NexusBrokerPasswordHash.ps1` | RabbitMQ's salted SHA-256 hash of a password (4 bytes salt + hash, Base64): what the broker gets instead of the password | — |
| — | `Get-NexusBrokerPermission.ps1` | The configure/write/read regexes of one node's agent: its own queue and the shared `finvault.events*` names, anchored | — |
| — | `Install-NexusServerFile.ps1` | Puts the files of `Export-NexusServerFile` on the NexusInfra server over ssh and starts the broker and the orchestrator again (K55); called by the guided setup, after a yes | the old files and services, when anything fails |
| — | `Set-NexusBrokerPermission.ps1` | Gives one broker user exactly those rights, topic rights included with a NexusInfra that routes per node (K51) | — |
| 27 | `AgentToken.ps1` | The node has an agent token of its own (K50), when NexusInfra supports it | deletes a token this run made |
| 28 | `AgentAuthority.ps1` | With TLS: NexusInfra trusts the NexusFleet CA for this node, given through its API (K54). NexusInfra 0.4 cannot, so there is nothing to do | the CA that was there before |
| — | `Resolve-NexusAgentRoute.ps1` | `ResolveHosts`: which address may pass the agent proxy, and the agentUrl on the right port (K54) | — |
| — | `Get-NexusTrafficWarning.ps1` | `GetWarnings`: what an installation leaves open or readable, with how to fix it (K52) | — |
| — | `ConvertTo-NexusTlsBrokerUrl.ps1` | With `Broker.Tls`: `amqp://` becomes `amqps://` on `Broker.Port` (K53) | — |
| — | `Get-NexusAuthorityFile.ps1` | The CA certificate the agent needs to trust the broker, and its hash for the Test of AgentContainer (K53) | — |
| — | `Export-NexusServerFile.ps1` | Writes the files the NexusInfra server needs for TLS (`Export-NexusFleetCertificate -ServerFolder`, K53) | — |
| 30 | `AgentContainer.ps1` | The agent runs with every setting, including the three that fail silently (restart policy, port, backups volume); with the agent proxy on, the port only on `127.0.0.1`. Its secrets go to `/etc/nexusinfra/agent.env` (mode 600) over stdin | removes the container and the env file; never the backups volume |
| 35 | `AgentProxy.ps1` | With `Agent.Proxy.Enabled` (K33), for a `reach: direct` host: Caddy runs on the host network on `Agent.Proxy.Port`, in front of the agent (published on `127.0.0.1` only by `AgentContainer`), and lets only `Agent.Proxy.AllowFrom` through. Test compares image, restart policy, network and the SHA-256 of the Caddyfile (label and file). Off, or outbound: makes sure no proxy runs | removes the new proxy and brings back the one (and Caddyfile) that ran before |
| 40 | `VerifyHealthy.ps1` | NexusInfra reports the node healthy. After a new agent started, it first waits until the old agent's last heartbeat no longer counts | nothing to undo |
| 50 | `AgentReachable.ps1` | NexusInfra can call the agent: `GET /nodes/<id>/disk` makes the orchestrator call it with the `INTERNAL_API_TOKEN`. Healthy only proves that heartbeats arrive (node → broker); deploying goes the other way | nothing to undo |

The shared step `Docker` (10) runs first: [src/steps/](../../steps/README.md).
