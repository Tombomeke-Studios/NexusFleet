# Connectors

NexusFleet turns Linux hosts into nodes of a platform and manages them as a fleet. The engine (inventory, ssh,
preflight, steps with rollback, the parallel loop, logs, `-WhatIf`, results) does not depend on the platform.
Everything that does lives in a **connector**. NexusInfra is the first connector; a platform is added by adding a
connector, not by changing the engine.

> **Status:** built (decision K15 in [ontwerpkeuzes.md](ontwerpkeuzes.md), Dutch, and K27–K29 for the second
> connector). Two connectors: NexusInfra and Portainer CE. Every part of the contract below exists; nothing changed
> for NexusInfra on the way (its tests and the CI demo stayed green unchanged).

## What a connector is

The parts: the connector registry (`Register-NexusConnector`, `Get-NexusConnector`), steps per platform
(`Register-NexusStep -Connector`, `Get-NexusStep -Connector`), the config key `Platform`, the agent section of a
platform (`Register-NexusConnector -AgentSection`, `Get-NexusAgentConfig`), and the platform operations
(`Register-NexusConnector -Operation`, `Invoke-NexusPlatformOperation`), which `Connect-NexusFleet`, the preflight, the
installation, status, drift, removal, the server cmdlets and the backup cmdlets (K30–K32) use. The backup operations
(`GetBackups`, `InvokeBackup`, `GetBackupRetention`, `SetBackupRetention`) are NexusInfra's only; Portainer has none.

A folder `src/connectors/<Name>/` with:

| File | What |
|---|---|
| `Connector.ps1` | Calls `Register-NexusConnector` once: the name, the config sections it owns, the section of its agent container (`-AgentSection`), and its platform operations |
| one file per step | The installation steps of this platform, each calling `Register-NexusStep -Connector '<Name>'` |
| `README.md` | What the platform is, what it needs, and one line per file (like every folder in `src/`) |

The config key `Platform` (default `'NexusInfra'`) chooses the connector. A run uses the steps without a connector
(today: `Docker`) plus the steps of the chosen connector, in `Order`.

**The agent section.** Status (`Get-NexusHostStatus`) and removal (`Invoke-NexusHostRemoval`) look at the agent
container on a host without running the platform's steps. They read its `ContainerName` and `EnvFile` from the config
section the connector names with `-AgentSection`: `Agent` for NexusInfra (the default), `PortainerAgent` for Portainer
(K27). `Get-NexusAgentConfig -Config $config` gives that section.

## The platform operations

Script blocks, each with one argument: a hashtable with the session (`Session`), the config (`Config`) and the
operation's own values. An operation talks to the platform's API; it never uses ssh (that is what steps are for).

