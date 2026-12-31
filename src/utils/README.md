# src/utils — shared helpers

Small internal functions the rest of the module builds on. None is exported.

| File | What it does |
|---|---|
| **Configuration** | |
| `Get-NexusUserFolder.ps1` | The folder of your user account for settings, secrets and logs (`%APPDATA%\NexusFleet`, `~/.config/nexusfleet`, or `NEXUSFLEET_HOME`; K19) |
| `Get-NexusConfig.ps1` | Reads `config/nexusinfra.psd1`, your `config.psd1` in the user folder and `nexusinfra.local.psd1` (or `NEXUSFLEET_CONFIG`), checks every value against a rule, and reports every problem at once |
| `Save-NexusUserConfig.ps1`, `ConvertTo-NexusPsd1.ps1` | Writes settings (e.g. the remembered panel address) into `config.psd1` of the user folder, keeping the rest; a small `.psd1` writer |
| `Copy-NexusHashtable.ps1` | A copy of a table whose keys are found in any upper and lower case (a table from JSON is case-sensitive) |
| `Merge-NexusHashtable.ps1` | Puts your local config over the default (a deep merge). Warns about unknown keys, which are usually a typo |
| **Runs and logging** | |
| `Initialize-NexusRunContext.ps1` | Starts a run: a RunId, its log folder (`Log.Directory`), removing old runs (`Log.KeepRuns`), and the secrets to hide |
| `Add-NexusLogSecret.ps1` | Adds a secret that only appears during the run (a link token) to the run context, under a lock: the hosts share it |
| `Write-NexusLog.ps1` | One line per event, one file per host plus `run.log`. Secrets become `***`, longest first. A write that fails gives a warning, never an error |
| **Containers on a host** | |
| `Get-NexusContainerUndoScript.ps1` | The bash lines with which a Rollback removes only the container this installation started, and brings the old one back |
| **The connection and secrets** | |
| `Get-NexusSession.ps1` | The connection of `Connect-NexusInfra`, or the error `NexusFleet.NotConnected` |
| `Get-NexusSecretStore.ps1` | Where secrets are kept on this machine (`Secrets.Store`): a DPAPI file on Windows, SecretManagement on Linux and macOS (K20) |
| `Get-NexusStoredToken.ps1`, `Save-NexusStoredToken.ps1` | The only two functions that read and store secrets, in a file or with SecretManagement, with clear errors when something is missing |
| `Assert-NexusBrokerUrl.ps1` | Checks the broker URL before any host is touched (scheme, user, password, no `<` `>`), without ever showing it |
| `ConvertFrom-NexusJumpHost.ps1` | Splits a jump host `[user@]host[:port]` (IPv6 in brackets) into user, address and port; `$null` when it is not one (K25) |
| **Asking the user** | |
| `Read-NexusAnswer.ps1` | The only caller of `Read-Host`: one question, with a default, hidden for a secret, or one of a few choices (`-Choice`: a menu in a terminal, else word or first letter) — the seam the tests mock |
| `Set-NexusSetupProtection.ps1` | The guided setup's question about encryption (K52): writes the files for the NexusInfra server, saves the settings and returns the config read again |
| `Install-NexusSetupServerFile.ps1`, `Wait-NexusPanel.ps1` | Offers to put those files on the server over ssh (K55), and waits until the panel answers again |
| `Get-NexusServerFileCommand.ps1` | The two commands to do that by hand, as text |
| `Get-NexusUrlPassword.ps1` | The password inside the broker URL, so the log can hide it on its own too |
| **Hosts** | |
| `Save-NexusUserInventory.ps1` | Records hosts that `Add-NexusNode` installed in `inventory.json` of the user folder (K21) |
| `ConvertTo-NexusHostList.ps1` | Checks host entries and makes `NexusFleet.Host` objects, with every problem named (jump hosts included); shared by `Import-NexusInventory` and `Add-NexusNode` |
| `Get-NexusDefaultAgentUrl.ps1` | The `agentUrl` of a host without one of its own, with brackets around an IPv6 address |
| `Get-NexusPublicUrl.ps1` | The panel address nodes are told: the session's `PublicUrl` (NexusInfra's public address when connected on localhost), else `BaseUrl` (K25) |
| `Read-NexusLocalFile.ps1` | Reads a file on this computer, on Linux/macOS with `sudo -n cat` when only root may read it (NexusInfra's `.env` on the control plane, K25) |
| `Test-NexusAddressRange.ps1` | Whether a text is exactly one IP address or CIDR range (the entries of `Agent.Proxy.AllowFrom`, K33) |
| `ConvertTo-NexusCaddyfile.ps1` | The agent proxy's Caddyfile: only the allowlist reaches `127.0.0.1:<agent port>`, every other connection is closed (K33) |
| `Get-NexusAgentProxyHash.ps1` | The SHA-256 of that Caddyfile, which the step AgentProxy compares with the label and the file on the host |
| `Get-NexusAgentPort.ps1` | The port the control plane calls the agent on: `Agent.Proxy.Port` with the proxy on, else `Agent.Port`; used for a host's default agentUrl |
| `Get-NexusAgentScheme.ps1` | `https` when the agent proxy does TLS (K34), else `http`: the scheme of a host's default agentUrl |
| `Get-NexusCertificateAuthority.ps1` | The NexusFleet CA's certificate from `tls/` in the user folder; `-Create` makes the CA once (ECDSA P-256, 10 years, .NET `CertificateRequest`) |
| `Save-NexusCaKey.ps1`, `Get-NexusCaKey.ps1` | The only two that know where the CA's private key lives (K43): DPAPI file on Windows, mode `600` file on Linux and macOS (refused when others may read it) |
| `New-NexusNodeCertificate.ps1` | A certificate and key for one node's agent proxy, signed by the CA, with the agentUrl's address as SAN |
| `Test-NexusNodeCertificate.ps1` | Checks a certificate as the orchestrator would: signed by this CA, for that address, not too close to its end |
| `Test-NexusLoopbackHost.ps1` | Whether an address is this computer's own (localhost, 127.x, ::1): never valid for the broker or the agent link a node gets (K25) |
| `Resolve-NexusAddress.ps1` | The IP addresses of a name, IPv4 first; nothing when it is unknown |
| **Talking to hosts** | |
| `Get-NexusSshParameter.ps1` | The ssh settings of one host (from the inventory and the config), as a splat for `Invoke-NexusHostCommand` |
| `Get-NexusSshKey.ps1` | The key put on a fresh host (K24): the given key file and its public key, or NexusFleet's own key `ssh/nexusfleet_ed25519` in the user folder, made with `ssh-keygen` the first time |
| `Get-NexusApiParameter.ps1` | The connection settings of the session, as a splat for `Invoke-NexusApi` |
| `Get-NexusAgentLinkUrl.ps1` | The WebSocket URL an outbound agent dials: `Agent.Link.Url`, or the panel address as `ws(s)://` plus `Agent.Link.Path` |
| `ConvertTo-NexusBrokerUrl.ps1` | Builds the broker URL from user, password, host and port, encoded, as a SecureString; shared by `Set-NexusAgentSecret` and `Start-NexusFleetSetup` |
| `Get-NexusNodeName.ps1` | The default node name for an address (`node-20-31-4-5`); shared by `Add-NexusNode` and `Start-NexusFleetSetup` |
| `Write-NexusSetupMessage.ps1` | The guided setup's one way to show text to a person (information stream); mocked in tests |
| `Test-NexusSetupRequirement.ps1` | PowerShell 7.6+ and an ssh client, each with a `Fix:` for this OS |
| `Test-NexusInteractive.ps1` | Can someone answer a question here? A user session and input not redirected, in any terminal (also VS Code's). `Add-NexusNode` only asks for a password when it can |
| `Test-NexusInputRedirected.ps1` | Does the input come from a pipe or a file? A seam around `[Console]::IsInputRedirected` for `Read-NexusAnswer` and `Test-NexusInteractive` |
| `Read-NexusInputLine.ps1` | One line of redirected input, not shown: how `Read-NexusAnswer` reads a secret from a pipe or file (#226) |
| `Test-NexusSecretStorage.ps1` | Can a secret be stored right now (file store, or SecretManagement with a vault)? The wizard only offers to store then |
| `Connect-NexusSetupPanel.ps1` | Asks the panel's address and token until the connection works; the setup's step 2 and the menu's Connect |
| `Get-NexusSetupSecret.ps1` | The setup's step 3: the agent's secrets from the `.env`, or typed; hidden from the log |
| `Confirm-NexusSetupHost.ps1` | Part of the setup's step 4: checks one machine until it passes or is skipped, and prepares a fresh one (K24) |
| `Read-NexusSetupField.ps1` | Asks one host field until it passes the inventory's rules (`ConvertTo-NexusHostList`) |
| `Read-NexusSetupHost.ps1` | Asks one host for the guided setup and checks it against the hosts entered before |
| `ConvertTo-NexusShellArgument.ps1` | Single-quotes a value for bash, so no value can break out of a remote command |
| `ConvertFrom-NexusFactLine.ps1` | Reads the `key=value` lines a host prints into a hashtable |
| **The per-host loop** | |
| `ConvertFrom-NexusEnvFile.ps1` | The text of a `.env` file as a hashtable: comments and `export` skipped, one pair of quotes taken off |
| `Get-NexusControlPlaneSecret.ps1` | The agent's values from NexusInfra's own `.env` (K23), on this computer or on the control plane over ssh; each failure with a `Fix:` |
| `Get-NexusAgentSecret.ps1` | Where a run's agent secrets come from: parameters, else stored by `Set-NexusAgentSecret`, else the `.env` |
| `Write-NexusProgress.ps1` | A host notes what it is busy with, in the run context all runspaces share; the live board reads it |
| `Invoke-NexusHostLoop.ps1` | Runs a per-host function for every host, one after the other or in parallel. In parallel, the module is loaded in each runspace. It shows a live board in a terminal, else PowerShell's progress bar, and every host gets a result, also when its work fails |
| `Resolve-NexusServerList.ps1` | The servers a backup cmdlet works on: those from the pipeline (an empty pipeline is none), else the connector's `GetServers` with the filters |
| `Get-NexusExpiredBackup.ps1` | The backups a retention policy no longer keeps (NexusInfra's rule: both limits, the newest always kept); only to report (K31) |
| `Format-NexusRetention.ps1` | A retention policy in words: `keep the last 7, at most 30 days` |
| `ConvertTo-NexusUtcTime.ps1` | A time from the API (a `[datetime]` or ISO-8601 text) as UTC, or `$null` |

Tests: [`tests/utils/`](../../tests/utils/README.md). The design of the loop and of the logging:
[docs/architecture.md](../../docs/architecture.md).
