# tests/utils — tests for src/utils

| File | What it proves |
|---|---|
| `Get-NexusConfig.Tests.ps1`, `Merge-NexusHashtable.Tests.ps1` | Reading and merging the config (defaults, user settings, local override, in that order), warnings for unknown keys, every problem reported at once |
| `Initialize-NexusRunContext.Tests.ps1` | The RunId, the log folder (also under `-WhatIf`), `Log.Directory`, and removing old runs without ever touching anything else |
| `Write-NexusLog.Tests.ps1` | The line format, one file per host, redaction (longest secret first, `nxi_` tokens), and a warning instead of an error when the file cannot be written |
| `Get-NexusUserFolder.Tests.ps1` | The user folder per OS, and `NEXUSFLEET_HOME` |
| `NexusStoredToken.Tests.ps1` | Storing and reading secrets in a file (round trip, never readable on Windows) and with SecretManagement, the choice per OS (`Get-NexusSecretStore`), and clear errors when something is missing |
| `Assert-NexusBrokerUrl.Tests.ps1` | Every refused broker URL with its reason, a warning for another host, and never a secret in the error |
| `Read-NexusAnswer.Tests.ps1` | The question as the prompt, the default, a hidden answer as a SecureString, and redirected input: a secret read without Read-Host, `NexusFleet.InputEnded` at the end of the input |
| `Get-NexusSession.Tests.ps1` | The error when you are not connected |
| `Get-NexusSshParameter.Tests.ps1`, `Get-NexusApiParameter.Tests.ps1` | The splats for ssh and the API |
| `Get-NexusSshKey.Tests.ps1` | NexusFleet's own key made once (the real `ssh-keygen`), a given key's `.pub`, one derived with `ssh-keygen -y`, and a wrong `.pub` |
| `Get-NexusAgentLinkUrl.Tests.ps1` | The link URL derived from the panel address, or the one from the config |
| `ConvertTo-NexusBrokerUrl.Tests.ps1` | The URL from its parts: encoding, IPv6 brackets, never plain text out |
| `Get-NexusNodeName.Tests.ps1` | The default node name: lowercase, dashes, at most 63 characters |
| `Write-NexusSetupMessage.Tests.ps1` | Text to the information stream, never to the output |
| `Test-NexusSetupRequirement.Tests.ps1` | An old PowerShell and a missing ssh client fail, with the fix per OS |
| `Test-NexusInteractive.Tests.ps1` | False with redirected input; not tied to the PowerShell host (#227) |
| `Test-NexusInputRedirected.Tests.ps1` | It answers what the console says |
| `Read-NexusInputLine.Tests.ps1` | It reads the console's input line by line, `$null` at the end |
| `Test-NexusSecretStorage.Tests.ps1` | File store, a vault, no vault, no SecretManagement |
| `Read-NexusSetupField.Tests.ps1` | A wrong answer per field shows the inventory's rule and is asked again; a port comes back as a number |
| `Read-NexusSetupHost.Tests.ps1` | Every answer in the entry, the previous host's defaults, the key file, and a host entered twice |
| `ConvertTo-NexusShellArgument.Tests.ps1` | Quoting for bash, including quotes inside the value |
| `ConvertFrom-NexusFactLine.Tests.ps1` | `key=value` answers: an `=` in the value, Windows line endings, empty lines |
| `Get-NexusUrlPassword.Tests.ps1` | The password from a broker URL, encoded or missing, and a text that is no URL |
| `ConvertFrom-NexusEnvFile.Tests.ps1` | The installer's `.env`, an `=` in a value, quotes, `export`, Windows line endings, a key twice |
| `Get-NexusControlPlaneSecret.Tests.ps1` | A local `.env`, `BROKER_PORT`, the exact ssh command (path quoted, `cat` then `sudo -n cat`), and each error with its `Fix:` |
| `Get-NexusAgentSecret.Tests.ps1` | The order: given, stored, `.env`; only "nothing stored" falls through, a failing vault never does |
| `Invoke-NexusHostLoop.Tests.ps1` | The shared loop: one after the other with mocks, and in real runspaces. A failing host still gets a result, and the internal marker never leaks out |
| `Save-NexusUserConfig.Tests.ps1` | The `.psd1` writer reads back unchanged; settings are added without losing the others |
| `ConvertTo-NexusHostList.Tests.ps1` | Hashtables in, hosts and every problem out (the rules themselves: `Import-NexusInventory.Tests.ps1`) |
| `ConvertFrom-NexusJumpHost.Tests.ps1` | Every form of a jump host, and the texts that are not one |
| `Save-NexusUserInventory.Tests.ps1` | Jump host and key recorded; the same private address behind another jump host kept |
| `Get-NexusPublicUrl.Tests.ps1` | The session's public address, else the address connected to |
| `Read-NexusLocalFile.Tests.ps1` | A readable file without sudo; a root-only file with `sudo -n cat`; nothing without sudo |
| `Test-NexusAddressRange.Tests.ps1` | Addresses and CIDR ranges pass; names, spaces, numbers out of range and bad prefixes do not |
| `ConvertTo-NexusCaddyfile.Tests.ps1` | The Caddyfile: listener, allowlist, abort, target, Linux line endings, the same text every time |
| `Get-NexusAgentProxyHash.Tests.ps1` | The hash equals that of the file's bytes, and changes with the allowlist or the port |
| `Get-NexusAgentPort.Tests.ps1` | The agent's port with the proxy off, the proxy's port with it on |
| `Get-NexusAgentScheme.Tests.ps1` | `https` only with the proxy and TLS both on |
| `NexusCertificate.Tests.ps1` | The CA (made once, P-256, 10 years, may only sign; its key protected and never overwritten) and node certificates (IP or DNS SAN, server only, own key, never longer than the CA; checked for CA, address and renewal), with real .NET crypto |
| `Test-NexusLoopbackHost.Tests.ps1` | localhost, 127.x and ::1 are this computer; other names and addresses are not |
| `Resolve-NexusServerList.Tests.ps1` | Servers from the pipeline as they are, an empty pipeline as none, else the platform's servers with the filters |
| `Get-NexusExpiredBackup.Tests.ps1` | `KeepLast`, `KeepDays`, both, no policy, and the newest backup always kept |
| `Format-NexusRetention.Tests.ps1` | A policy in words |
| `ConvertTo-NexusUtcTime.Tests.ps1` | ISO-8601 text, a local `[datetime]`, nothing |
| `Set-NexusSetupProtection.Tests.ps1` | The setup's question about encryption: yes, later, on the server itself (K55), and the settings it saves |
| `Add-NexusLogSecret.Tests.ps1` | A secret added during the run, also by many runspaces at once |
