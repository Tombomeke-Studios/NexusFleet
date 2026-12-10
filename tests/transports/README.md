# tests/transports — tests for src/transports

| File | How |
|---|---|
| `Invoke-NexusHostCommand.Tests.ps1` | With `Invoke-NexusSshClient` mocked: the exact ssh arguments, validation of host and user names, secrets as stdin bytes, and how exit 255 and stderr are read |
| `Invoke-NexusSshClient.Tests.ps1` | `-AskPass`, with `ssh` mocked: the askpass variables exist only while ssh runs, an earlier value comes back, the program is removed, also after a failure |
| `New-NexusAskPassFile.Tests.ps1` | The program holds no password, prints the variable unchanged (also `&`, `%`, `$`, quotes), mode 700 on Linux/macOS |
| `Get-NexusSshProxyCommand.Tests.ps1` | The jump's ssh never asks, quotes paths with spaces, doubles `%`, refuses `"` `$` and backticks |
| `Get-NexusSshPath.Tests.ps1` | The full path of ssh, and the fix when there is none |
| `Invoke-NexusHostCommand.LocalSsh.Tests.ps1` | Tag `LocalSsh`, every OS in CI: the real ssh runs the ProxyCommand (a key path with a space) and fails on the closed jump port, not on starting a program |
| `Invoke-NexusHostCommand.Integration.Tests.ps1` | Against the E1 lab container with the real `ssh` (tag `Integration`). Covers: a command with its output and exit code, a failing command, `sudo`, one and several secrets over stdin that arrive byte for byte, and a refused key that never waits for input; and through the container as its own jump host: a command, a secret, the host key under its alias, a refused jump user |

The integration file is the only proof that the wrapper around `ssh` really works. A mock of a native program cannot
see what is piped into it.
