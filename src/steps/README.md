# src/steps — the installation steps

The steps every platform uses. One file per step; each file calls `Register-NexusStep` once when the module loads.
The steps that belong to one platform live in its connector folder, `src/connectors/<Name>/` (K15,
[docs/connectors.md](../../docs/connectors.md)). `Install-NexusNode` runs the steps here plus those of the platform
the config chooses (`Platform`), in the order of their `Order` number.

| Order | File | Ensures | Rollback |
|---|---|---|---|
| 10 | `Docker.ps1` | Docker is installed and running: Ubuntu's `docker.io`, waiting for a busy apt, with or without systemd | removes the package, but only when this run installed it |

## Writing a step

Every step has three parts:

- **`Test`** returns `$true` when the host is already in order. It never changes anything, because `-WhatIf` runs
  only the Tests.
- **`Apply`** makes the change, and throws when it fails.
- **`Rollback`** undoes `Apply`. It runs only when this run applied the step, and must be safe after an `Apply` that
  stopped halfway.

Leave gaps in the numbers (10, 20, 30) so a new step fits in between. Adding, replacing or removing a step means
adding, replacing or removing a file here. The runner, the cmdlet and `-WhatIf` pick the change up by themselves. A
template and the step context: [docs/development.md](../../docs/development.md#adding-an-installation-step).
Tests: [`tests/steps/`](../../tests/steps/README.md).