| Operation | Gets | Returns | Used by |
|---|---|---|---|
| `Connect` | `Api` (the `Invoke-NexusApi` splat: `BaseUrl`, `Token`, time-out, retries, `AllowUnencryptedHttp`), `Config` | an object with `User`, `Role`, `Features`; throws a clear error when the token may not manage nodes | `Connect-NexusFleet` |
| `GetNodes` | `Session`, `Config` | `NexusFleet.PlatformNode` objects (below) | status, drift, removal, `VerifyHealthy`-like steps |
| `RemoveNode` | `Session`, `Config`, `Id` | `Removed`; throws `NexusFleet.NodeInUse` when the platform refuses (for example: servers still run on it) | `Remove-NexusNode` |
| `RemoveNodeAccess` (optional) | `Config`, `Name`, `PlanOnly` | `NotUsed`, `Absent`, `WouldRemove` or `Removed`: revokes the node's own access (NexusInfra: its broker user, K45), after `RemoveNode` and before the agent goes | `Remove-NexusNode` (`BrokerUser` in the result) |
| `GetServers` | `Session`, `Config`, the filters `Node`, `Status`, `Name` (each may be empty) | `NexusFleet.Server` objects (`Id`, `Name`, `Status`, `Node`, `Type`) | `Get-NexusServer` |
| `InvokeServerAction` | `Session`, `Config`, `Action` (`start`, `stop`, `restart`, `kill`), `Ids` | one answer per id: `Id`, `Name`, `Success`, `Status`, `Error`; never throws for one server or one failed request | `Invoke-NexusFleetAction`, which makes the `NexusFleet.ActionResult`s and handles `-WhatIf` |
| `GetBackups` | `Session`, `Config`, `ServerId` | the server's backups: `Id`, `Name`, `Path`, `SizeBytes`, `CreatedAt` (UTC), `Offsite` | `Get-NexusBackup`, the retention check |
| `InvokeBackup` | `Session`, `Config`, `ServerId` | the new backup (as above) plus `Expired`, how many old backups the platform's retention removed; throws when the platform refuses | `Backup-NexusFleet` |
| `GetBackupRetention` | `Session`, `Config`, `ServerId` | the server's policy: `KeepLast`, `KeepDays` (`0` = no limit) | the retention check |
| `SetBackupRetention` | `Session`, `Config`, `ServerId`, `KeepLast`, `KeepDays` | `KeepLast`, `KeepDays`, `Expired` (how many backups the platform removed when it applied the policy) | `Set-NexusBackupRetention` |
| `GetHostChecks` | `Config`, `HostInfo`, `LinkUrl`, `LinkUnsupported` | extra preflight checks, each with `Name`, `Test` (a shell condition that succeeds when all is well, or `$null` for a check that fails without asking the host), `Pass` and `Fail` (the details), and `Fix` (the sentence that says what to do) | `Test-NexusHost`, `Install-NexusNode` (the preflight) |
| `GetSecrets` | `Config`, `Given` (the secret parameters that were passed: `RabbitMqUrl`, `InternalApiToken`, `AgentSecret`, only those given) | a hashtable of SecureStrings, keyed like `Install-NexusNode`'s parameters; it becomes the step context's `Secrets`. Throws when a secret is missing or wrong, before any host is touched | `Install-NexusNode`, `Add-NexusNode` (K28) |

An operation the platform does not have is left out. The engine runs an operation with
`Invoke-NexusPlatformOperation -Name <Operation> -Config $config -Context @{ ... }`: it picks the connector the config
key `Platform` names, adds `Config` to the context, and runs the script block. A missing operation stops with
`NexusFleet.OperationNotSupported`, which names the platform and the operation. Errors of the operation itself pass
through unchanged, so `NexusFleet.NodeInUse` reaches `Remove-NexusNode` as it is.

`Register-NexusConnector` refuses an operation name that is not in the table above, so a typo cannot hide an
operation.

```powershell
Register-NexusConnector -Name 'NexusInfra' -ConfigSection 'Api', 'Agent' -Operation @{
    GetNodes   = { param([hashtable]$Context) ... }   # NexusFleet.PlatformNode objects
    RemoveNode = { param([hashtable]$Context) ... }   # $Context.Id; 'Removed', or throws NexusFleet.NodeInUse
}
```

### The preflight: `GetHostChecks`

