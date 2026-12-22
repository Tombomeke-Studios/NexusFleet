# node-lab — a NexusInfra control plane and three fresh hosts, on your machine

The whole installation end to end, with nothing but Docker. The integration tests run here: locally, and in CI by
`integration.yml`.

```text
Docker network 172.29.50.0/24
  control plane   rabbitmq · orchestrator (· orchestrator-migrate, after 0.4.x) · gateway (127.0.0.1:29400) · control-room
  control-plane   the control plane's machine as NexusFleet reaches it: ssh on 127.0.0.1:2230, Docker client (K45)
  node1           fresh Ubuntu, ssh on 127.0.0.1:2231
  node2           fresh Ubuntu, ssh on 127.0.0.1:2232
  node3           fresh Ubuntu, ssh on 127.0.0.1:2233, the outbound host (reach "outbound")
```

Only the gateway, the registry and the ssh ports are published, and only on this machine.

`control-plane` is for a broker user per node (`Broker.PerNodeUser`, K45): NexusFleet logs in there as `fleet` and runs
`sudo -n docker exec nexusfleet-node-lab-rabbitmq rabbitmqctl ...`, as it would on a NexusInfra server. It has this
machine's Docker socket mounted, which makes it root here: a lab-only shortcut. The lab config names it in
`ControlPlane` and `Broker.ContainerName`; `PerNodeUser` stays off, and
`tests/public/Install-NexusNode.BrokerUser.Integration.Tests.ps1` turns it on.

node3 is the host behind NAT of [docs/agent-link.md](../../docs/agent-link.md). Its agent publishes no port, so the
orchestrator cannot call it on its address; it can only reach it over the agent link that the agent opens to the
gateway (`ws://172.29.50.12:9400/agent-link`, without TLS because this is a lab). It needs a NexusInfra with the
agent link (0.4.1 or later). Against 0.4.0 the integration test checks that `Test-NexusHost` refuses it with a clear reason instead.

## A NexusInfra that is not released yet

For a NexusInfra change that is only on NexusInfra's `dev` (or any other branch), build the images from a checkout:

```powershell
./lab/node-lab/Start-NodeLab.ps1 -Version agentlink-community -BuildFrom ../NexusInfra
```

That builds the four images under the published names with that tag, so the compose file uses them. A checkout from
after 2026-11-26 (NexusInfra 9a8b92a) also gets the fifth, `orchestrator-migrate`: since then the database migrations
run from their own image before the orchestrator, which refuses to start without them. The lab runs that service
(compose profile `migrate`) whenever its image exists, built or published; NexusInfra 0.4.x has none and migrates at
start. The hosts run
their own Docker and cannot see this machine's images, so the agent image also goes into the lab registry
(`registry`, 172.29.50.30:5000, pushed through `127.0.0.1:29500`), and the lab config points `Agent.Image` there.
The host image allows that registry over plain HTTP (`node/Dockerfile`, `/etc/docker/daemon.json`). CI does the same
in the `Integration (NexusInfra dev)` job.

## The panel's New node button (`-WithRunner`)

The panel integration (K22, [docs/panel-integration.md](../../docs/panel-integration.md)) and preparing a fresh host
(K24) are tested end to end here, against a NexusInfra built from the branch with the fleet install:

```powershell
./lab/node-lab/Start-NodeLab.ps1 -Version fleet-community -BuildFrom ../NexusInfra -WithRunner
./lab/node-lab/Test-NexusPanelInstall.ps1
```

`-WithRunner` also starts NexusFleet's runner (built from this repository's `runner/Dockerfile`, at 172.29.50.40, the
orchestrator's `FLEET_RUNNER_URL`) and node4 (172.29.50.24, ssh `127.0.0.1:2234`), whose user `fresh` logs in with a
password and may use sudo only with that password (`FRESH_PASSWORD` in `.keys/.env`, set in the running container over
stdin, so it is in no image or build log). `Test-NexusPanelInstall.ps1`
presses the button through the API as the signed-in lab admin, follows the job, presses it again without the password,
and checks: the node is healthy, the second job changed nothing, the password is in no answer, the jobs' tokens are
revoked. CI runs it in the job `Panel install`.

