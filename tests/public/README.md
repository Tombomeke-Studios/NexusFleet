# tests/public — tests for the cmdlets

Most cmdlets have up to three test files, from fast to real:

| Kind | Example | How |
|---|---|---|
| `<Cmdlet>.Tests.ps1` | `Install-NexusNode.Tests.ps1`, `Test-NexusHost.Tests.ps1`, `Get-NexusFleetStatus.Tests.ps1`, `Remove-NexusNode.Tests.ps1`, `Connect-NexusInfra.Tests.ps1` | With `-ThrottleLimit 1`, so the hosts run in this runspace and the mocks work |
| `<Cmdlet>.LocalSsh.Tests.ps1` | `Test-NexusHost.LocalSsh.Tests.ps1`, `Install-NexusNode.LocalSsh.Tests.ps1`, `Get-NexusFleetStatus.LocalSsh.Tests.ps1` | The real parallel path with the real `ssh` against closed loopback ports. Every host must get its own result from a real runspace, and the logs must be written from there |
| `<Cmdlet>.Integration.Tests.ps1` | `Install-NexusNode.Integration.Tests.ps1`, `Test-NexusHost.Integration.Tests.ps1`, `Get-NexusFleetStatus.Integration.Tests.ps1` | Against the labs in Docker: a real NexusInfra and fresh Ubuntu hosts. The three MVP criteria are tested here |

Plus:

| File | What it proves |
|---|---|
| `Connect-NexusFleet.Tests.ps1` | The platform from `-Platform` or the config, `NexusFleet.PlatformMismatch`, a platform without `Connect`, and `Connect-NexusInfra` as the short form |
| `Connect-NexusInfra.LocalHttp.Tests.ps1` | The connection against a real local HTTP server, which a mock of `Invoke-RestMethod` cannot replace |
| `Import-NexusInventory.Tests.ps1` | Every field rule of the inventory, defaults, duplicates, and every problem reported at once |
| `ProtectedByDefault.Tests.ps1` | What a user gets without any setting (K54): the port closed, TLS when NexusInfra can, and everything undone when the address was wrong |
| `Install-NexusNode.BrokerTls.Integration.Tests.ps1` | TLS to the broker (K53): the broker itself says whether the connection is encrypted; a certificate for another address is refused |
| `Install-NexusNode.BrokerUser.Integration.Tests.ps1` | A broker user per node (K45, K51) in the real broker: its exact rights, and gone after the removal |
| `Install-NexusNode.Outbound.Integration.Tests.ps1` | The outbound host of the node lab (`reach: outbound`). With a control plane that has the agent link: a healthy node with no open port, controlled over the link, and a second run that changes nothing. Without it (0.4.0): `Test-NexusHost` refuses the host on `AgentLink`. Which part runs is decided when Pester discovers the tests, so it never skips while the lab runs |
| `Install-NexusNode.Proxy.Integration.Tests.ps1` | The agent proxy (K33) on node-lab2 with the orchestrator as the only allowed address: from node-lab1 port 9100 refuses and the proxy closes the connection, while NexusInfra still controls the node and the agent answers on the host itself; a second run changes nothing; turned off again the proxy is gone and 9100 answers |
| `Install-NexusNode.Tls.Integration.Tests.ps1` | TLS to the agent proxy (K34) on node-lab2: NexusInfra controls the node over https (AgentReachable, healthy, agentUrl https), the orchestrator's own Node fetch trusts the certificate through `NODE_EXTRA_CA_CERTS` and gets no agent over plain http, the key has mode 600, a second run changes nothing; TLS off gives http back and leaves no key, then the proxy is turned off |
| `Export-NexusFleetCertificate.Tests.ps1` | The CA is made the first time and only its public certificate is written; the same CA every time; nothing with `-WhatIf` |
| `Get-NexusServer.Tests.ps1` | Every page is read, the filters reach NexusInfra escaped, nothing but GET is sent, and a platform without servers gives `NexusFleet.OperationNotSupported` |
| `Invoke-NexusFleetAction.Tests.ps1` | Batches of at most 100, a result per server, a failed batch that does not stop the next, and `-WhatIf` sending nothing |
| `FakeBackupPlatform.ps1` | Not a test file: the fake platform the backup tests share. It stands in for `Invoke-NexusPlatformOperation` (three servers, two backups each, a policy per server, a server that fails on request) |
| `Get-NexusBackup.Tests.ps1`, `Backup-NexusFleet.Tests.ps1` | Every server or the pipeline's (an empty pipeline is none), only running servers without input, a failing server that does not stop the others, a time-out's hint, a failed off-site copy, `-WhatIf` |
| `Backup-NexusFleet.Integration.Tests.ps1` | The four backup cmdlets against the lab's real NexusInfra (which runs no servers): nothing to do fails nothing, and a server it does not know gets its own 404 from each cmdlet |
| `Test-NexusBackupRetention.Tests.ps1`, `Set-NexusBackupRetention.Tests.ps1` | The policy from the parameters or the config, no policy refused, a second run that changes nothing, `-WhatIf` with the number that would go, a failing server |
| `Remove-NexusNode.Integration.Tests.ps1` | Removal in the node lab: the plan, the nodes gone and staying gone, a second run that changes nothing, one failing host; plus `Get-NexusServer` and `Invoke-NexusFleetAction` against a real NexusInfra |
| `Update-NexusNode.Tests.ps1` | The rolling part (per-node work mocked): one node after the other, the stop at the first failure, `-WhatIf`, the server mode from the config, the secrets passed on, only for NexusInfra |
| `Update-NexusNode.Integration.Tests.ps1` | In the node lab: every agent recreated and every node healthy and undrained after a rolling run; a drained node skipped; a host that is not a node stops the run before the next node |
| `Sync-NexusFleet.Tests.ps1` | Drift against the fake fleet: a changed label, a missing agent, an unmanaged node, a host that cannot be compared; `-WhatIf` changes nothing and the repair touches only what drifted |
| `Sync-NexusFleet.Integration.Tests.ps1` | In the node lab: a label changed through the API and an agent removed on the host are reported, repaired, and gone on the next run |
| `Show-NexusFleet.Tests.ps1` | The menus with the choices fed per menu: plan before every change, no as the default, only the marked machines, errors that keep the menu open, no connection, Portainer |
| `Start-NexusFleetSetup.Tests.ps1` | The whole wizard with every cmdlet it calls mocked and the answers fed per question: the happy path, a failed check retried or skipped, a wrong token retried or stopped, cancelling at the plan, invalid answers asked again, no secret storage, a missing requirement |
| `Add-NexusNode.Tests.ps1` | Through `Install-NexusNode` on the fake fleet: the node name, the recorded user inventory (updated, kept, never a failed host, nothing with `-WhatIf`), and every invalid host refused before anything is touched |
| `Set-NexusAgentSecret.Tests.ps1` | No question when every parameter is given, only the missing ones otherwise; the URL built and encoded; an empty secret or an example's `< >` refused; `-WhatIf`; no secret in output or log |
| `RunLog.Tests.ps1` | One command, one log folder (#245): Add, Sync and Update with the cmdlets they call, Get-NexusServer and Export logged, the setup's text as its log; Initialize-NexusRunContext not mocked |
| `Scale.Tests.ps1` | Generated inventories of 50 and 100 hosts, some unreachable and some failing. Exactly one correct result per host, and no crash |

The integration tests skip themselves without a running lab. In CI a skip fails the job, because there the labs are
always started first.