The checks every host needs (Reachable, SshAuth, OS, Sudo, DiskSpace, Docker) are the engine's. A platform adds its
own: `Invoke-NexusHostPreflight` puts each `Test` on a line of the facts script, as
`if <Test> 2>/dev/null; then echo "<name>=yes"; else echo "<name>=no"; fi` (name in lower case), and the check
passes when the host answered `yes`. A failed check ends with its `Fix`. A `Test` runs on the host as it is, so a
connector only puts validated values in it (config values that `Get-NexusConfig` checked, a host name that matches
a strict pattern). NexusInfra's checks: `Broker` (the host reaches `Broker.Host:Broker.Port`) and, for `reach:
outbound`, `AgentLink`.

### Connecting: `Connect-NexusFleet`

`Connect-NexusFleet -Platform <Name>` runs the connector's `Connect` and keeps the session, with its `Platform`, for
the rest of the PowerShell session. `-Platform` must be the platform the config chooses (the key `Platform`), because
every cmdlet after it uses the config's connector: another one stops with `NexusFleet.PlatformMismatch` before
anything is sent (K18, confirmed by Tom on 2026-12-13). `Connect-NexusInfra` is the short form: `Connect-NexusFleet -Platform NexusInfra`
with the same parameters.

### `NexusFleet.PlatformNode`

The one shape in which every connector reports a node, so the engine never reads a platform's own fields:

| Property | Meaning |
|---|---|
| `Id` | The platform's id of the node. NexusInfra: the node id (= inventory name). Portainer: the environment id |
| `Name` | The name, matched against the inventory |
| `Location` | The location label, or `$null` when the platform has none |
| `Health` | `healthy`, `degraded`, `offline` or `unknown` |
| `LastSeen` | The last sign of life (UTC), or `$null` for never or unknown |
| `Maintenance` | `$true` when the platform keeps new work off the node, or `$null` when the platform has no such mode |
| `Connection` | How the platform reaches the agent: `direct` or `outbound` (the agent dials out), or `$null` when it does not say |
| `Linked` | For `outbound`: is the agent's link up; otherwise `$null` |
| `AgentUrl` | The address the platform calls the agent at, or `$null` |
| `CpuPercent`, `RamUsedMb`, `RamTotalMb` | What the platform last heard about the node's use, or `$null` |
| `Problem` | What the platform alone can see is wrong, in plain words (a list, often empty). NexusInfra: an outbound node whose agent link is down |
| `Raw` | The platform's own object, for a connector's own steps |

The status (`ConvertTo-NexusNodeStatus`) reads only these fields. It adds the generic problems (not registered, not
healthy, the inventory's `reach` against `Connection`, the host and its agent container) to the connector's `Problem`.
Why these fields and not just `Raw`: K17 in [ontwerpkeuzes.md](ontwerpkeuzes.md) (confirmed by Tom on 2026-12-13).

## The steps of a connector

The same contract as every step ([architecture.md](architecture.md), "Step"): `Test`, `Apply`, `Rollback`, `Complete`, an
`Order`, and `State.Detail` for what differs. A connector's steps get the same step context and talk to the platform
through the connector's operations or the API helper, and to the host through `Invoke-NexusStepCommand`.

Typical steps for a platform with an agent container:

| NexusInfra | Portainer |
|---|---|
| 10 `Docker` (shared) | 10 `Docker` (shared) |
| 20 `RegisterNode` (`POST /nodes`) | 20 `PortainerAgent` (`portainer/agent`, port 9001, `AGENT_SECRET` in an env file) |
| 30 `AgentContainer` (node agent, env file with the secrets) | 25 `RegisterEnvironment` (`POST /endpoints`, a multipart form, type 2 = agent) |
| 40 `VerifyHealthy` (heartbeats) | 45 `VerifyEnvironmentUp` (`POST /endpoints/<id>/snapshot`, then status 1 = up) |
| 50 `AgentReachable` (`GET /nodes/<id>/disk`) | — (creating the environment already proves that Portainer reaches the agent) |

Steps of different platforms never run together, but `Get-NexusStep` without `-Connector` lists all of them, so step
names stay unique over every platform and the Portainer orders avoid the slots that NexusInfra's tests rely on.

The order differs per platform on purpose: NexusInfra wants the record before the first heartbeat (K6); Portainer
can only register an environment whose agent already answers (it calls the agent while it creates the environment).

## Writing a connector

1. Make `src/connectors/<Name>/` with `Connector.ps1`, the steps and a `README.md`.
2. Put every value of the platform (API paths that may change, image, ports, names) in the config, in a section the
   connector names as its own. No hard-coded infrastructure values.
3. Write the tests in `tests/connectors/<Name>/`: the operations with a mocked API, the steps with the fake fleet
   (`tests/core/FakeFleet.ps1`).
4. Add a lab for the integration test when the platform can run in Docker.
5. Document it here, in the table of connectors below.

## Connectors

| Name | Platform | Status |
|---|---|---|
| `NexusInfra` | [NexusInfra](https://github.com/Tombomeke-Studios/NexusInfra) | `src/connectors/NexusInfra/`: four steps and every operation: `Connect` (`GET /me`, `GET /users`, `GET /config`), `GetNodes` (`GET /nodes`), `RemoveNode` (`DELETE /nodes/<id>`, `409` = `NexusFleet.NodeInUse`), `GetServers` (`GET /deployments`), `InvokeServerAction` (`POST /deployments/bulk`), `GetHostChecks` (Broker, AgentLink, and BrokerUsers with `Broker.PerNodeUser`), `RemoveNodeAccess` (deletes the node's broker user `nexusfleet-<node>` with `rabbitmqctl` over ssh on the control plane, K45), `GetSecrets` (broker URL and `INTERNAL_API_TOKEN`: given, stored, or NexusInfra's `.env`), and for backups `GetBackups` (`GET /deployments/<id>/backups`), `InvokeBackup` (`POST /deployments/<id>/backups`), `GetBackupRetention` (`GET /deployments/<id>`) and `SetBackupRetention` (`PUT /deployments/<id>/backups/retention`) |
| `Portainer` | [Portainer CE](https://www.portainer.io/) 2.x | `src/connectors/Portainer/`: three steps and every operation (below). Unit-tested with a fake Portainer; a lab for an integration test is not built yet (see "Not yet") |

## Portainer

A host becomes an **agent environment** of Portainer: the Portainer agent runs on it as a container, and the Portainer
server calls the agent on `tcp://<address>:9001`. Everything NexusFleet already does for NexusInfra works the same way:
preflight, the plan (`-WhatIf`), an idempotent install with rollback, status, drift, removal, and actions on the
containers. Only `Update-NexusNode` is NexusInfra's alone (Portainer has no maintenance mode).

