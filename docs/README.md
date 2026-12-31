# Documentation

## For users (English)

| Document | What it covers |
|---|---|
| [getting-started.md](getting-started.md) | Start here: your first node on an Azure VM with the guided setup (`Start-NexusFleetSetup`), one path |
| [deployment.md](deployment.md) | Where NexusFleet runs (your PC or the NexusInfra server) and how it reaches machines on the same LAN, in another datacenter or in Azure, with a jump host and without a VPN |
| [user-guide.md](user-guide.md) | From a fresh admin machine to a fleet of healthy nodes: requirements, install, every cmdlet with examples, logs |
| [inventory.md](inventory.md) | The inventory format: every field, its rule, the checks |
| [configuration.md](configuration.md) | Every configuration key: default, rule and meaning; local overrides |
| [security.md](security.md) | The secrets and where they go, the API token over HTTP, SSH host keys, the network |
| [troubleshooting.md](troubleshooting.md) | Every error and failed check, with its cause and fix |
| `Get-Help about_NexusFleet` | The overview, in the shell |
| `Get-Help about_NexusFleet_Inventory` | The fields of an inventory file, in the shell |
| `Get-Help about_NexusFleet_Troubleshooting` | Finding out what went wrong, in the shell |
| `Get-Help <cmdlet> -Full` | The reference of each cmdlet |

## For developers (English)

| Document | What it covers |
|---|---|
| [architecture.md](architecture.md) | The parts, the contracts (step, transport, step context) and the data flow |
| [connectors.md](connectors.md) | The connector contract: what is platform-specific, the platform operations, the steps per platform, how to write a connector |
| [panel-integration.md](panel-integration.md) | the panel's "New node" button runs NexusFleet through the `nexusfleet-runner` container; its HTTP contract (K22) |
| [agent-link.md](agent-link.md) | Design of `reach: outbound`: agents that connect to the control plane themselves (with NexusInfra #416) |
| [development.md](development.md) | Setup, layout, conventions, workflow, adding a step or a cmdlet, building and releasing |
| [testing.md](testing.md) | The kinds of tests, how to run them, the labs, what CI shows |
| [../lab/README.md](../lab/README.md) | The labs and the experiments |
| [../lab/demo/README.md](../lab/demo/README.md) | Preparing lab VMs and running the measured demo |

## Course documents (Dutch)

These belong to the school project (System Automation & Scripting, EhB) and are written in Dutch.

| Document | What it is |
|---|---|
| [projectvoorstel.md](projectvoorstel.md) | The approved project proposal |
| [ontwerpkeuzes.md](ontwerpkeuzes.md) | Design decisions and the results of the experiments |
| [nexusinfra-wijzigingen.md](nexusinfra-wijzigingen.md) | Changes made in NexusInfra for this module |
| [verbeterplan.md](verbeterplan.md) | The usability plan after the first demo on the lab VMs, and the approved connectors extra |
| [draaiboek.md](draaiboek.md) | The script to test and demonstrate everything, also for Claude Code on Tom's own machine |
| [leerlogboek.md](leerlogboek.md) | Tom's learning log |
| [uitleg/](uitleg/README.md) | Explanations per topic, written by Claude Code as study material |