| File | What it is |
|---|---|
| `Start-NodeLab.ps1` | Starts the lab, prepares everything NexusFleet needs, and waits until the broker is reachable from the hosts. `-Remove` stops it again |
| `docker-compose.yml` | The control plane from NexusInfra's published images (`-Version`, default `0.4.1-community`), and the three hosts |
| `control-plane/Dockerfile` | The control plane's machine for NexusFleet (K45): sshd, a `fleet` user with passwordless `sudo` (not in the group `docker`, so the `sudo -n docker` path is the one tested) and the Docker client; the compose file mounts this machine's Docker socket |
| `node/Dockerfile` | A fresh Ubuntu host: sshd and a `fleet` user with passwordless `sudo`. No Docker: NexusFleet installs it. With `FRESH_PASSWORD` also a user `fresh` with a password and sudo with a password |
| `Invoke-NexusLabRetry.ps1` | Runs a docker command again when a registry fails for a moment (up to 3 times, 15 s then 30 s apart): `Start-NodeLab.ps1` uses it for `docker compose up` and the `-BuildFrom` builds (#309) |
| `New-NexusLabServer.ps1` | One small real server on a node through NexusInfra's own API (`POST /deployments`, image `registry:3` pinned by digest, data in `/var/lib/registry`), waits until it runs; `-Remove` deletes it. Something to back up (K36); works against any NexusInfra with `-BaseUrl`/`-Token` |
| `Test-NexusPanelInstall.ps1` | The panel's New node button through the API, for node4 (needs `-WithRunner`); writes the job answers and `summary.md` to `TestResults/panel/` |

## Run it

```powershell
./lab/node-lab/Start-NodeLab.ps1
./tools/Invoke-NexusTests.ps1 -Suite Integration
./lab/node-lab/Start-NodeLab.ps1 -Remove
```

`Start-NodeLab.ps1` writes everything into the git-ignored `.keys/` folder:
- an SSH key and an empty `known_hosts`;
- lab-only secrets (`.env`);
- an API token with `write` and `admin`, checked again on every start;
- a config override (with the agent link URL, and `ws://` allowed for this lab);
- an inventory of the two direct hosts (`inventory.lab.json`), and one of the outbound host (`inventory.outbound.json`);
- `nexusfleet-ca.pem`, the certificate of the NexusFleet CA in your user folder (`Export-NexusFleetCertificate`, made
  the first time). The lab orchestrator trusts it through `NODE_EXTRA_CA_CERTS`, exactly as
  [docs/security.md](../../docs/security.md#tls-to-the-agent-proxy) tells an admin to do it, so the TLS integration
  test (`tests/public/Install-NexusNode.Tls.Integration.Tests.ps1`) can install nodes with `Agent.Proxy.Tls`.

To start over with new secrets, delete `.keys/` after `-Remove`.

## A server to back up

The lab starts without servers. The backups (K30–K32) need a running one, so `New-NexusLabServer.ps1` asks NexusInfra
for one, as the panel would (K36):

```powershell
./lab/node-lab/New-NexusLabServer.ps1 -Node node-lab1            # server backup-demo, once node-lab1 is a healthy node
Get-NexusServer -Name backup-demo | Backup-NexusFleet -Confirm:$false
./lab/node-lab/New-NexusLabServer.ps1 -Node node-lab1 -Remove    # delete it again
```

The node pulls `registry:3` from Docker Hub the first time. A node with a server cannot be removed (`NexusFleet.NodeInUse`),
so the integration test deletes its server again.

The hosts are privileged containers, because Docker runs inside them. That is fine for a lab on your own machine,
and is why the lab never replaces a test on real VMs ([../demo/README.md](../demo/README.md)).
