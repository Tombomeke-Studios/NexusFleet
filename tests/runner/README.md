# tests/runner — tests for runner/

The runner (`runner/`, the prototype behind the panel's "New node" button, K22) is not part of the module, but it is
tested the same way: every function directly, without a server or a network.

| File | Notable cases |
|---|---|
| `NexusFleetRunner.Tests.ps1` | Every missing environment variable named at once; the broker URL with an encoded password; the key made only once; each route with and without the token; a job's API token never in what `GET /jobs/<id>` shows; one job at a time with real thread jobs; a failed host, or a thread without a result, gives `failed`; the install connects with the job's token and calls `Add-NexusNode` with the runner's key and the agent secrets, and never throws |

The CI build job also builds the image and checks that the container answers `/health` and `/ssh-key`.
