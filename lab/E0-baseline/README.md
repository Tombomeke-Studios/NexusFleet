# E0 — the baseline: one node by hand, against NexusFleet

The proposal promises a measurement: the manual procedure against the automated one (`docs/projectvoorstel.md`,
"Argumentatie per onderdeel", Analyse). This folder holds the protocol. The results go into `docs/ontwerpkeuzes.md`
(E0, Dutch), and into the final report.

## What is compared

| Run | What | How it is timed |
|---|---|---|
| **A. By hand** | One node, following NexusInfra's own guide (`docs/images.md`, "Adding a machine"), without NexusFleet | A stopwatch, per step (table below) |
| **B. NexusFleet before the usability work** | The first lab-VM demo of 2026-12-04 | Not repeatable: write down what you remember (roughly how long, where you got stuck). The friction points F1–F14 are in [docs/verbeterplan.md](../../docs/verbeterplan.md) |
| **C. NexusFleet now** | The same VMs, restored to their snapshot `fresh` | `./lab/demo/Invoke-NexusDemo.ps1` times every phase itself; the simple path with `Measure-Command` (below) |

**One node by hand is enough.** The manual work per node is the same each time, so N nodes by hand take about N
times A (say so in the report: it is an estimate, not a measurement). NexusFleet does the nodes in parallel, so C
for three nodes is the honest comparison with 3 × A.

## A. By hand

Start from a VM restored to `fresh` and a control plane where the broker is already reachable from the VMs (that part
is the same for both procedures and is not measured). Do only what the guide says, as someone who has the guide open
for the first time would. Start the stopwatch at the first step, and note each step's end time.

| # | Step | End time | Mistakes / what you had to look up |
|---|---|---|---|
| 1 | Log in on the VM over SSH | | |
| 2 | Install Docker (`apt-get install docker.io`, start it, check `docker info`) | | |
| 3 | Find the broker user and password and `INTERNAL_API_TOKEN` in the control plane's `.env` | | |
| 4 | Put the `docker run` command together: the name, `RABBITMQ_URL`, the token, `AGENT_URL`, the port, the two volumes, `--restart`, `--add-host` | | |
| 5 | Run it, and fix what fails | | |
| 6 | Give the node its name and location in the panel (or `POST /nodes`) | | |
| 7 | Check in the panel that the node is **healthy**, and that the orchestrator reaches the agent (open the node's disk view) | | |

Then answer, for the report:

- Which of the three options that fail silently (`--restart`, `-p 9100:9100`, the backups volume) did you forget at
  first, or would you have without the guide's warning?
- How would you know, a week later, what you typed on that host? (NexusFleet: the log per host.)
- What does a second, identical host cost? (Steps 1–7 again.)

## C. NexusFleet now

Restore the VMs to `fresh`, then:

```powershell
# The whole flow with times per phase (preflight, plan, install, second run, status):
./lab/demo/Invoke-NexusDemo.ps1 -InventoryPath <your inventory.json>

# Or the simple path for one host, timed:
Measure-Command { Add-NexusNode -Address <ip> -User fleet -KeyFile ~/.ssh/nexusfleet_lab -Confirm:$false }
```

The demo writes `summary.md` with the times to `lab/demo/results/<time>/`. Also note how many commands you typed and
whether you had to open a file or look something up.

## Who measures

You, at your keyboard. The baseline is the time a person needs, so a script or an AI that runs the steps measures
something else. The automated run (C) can be started by anyone, because it is the same commands either way.
