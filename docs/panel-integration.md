# Panel integration — the "New node" button runs NexusFleet

> Status: built and merged (NexusFleet #217, NexusInfra #523, 2026-12-09). Decision K22 in
> [ontwerpkeuzes.md](ontwerpkeuzes.md), confirmed by Tom. Issue #206. CI presses the button against NexusInfra dev
> (job "Panel install" in `integration.yml`).

## Goal

Today the panel's "New node" form only writes a record (`POST /nodes`). The machine itself still needs Docker, the
agent, its secrets and the three options that fail silently. With this integration the form asks for the machine's
address and SSH user, and NexusFleet does the rest, exactly as `Add-NexusNode` does from a terminal. The panel shows
the steps and the result.

**The boundary stays as it is:** NexusFleet does all the work on the host (one install path, the same steps, tests and
logs). NexusInfra starts a job and shows its result. It never runs ssh, Docker or an install step itself.

## Who runs what

```mermaid
sequenceDiagram
    participant D as Dashboard
    participant O as Orchestrator
    participant R as nexusfleet-runner
    participant H as New host
    D->>O: POST /nodes/install {address, user, port, name, location}
    O->>O: mint a short-lived nxi_ token for this admin
    O->>R: POST /jobs (+ the token)
    R-->>O: 202 {id}
    O-->>D: 202 {jobId}
    R->>H: Add-NexusNode over ssh (preflight, Docker, agent, verify)
    R->>O: the NexusInfra API with the short-lived token (register, verify healthy)
    D->>O: GET /nodes/install/{jobId} (every few seconds)
    O->>R: GET /jobs/{id}
    R-->>O: state, results, log
    O-->>D: the same, and the token revoked once the job is done
```

- **The runner** is a container of its own next to the control plane: PowerShell 7, the ssh client, and the NexusFleet
  module. It lives on the control plane's internal network only; nothing publishes its port.
- **The SSH key** is the runner's own, made at its first start in its volume. The panel shows its public half; you
  add it to the new machine's `~/.ssh/authorized_keys` (one line to paste). No private key ever leaves the runner.
- **A freshly installed machine** (K24): instead of pasting the key, you type the password of its user in the form
  (and the sudo password when it differs). The runner hands it to `Add-NexusNode -Password`, which logs in once with
  it, puts the runner's key on the machine and sets up sudo without a password; after that the key is enough. The
  password goes from the browser over the panel's HTTPS to the orchestrator, then over the internal network to the
  runner. It is never stored, logged, put in a job or a log, and dropped when the job starts.
- **The agent's secrets** (`INTERNAL_API_TOKEN`, the broker user and password) are already in the control plane's
  `.env`. The runner gets them from its environment, as the orchestrator does. Nobody types or copies them.
- **The API token**: the orchestrator mints an `nxi_` token for the administrator who pressed the button, with the
  scopes `write` and `admin` and an expiry of 20 minutes, hands it to the job, and revokes it when the job is done.
  So every change NexusFleet makes is in the panel's log under that person's name, and there is no long-lived
  token for the runner at all.

## The runner's HTTP API (the contract)

Base URL inside the compose network: `http://nexusfleet-runner:9500`. Every route except `/health` needs
`Authorization: Bearer <INTERNAL_API_TOKEN>`; anything else answers `401`. Bodies are JSON.

| Route | Answer |
|---|---|
| `GET /health` | `200 {"ok": true}` |
| `GET /ssh-key` | `200 {"publicKey": "ssh-ed25519 AAAA... nexusfleet-runner"}` |
| `POST /jobs` | Body `{address, user, port?, name?, location?, apiToken, password?, sudoPassword?}`. `202 {"id": "<job id>", "state": "queued"}`; `400 {"error": "...", "problems": ["..."]}` when a field is wrong (the same rules as `Import-NexusInventory`) |
| `GET /jobs/{id}` | `200 {id, state, address, name, createdAt, startedAt, finishedAt, results, log, progress, error}`; `404` for an unknown id |

- `state`: `queued`, `running`, `succeeded` (every host's `Success` is true), `failed`.
- `results`: the `NexusFleet.InstallResult` objects of `Add-NexusNode`, as JSON (`Host`, `Success`, `Changed`,
  `Step`, `Error`, and the steps with their outcome).
- `log`: the lines of the host's log file of that run (already without secrets: `Write-NexusLog` redacts them),
  **also while the job runs**, so the panel can show what NexusFleet is doing.
- `progress`: `{at, step, message}` of the newest log line while the job runs (e.g. step `Docker`,
  `applying: Docker Engine installed and running`), or `null` before the first line.
- One job runs at a time; the others wait in order. A job that runs longer than 15 minutes is stopped and fails
  with a `Fix:` sentence, so one hung host cannot block the queue (15 stays under the token's 20 minutes; a job that
  waited long behind another may still find its token expired, and then fails at `Connect-NexusInfra` with a 401). Jobs live in memory: a restarted runner forgets
  them, and only the last 50 finished jobs are kept.
- The `apiToken`, `password` and `sudoPassword` are never written anywhere: not in the job, not in a log, not in an
  answer. They stay next to the job in memory and are dropped once it has started.

## The runner's environment

| Variable | What |
|---|---|
| `INTERNAL_API_TOKEN` | The control plane's shared secret: the runner checks callers with it, and the agents get it |
| `NEXUSFLEET_PANEL_URL` | How the runner reaches the API inside the network, e.g. `http://orchestrator:9200` |
| `NEXUSFLEET_BROKER_HOST` / `BROKER_PORT` | How a **node** reaches the broker: the address in `BROKER_BIND`, or the control plane's public address |
| `RABBITMQ_USER` / `RABBITMQ_PASS` | The broker user of the agents |
| `NEXUSFLEET_AGENT_IMAGE` (optional) | The agent image the nodes run, when it is not NexusFleet's default (a lab built from a NexusInfra branch) |
| `NEXUSFLEET_ALLOW_FROM` (optional) | The IP addresses NexusInfra calls the agents from, separated by commas. Default: worked out from `NEXUSFLEET_BROKER_HOST` (K54) |

`NEXUSFLEET_PANEL_URL` is plain HTTP on the internal network, so the runner's config allows that
(`Api.AllowUnencryptedHttp`); the traffic never leaves the control plane's machine.

## On the NexusInfra side (`fleet-support:` commits, one line each in [nexusinfra-wijzigingen.md](nexusinfra-wijzigingen.md))

- Compose: the service `nexusfleet-runner` in the profile `fleet` (opt-in), with a volume for its key.
- Orchestrator: `GET /nodes/install/ssh-key`, `POST /nodes/install`, `GET /nodes/install/{jobId}`, all for platform
  administrators; the short-lived token; the feature `fleet-install` in `GET /config` when `FLEET_RUNNER_URL` is set.
- Dashboard: when the feature is on, the "New node" form asks for address, SSH user and port, shows the runner's key
  with a copy button, and follows the job until the node is healthy or the error is shown with its `Fix:` sentence.
  Without the feature the form stays as it is.

## How it is tested

- `tests/runner/`: every function of the runner, without a network (routes, queue, time-out, secrets beside the job).
- CI's build job builds the runner image and checks `/health` and `/ssh-key`.
- End to end, in CI's job `Panel install` and locally with the node lab
  ([lab/node-lab/README.md](../lab/node-lab/README.md#the-panels-new-node-button--withrunner)): NexusInfra built from
  the branch with the fleet install, the runner built from this repository, and a fresh host with only a password.
  `lab/node-lab/Test-NexusPanelInstall.ps1` presses the button through the API, as the signed-in lab admin.

## What this is not

Not monitoring, not a dashboard of NexusFleet runs (that is the Final Work's side), and not a second install path:
`Add-NexusNode` is the only thing the runner calls.