### Using it

In `config.psd1` of your NexusFleet user folder (or `config/nexusinfra.local.psd1`):

```powershell
@{
    Platform = 'Portainer'
    # The Portainer address with /api; the key is stored under its own name, apart from a NexusInfra token.
    Api      = @{ BaseUrl = 'https://portainer.example.com:9443/api'; SecretName = 'NexusFleet-PortainerApiKey' }
}
```

```powershell
Connect-NexusFleet -Platform Portainer -Save                  # asks the API key (My account > Access tokens, as an administrator)
Set-NexusAgentSecret -AgentSecret (Read-Host -AsSecureString)  # the AGENT_SECRET of the Portainer server, once
Import-NexusInventory | Install-NexusNode                      # Docker, agent, environment, up
Get-NexusFleetStatus
Get-NexusServer -Node node-web01 | Invoke-NexusFleetAction -Action restart
```

The Portainer server must run with the same `AGENT_SECRET` in its environment (`-e AGENT_SECRET=...`): Portainer uses
one secret for all its agents, and an agent with a secret answers only a server that has it.

### What NexusFleet does, per operation

| Operation / step | Portainer API | Notes |
|---|---|---|
| `Connect` | `GET /users/me`, `GET /system/status` | `Role` 1 = administrator, required (environments are administrator-only). An answer that is not a user means `Api.BaseUrl` lacks `/api`: `NexusFleet.NotPortainer` |
| `GetNodes` | `GET /endpoints?excludeSnapshots=true` | `Status` 1 = up → `healthy`, 2 = down → `offline`; `Type` 4/7 (Edge) → connection `outbound`; no location, last-seen time or maintenance mode (`$null`) |
| `RemoveNode` | `DELETE /endpoints/<id>` | Portainer never refuses: the containers keep running on the host |
| `GetServers` | `GET /endpoints/<id>/docker/containers/json?all=1` per agent environment (type 2) | a server is a container; its id is `<environment id>:<container id>`; the agent itself is left out |
| `InvokeServerAction` | `POST /endpoints/<id>/docker/containers/<container>/<action>` per container | Docker has no bulk call; `304` (already in that state) counts as a success |
| `GetHostChecks` | — | `AgentPort`: nothing but the agent listens on `PortainerAgent.Port`. `reach: outbound` fails at once (an Edge agent is not supported) |
| `GetSecrets` | — | `AGENT_SECRET`: `-AgentSecret`, else stored with `Set-NexusAgentSecret -AgentSecret` (`Portainer.AgentSecretName`) |
| `PortainerAgent` (20) | — (ssh) | image, `--restart always`, `-p <Port>:9001`, the Docker socket, `/var/lib/docker/volumes`, `AGENT_SECRET` set (only whether it is set is read back); secret over stdin into `/etc/portainer/agent.env` (mode 600); the agent that ran before is kept until the end (K26) |
| `RegisterEnvironment` (25) | `POST /endpoints` (multipart: `Name`, `EndpointCreationType=2`, `URL=tcp://<address>:<Port>`, `GroupID`, `TLS`, `TLSSkipVerify`, `TLSSkipClientVerify` all true); `PUT /endpoints/<id>` (`URL`, `GroupID`) for one with another address | the rollback deletes what it created and puts back what it changed; an environment of another type under the same name is refused |
| `VerifyEnvironmentUp` (45) | `POST /endpoints/<id>/snapshot`, `GET /endpoints/<id>` | Portainer looks at an environment on its own only every few minutes; the snapshot makes it look now |

