# portainer-lab — a Portainer CE server and two fresh hosts, on your machine

The second connector (`Platform = 'Portainer'`, [docs/connectors.md](../../docs/connectors.md#portainer)) end to end
against a real Portainer, with nothing but Docker (#270). The Portainer integration tests and the Portainer demo run
here: locally, and in CI by the jobs `Integration (Portainer CE)` and `Demo (Portainer CE)` of `integration.yml`.

```text
Docker network 172.29.60.0/24
  portainer   Portainer CE 2.45.5 (LTS, by digest), API on 127.0.0.1:29000 (HTTP) and 127.0.0.1:29443 (its own certificate)
  host1       fresh Ubuntu, ssh on 127.0.0.1:2241, agent at 172.29.60.21:9001
  host2       fresh Ubuntu, ssh on 127.0.0.1:2242, agent at 172.29.60.22:9001
```

Only Portainer's two ports and the two ssh ports are published, and only on this machine. The hosts are the node
lab's host image (`../node-lab/node`). NexusFleet reaches them over ssh on `127.0.0.1`, Portainer reaches their agents
on the lab network: that is what the inventory's `agentUrl` says (K38). Its own network, so it can run next to the
node lab.

```powershell
./lab/portainer-lab/Start-PortainerLab.ps1                 # start it (about a minute the first time)
./tools/Invoke-NexusTests.ps1 -Suite Portainer             # the Portainer integration tests
./lab/demo/Invoke-NexusLabDemo.ps1 -Platform Portainer     # the demo: the three "Klaar als" criteria for Portainer
./lab/portainer-lab/Start-PortainerLab.ps1 -Remove         # remove it again
```

## What the start script does

1. `.keys/` (git-ignored): an SSH key, an empty `known_hosts`, and `.env` with this lab's `AGENT_SECRET` (shared by
   the server and the agents) and the password of Portainer's administrator (also in `admin-password`, for Portainer).
2. `docker compose up`: Portainer with `--http-enabled` and `AGENT_SECRET`, and the two hosts.
3. Portainer makes its administrator at its first start from `.keys/admin-password` (`--admin-password-file`).
   Portainer 2.45 refuses `POST /api/users/admin/init` without the setup token it prints in its own log
   (`X-Setup-Token`), so the lab takes this route. Then an API key with `POST /api/users/<id>/tokens` (it asks the
   password again).
4. For NexusFleet: `.keys/api-key`, `.keys/portainer.lab.psd1` (the config override: `Platform = 'Portainer'`, the
   API on `http://127.0.0.1:29000/api`, the agent image by digest, `known_hosts`) and `.keys/inventory.lab.json`.

Every secret is lab-only, made by the script, and stays in `.keys/`; none is printed or put on a command line.

| File | What |
|---|---|
| `docker-compose.yml` | The lab: Portainer by digest, the two hosts, the network |
| `Start-PortainerLab.ps1` | Starts the lab and writes what NexusFleet needs (`-Remove` stops it) |
