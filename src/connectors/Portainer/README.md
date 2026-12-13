# src/connectors/Portainer — the Portainer connector

The second connector (K15, K27), the proof that the contract fits a platform NexusFleet was not built for: Portainer CE
2.x. A host becomes an *agent environment*: the Portainer agent runs on it, and the Portainer server calls it on
`tcp://<address>:9001`. Its config sections: `Api` (the Portainer server; `Api.BaseUrl` ends with `/api`), `Portainer`
and `PortainerAgent` ([configuration.md](../../../docs/configuration.md)). What was verified against Portainer, and
where: [docs/connectors.md](../../../docs/connectors.md#portainer). Tests: `tests/connectors/Portainer/`.

| Order | File | Ensures | Rollback |
|---|---|---|---|
| — | `Connector.ps1` | Registers the connector `Portainer` (agent section `PortainerAgent`) with its operations: `Connect` (`GET /users/me`, role 1 = administrator), `GetNodes` (`GET /endpoints` as `NexusFleet.PlatformNode`: status 1 = healthy, 2 = offline), `RemoveNode` (`DELETE /endpoints/<id>`), `GetServers` (the containers of every agent environment, id `<environment>:<container>`, without the agent itself), `InvokeServerAction` (one Docker action per container; a `304` is a success), `GetHostChecks` (AgentPort; `reach: outbound` is refused) and `GetSecrets` (the `AGENT_SECRET`: `-AgentSecret` or stored) | — |
| — | `Invoke-NexusPortainerApi.ps1` | The one function that calls Portainer: `Invoke-NexusApi` with the API key in `X-API-Key` and errors that name Portainer | — |
| 20 | `PortainerAgent.ps1` | The agent runs with its image, restart policy, published port, the Docker socket and volumes, and `AGENT_SECRET` set; the secret goes over stdin into `/etc/portainer/agent.env` (mode 600) | brings the agent that ran before back (kept as `portainer_agent-previous`), else removes the new one and its env file |
| 25 | `RegisterEnvironment.ps1` | Portainer has an agent environment named like the host, with the agent's URL and the group (`POST /endpoints`, a multipart form; an existing one with another URL or group gets `PUT`) | deletes an environment this run created, gives one it changed its old URL and group back |
| 45 | `VerifyEnvironmentUp.ps1` | Portainer reports the environment up; Apply asks it to look again (`POST /endpoints/<id>/snapshot`) until it is, at most `Portainer.VerifyTimeoutSeconds` | nothing to undo |

The shared step `Docker` (10) runs first: [src/steps/](../../steps/README.md). The orders 20, 25 and 45 leave NexusInfra's
own orders (20–50) as they are; steps of different platforms never run together.