Every call goes through `Invoke-NexusPortainerApi`, which calls `Invoke-NexusApi -TokenHeader X-API-Key -Platform
Portainer` (K27): the same time-outs, retries, error ids and the refusal of `http://` to another machine as for
NexusInfra. A Portainer error `{ "message", "details" }` is shown as `Portainer says: <message> (<details>)`.

### Verified

Checked on 2026-12-13 against Portainer CE's own sources and documentation. **Not yet against a running Portainer**:
the sandbox this was built in cannot pull images from Docker Hub (see "Not yet").

| Fact | Where |
|---|---|
| The API key goes in the header `X-API-Key` | `api/http/security/bouncer.go` (`apiKeyHeader = portainer.APIKeyHeader`, read with `r.Header.Get`) in [portainer/portainer](https://github.com/portainer/portainer) (`develop`, 2.45.4, commit `8abe4cf`); the API examples of [portainer-docs](https://github.com/portainer/portainer-docs/blob/2.17/api/examples.md) (`X-API-Key:your_access-token`) |
| `POST /endpoints` takes a multipart form: `Name`, `EndpointCreationType` (2 = agent environment), `URL`, `GroupID` (0 → 1), `TLS`, `TLSSkipVerify`, `TLSSkipClientVerify`; `409` "Name is not unique" | `api/http/handler/endpoints/endpoint_create.go` (`endpointCreatePayload.Validate`, the swagger comments: TLS, TLSSkipVerify and TLSSkipClientVerify "must be true if EndpointCreationType is set to 2") |
| Creating an agent environment calls the agent (`GetAgentVersionAndPlatform`, `GET <URL>/ping` over https), so the agent must run first | `endpoint_create.go` (`createEndpoint`), `api/agent/version.go` |
| `Status` 1 = up, 2 = down; `POST /endpoints/<id>/snapshot` sets it from a fresh look | `api/portainer.go` (`EndpointStatusUp`, `EndpointStatusDown`), `endpoint_snapshot.go` |
| `PUT /endpoints/<id>` takes `URL` and `GroupID` (JSON) | `endpoint_update.go` (`endpointUpdatePayload`) |
| `GET /users/me` gives `Username` and `Role` (1 = administrator, 2 = standard user) | `user_inspect_me.go`, `api/portainer.go` (`AdministratorRole`, `StandardUserRole`) |
| Errors are `{ "message", "details" }` | `pkg/libhttp/error/error.go` |
| The agent for Docker Standalone: `docker run -d -p 9001:9001 [-e AGENT_SECRET=...] --name portainer_agent --restart=always -v /var/run/docker.sock:/var/run/docker.sock -v /var/lib/docker/volumes:/var/lib/docker/volumes [-v /:/host] portainer/agent:<version>` | the wizard's `linuxStandaloneCommand` in `app/react/portainer/environments/wizard/.../AgentTab/DeploymentScripts.tsx`; [docs.portainer.io, "Add a Docker Standalone environment" (agent)](https://docs.portainer.io/admin/environments/add/docker/agent): port 9001, the right side of the volumes mount must stay `/var/lib/docker/volumes`, `AGENT_SECRET` must be the same on server and agent |
| The server reads `AGENT_SECRET` from its environment | `api/cmd/portainer/main.go` (`os.LookupEnv("AGENT_SECRET")`) |

NexusFleet leaves out the wizard's optional `-v /:/host` (host management): it gives the agent the whole host's file
system, which a node does not need.

### Not yet

- **A lab for the integration test** ([#270](https://github.com/Tombomeke-Studios/NexusFleet/issues/270)). The plan: `lab/portainer-lab/` with a pinned Portainer CE container (image by
  digest, `--http-enabled` on loopback, `AGENT_SECRET` set, the admin made with `POST /users/admin/init` and an API key
  with `POST /users/<id>/tokens`), one host of the node lab, and an Integration test that installs, runs a second time,
  and removes. It needs the digests from Docker Hub, which this sandbox cannot reach; it is wired into
  `integration.yml` only once it is stable.
- **A Portainer server with a self-signed certificate** (its default on 9443): `Invoke-NexusApi` checks certificates.
  Use a certificate the computer trusts (Portainer's `--sslcert`/`--sslkey`), or an address behind a proxy with one.
- **Edge agents** (`reach: outbound` for Portainer), Portainer's environment tags and groups by name, and Swarm or
  Kubernetes environments.
