# tests/steps — tests for src/steps

One test file per shared installation step (the steps of a platform are tested in `tests/connectors/<Name>/`). Each one covers the step's three parts:
- **Test:** true when the host is in order, false when it is not;
- **Apply:** the exact command or API call it sends, and what happens when that fails;
- **Rollback:** what it undoes, and what it must never touch.

| File | Notable cases |
|---|---|
| `Docker.Tests.ps1` | Docker present or not, an unreachable host, waiting for the apt lock, a host without systemd, and a failed `apt-get` with apt's reason in the error |

`TestStepContext.ps1` is not a test file but a shared helper. It builds a step context like
`Invoke-NexusHostInstall` does, with the real config, a fake host, a fake connection and fake secrets.
