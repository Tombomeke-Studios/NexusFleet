# Troubleshooting

Start with the result object. Every cmdlet that works per host returns `Step` (where it went wrong) and `Error`
(why, in plain words). `Install-NexusNode` also returns `Steps` (each step's outcome) and `Preflight` (the checks).
For more detail, open the host's log in `logs/<RunId>/<host>.log`, or add `-Verbose`.

```powershell
$results = $hosts | Install-NexusNode
$results | Where-Object { -not $_.Success } | Format-List Host, Step, Error
($results | Where-Object Host -EQ 'node-home02').Steps | Format-Table
```

## Connecting

| Message or error id | Cause | Fix |
|---|---|---|
| `NexusFleet.NotConnected`: "not connected to a NexusInfra panel" | `Install-NexusNode` or `Get-NexusFleetStatus` without a connection in this session | `Connect-NexusInfra` |
| `NexusApi.Unauthorized` (401) | The token is wrong, expired or revoked | Create a new token in the panel; `Connect-NexusInfra -Token $token -Save` (or remove the stored one, `secrets/NexusFleet-ApiToken.clixml` in your [user folder](configuration.md#your-user-folder), and run `Connect-NexusInfra` to be asked again) |
| `NexusFleet.NotPlatformAdmin` | The token's account is not `admin` or `owner` | Use a token of a platform administrator |
| `NexusFleet.TokenMissingAdminScope` | The token lacks the `admin` scope | Create a token with the scopes `write` and `admin` |
| `NexusApi.Forbidden` (403) on the first change | The token lacks the `write` scope | As above |
| `NexusApi.Unreachable`: "cannot reach the panel at ..." | Wrong `Api.BaseUrl`, the panel is down, or a firewall | Check the address (`Connect-NexusInfra -BaseUrl ...`, or your config); open it in a browser |
| `NexusApi.RateLimited` (429) | The gateway allows 50 requests/s per token. A GET is retried first; this error means it stayed full, usually with very many hosts at once | Lower `-ThrottleLimit`, or raise `Health.PollIntervalSeconds` |
| `NexusApi.UnencryptedNotAllowed` | `http://` to another machine | Use `https://`, or on a trusted lab network `Connect-NexusInfra -BaseUrl http://... -AllowUnencryptedHttp` |
| `NexusFleet.TokenEmpty` | Connect-NexusInfra asked for the token and nothing was typed | Run it again and paste the token (it is hidden while you type) |
| `NexusFleet.NoScreen` | `Show-NexusFleet` ran without a person at a terminal (input or output redirected, or `TERM=dumb`) | Run it in a normal terminal window; in a script, use the other cmdlets |
| `NexusFleet.AgentSecretMissing` | The agent's secrets were not given, not stored, and NexusFleet does not know where NexusInfra's `.env` is (from `Add-NexusNode`, `Install-NexusNode`) | The simplest: `Start-NexusFleetSetup` asks where the `.env` is and remembers it (or set `ControlPlane.EnvFile`, see [configuration.md](configuration.md)). Or `Set-NexusAgentSecret`, or pass `-RabbitMqUrl` and `-InternalApiToken` |
| `NexusFleet.InputEnded`: "No answer to ...: the input has ended" | A cmdlet asked a question while its input came from a pipe or a file, and the input had run out (a script, CI) | Run it in a terminal, or pass the value as a parameter (`Connect-NexusInfra -Token`, `Add-NexusNode -Password`) |
| `NexusFleet.SecretManagementMissing` / `TokenNotSaved` | Linux or macOS without SecretManagement or a vault (on Windows: the user folder cannot be written) | See [security.md](security.md#the-secret-store); or pass the secrets on every run |
| `NexusFleet.SecretFileUnsupported` | `Secrets.Store = 'File'` on Linux or macOS, where the file would not be encrypted | Set `Secrets.Store` to `Auto` or `SecretManagement` |
| Warning "... is remembered, but a local config file ... sets Api.BaseUrl" | `config/nexusinfra.local.psd1` (or `NEXUSFLEET_CONFIG`) wins over the remembered address | Remove `Api.BaseUrl` from that file |

## Preflight (`Test-NexusHost`, and the first step of `Install-NexusNode`)

Every failed check ends with a sentence that starts with `Fix:`: the short version of the table below.

| Step | Error | Fix |
|---|---|---|
| `Reachable` | "cannot reach ... over ssh: Connection refused / timed out" | Is the address and port right? Is sshd running? Is a firewall in between? `ssh -p <port> <user>@<address>` by hand. A machine with only a private address (another network, an Azure VM without a public IP) needs a `jumpHost` ([deployment.md](deployment.md#a-jump-host)) |
| `Reachable` | "channel 0: open failed: connect failed" or "Connection closed by UNKNOWN port 65535" (a host with a `jumpHost`) | The jump host let you in, but could not reach the machine: is `address` the private address **as the jump host sees it**, and is the port open from there? Check by hand: `ssh -J <jumpHost> -p <port> <user>@<address>` |
| `Reachable` | "Permission denied" from the jump host | The jump host refused your key. Give its key as `jumpKeyFile` (`-JumpKeyFile`) when it is not the host's `keyFile` |
| `SshAuth` | "the host refused the key for user ..." | Is the public key in `~/.ssh/authorized_keys` of that user? Is `keyFile` in the inventory right? A freshly installed machine: `Add-NexusNode` prepares it with the user's password ([user guide](user-guide.md#a-freshly-installed-machine)) |
| `OS` | "OS '...' is not supported" | NexusFleet supports Ubuntu (`Preflight.SupportedOs`) |
| `Sudo` | "... cannot use sudo without a password" | `Add-NexusNode` sets it up with the user's password; or add `<user> ALL=(ALL) NOPASSWD:ALL` in `/etc/sudoers.d/` |
| `DiskSpace` | "... MB free on /, at least ... MB needed" | Free up space, or lower `Preflight.MinDiskFreeMB` |
| `Broker` | "broker ...:5672 is not reachable from the host" | `Broker.Host` must be the broker **as the host sees it**. Is 5672 published on the control plane, and open on the network? |
| `Broker` | "Broker.Host is localhost, this computer's own address" | NexusFleet runs on the control plane and connected to `http://localhost:9400`, so the broker's address was taken from that. Set `PANEL_URL` in NexusInfra's `.env` and connect again (NexusInfra then gives its public address), connect with the panel's public address, or set `Broker.Host` in `config.psd1` of your user folder ([deployment.md](deployment.md#on-the-nexusinfra-server)) |
| `AgentLink` | "the agent link URL ... points to this computer's own address" | The same, for a host with `reach: outbound`: set `Agent.Link.Url`, or connect with the panel's public address |
| `AgentLink` | "the control plane does not support the agent link" | The host has `reach: outbound`, but `GET /config` of the connected NexusInfra lists no `agent-link` feature: it is older than the agent link. Upgrade it, or use `reach: direct` |
| `AgentLink` | "agent link ...:443 is not reachable from the host" | The outbound agent dials the gateway there. Is `Agent.Link.Url` (or `Api.BaseUrl`) the control plane **as the host reaches it**? Is the gateway's port forwarded, and does the host's network let it out? |

A changed host key is refused by ssh ("REMOTE HOST IDENTIFICATION HAS CHANGED"). If the host was really
reinstalled, remove its old line from your `known_hosts` (`ssh-keygen -R <address>`); otherwise, find out why the key
changed.

## Preparing a fresh machine (`Add-NexusNode`, the guided setup)

| Error | Fix |
|---|---|
| "the host refused the password for ..." | Check the user name and the password. The machine must allow password logins: `PasswordAuthentication yes` in `/etc/ssh/sshd_config` (the default on Ubuntu Server; cloud images turn it off, but those have a key already). Root may not log in with a password by default |
| "sudo refused: the sudo password is wrong, or ... may not use sudo at all" | Give the sudo password with `-SudoPassword` when it differs from the login password. The user must be allowed to use sudo at all (on Ubuntu: the user made during the installation is in the group `sudo`) |
| "sudo is not installed; log in as root once to prepare this host" | A minimal image without sudo: run Add-NexusNode once with `-User root`, which installs sudo |
| "Vault ... requires a password" when NexusFleet starts (Windows) | Nothing is stored in your user folder yet, so NexusFleet looks in a SecretManagement vault of earlier. Do not need it? Press Ctrl+C, and put `Secrets = @{ Store = 'File' }` in the `config.psd1` of your [user folder](configuration.md#your-user-folder) |
| The password prompt never comes, ssh says "Permission denied" at once | This computer's OpenSSH is older than 8.4 (`ssh -V`), which ignores `SSH_ASKPASS_REQUIRE` |

## Installation steps

| Step | Error | Cause and fix |
|---|---|---|
| `Docker` | "Could not install Docker on ... (exit 100): E: ..." | apt could not install the package. Is there internet access, and a working apt source? The last lines of apt's output are in the error |
| `Docker` | apt says a release file "is not valid yet" | The host's clock is behind, often after restoring a snapshot of a running VM. Set it right with `sudo systemctl restart chrony` (Ubuntu 26.04; else `sudo systemctl restart systemd-timesyncd`), check it with `date`, and run the command again |
| `Docker` | "Docker was installed but the daemon does not answer" | Look at `sudo systemctl status docker` on the host |
| `RegisterNode` | `NexusApi.Forbidden` | The token lacks `write` or `admin` |
| (before any step) | `NexusFleet.BrokerUrlInvalid`: "The broker URL (RABBITMQ_URL) is not valid" | The stored or given broker URL has `<` `>` of an example, a space, no user or password, or is not `amqp://`/`amqps://`. Store it again with `Set-NexusAgentSecret`, which builds it for you. "it points to localhost": see the `Broker` row of the preflight above |
| (before any step) | `NexusFleet.AgentLinkLoopback` | A host has `reach: outbound` and the agent link URL is on `localhost` (NexusFleet on the control plane, connected to `http://localhost:9400`). Set `Agent.Link.Url` in `config.psd1` of your user folder, or connect with the panel's public address |
| (before any step) | `NexusFleet.EnvFileUnreadable` on the control plane itself | NexusInfra's installer lets only root read its `.env`. NexusFleet then tries `sudo -n cat`: run it as a user that may use `sudo` without a password, or let your user read the file |
| (before any step) | `NexusFleet.HostInvalid` (from `Add-NexusNode`) | An address, user or name that is not valid; every problem is listed. Nothing was touched |
| `AgentContainer` | "the agent link is up, but container ... has no AGENT_LINK_TOKEN to keep" | The node's link is held by an agent NexusFleet did not start (another container name). Remove that agent, then install again: the node then gets a new link token |
| `AgentContainer` | a stopped container `nexusinfra-node-agent-previous` on the host | An installation that was interrupted (ssh dropped, PowerShell closed) left the old agent behind. The next install or `Remove-NexusNode` removes it; to start it again by hand: `sudo docker rename nexusinfra-node-agent-previous nexusinfra-node-agent && sudo docker start nexusinfra-node-agent` |
| `AgentContainer` | "the agent needs RABBITMQ_URL and INTERNAL_API_TOKEN, and none were given" | Store them with `Set-NexusAgentSecret`, or pass `-RabbitMqUrl` and `-InternalApiToken` |
| `AgentContainer` | "Could not start the agent container ... port is already allocated" | Something else uses port 9100 on the host (`sudo ss -ltnp`) |
| `AgentContainer` | a pull error from `ghcr.io` | The host has no internet access, or `Agent.Image` is wrong |
| `VerifyHealthy` | "did not become healthy within 60 s (last health: offline)" | The agent runs but sends no heartbeats. Usually a wrong broker URL or password, or the broker is not reachable. See `sudo docker logs nexusinfra-node-agent` on the host |
| `VerifyHealthy` | "... (last health: not registered)" | The node record was not found. Is `Api.BaseUrl` the same panel the agents report to? |
| `AgentToken` | "SECRETS_KEY is not set" | NexusInfra keeps each node's token sealed with that key. Put `SECRETS_KEY=` with 32 random bytes (`openssl rand -hex 32`) in its `.env` and restart it, or set `Agent.PerNodeToken = $false` (every agent then shares one token) |
| `Install-NexusNode` (warning) | "The agent of ... connects to the broker without encryption" | The installation goes on. Turn on [TLS to the broker](security.md#tls-to-the-broker), with `Start-NexusFleetSetup` or by hand |
| `Start-NexusFleetSetup`, encrypting | `NexusFleet.ServerFilesFailed` | NexusFleet could not put the TLS files on the NexusInfra server. The server is as it was; the message says why, with a `Fix:`. The setup shows the commands to [do it by hand](security.md#tls-to-the-broker) |
| `VerifyHealthy` with `Broker.Tls` | the node never becomes healthy | The agent does not trust the broker. On the host: `sudo docker logs nexusinfra-node-agent`. "altnames": the certificate is for another address than `Broker.Host`. "self-signed certificate in certificate chain": the broker has a certificate of another CA. Make the files again |
| `Install-NexusNode` (warning) | "The agent of ... listens on port 9100 for everyone" | The installation goes on. `Agent.Proxy.Enabled` is `$false` in your config: remove that ([security.md](security.md#the-agent-proxy)) |
| `Install-NexusNode`, `Sync-NexusFleet` | `NexusFleet.AllowFromUnknown` | NexusFleet cannot work out the IP address of your NexusInfra server. Set `Agent.Proxy.AllowFrom` as the error shows |
| `AgentReachable` | "The agent proxy refused 10.8.0.1 just now" | NexusInfra comes from another address than NexusFleet thought. Is it your NexusInfra server? Put that address in `Agent.Proxy.AllowFrom`, as the error shows, and install again |
| `AgentReachable` | "NexusInfra cannot reach the agent of ... at http://...:9101" | The node is healthy (its heartbeats arrive), but the control plane cannot call the agent, so it could not run anything there. A firewall or security group closes port 9101, a port forward is missing, the `agentUrl` in the inventory is an address the control plane cannot reach, or ("answered 401") the token is not the one NexusInfra uses: with the node's own token, `Install-NexusNode -Force` makes a new one; with the shared one, `INTERNAL_API_TOKEN` differs from the control plane's `.env` |

A failed step rolls back what this run did on that host, so the host is as it was. Fix the cause and run again.
Steps that are already in order are skipped.

**After changing a secret** (broker password, `INTERNAL_API_TOKEN`), a normal run changes nothing, because the check
never reads secrets back from a host. Run `Install-NexusNode -Force`.

## Status (`Get-NexusFleetStatus`)

| Problem | Meaning |
|---|---|
| `NexusInfra reports it offline; the agent container is exited` | The agent stopped. `sudo docker logs nexusinfra-node-agent` says why; `Install-NexusNode` starts it again |
| `the agent container could not be looked at: the ssh user may not use sudo without a password` | NexusFleet logs in, but may not ask Docker. `Add-NexusNode -Address <address> -User <user>` sets sudo up again. `Remove-NexusNode` stops for the same reason, before it changes anything |
| `NexusInfra reports it offline; the agent container is missing` | The container was removed; `Install-NexusNode` recreates it |
| `NexusInfra reports it offline` (agent running) | The agent runs but its heartbeats do not arrive: broker URL, password, or network |
| `not registered in NexusInfra` | The host is in the inventory but not in the panel: run `Install-NexusNode` |
| `cannot reach ... over ssh` | The host itself is down or unreachable |
| Health `unknown`, with a warning | NexusInfra itself could not be asked; only the hosts were checked |

## Configuration

"NexusFleet config is not valid" lists every wrong value, with the file it was read from. Fix those values in
`config/nexusinfra.local.psd1`. Every key, its rule and its meaning are in [configuration.md](configuration.md). A
warning about an unknown key usually means a typo in your local file.

"NexusFleet does not read 'nexusinfra.local.psd'" (or `.psd1.txt`, or another near miss): only a file named exactly
`nexusinfra.local.psd1` in `config/` is read. Rename yours. Windows Explorer hides known extensions, so a file that
looks right there can still be `nexusinfra.local.psd1.txt`; check with `Get-ChildItem ./config`.

## Windows

| What you see | Why, and what to do |
|---|---|
| `pwsh` hangs or shows no questions in Git Bash | Git Bash's window (mintty) is not a real console. Use Windows Terminal |
| The module refuses to load because it needs a newer PowerShell | You are in Windows PowerShell 5.1. Start PowerShell 7: `pwsh` |
| "... is not digitally signed" for a script from a downloaded zip | Windows marks downloaded files. Unblock them once: `Get-ChildItem -Recurse \| Unblock-File` |
| Lab VMs in VirtualBox freeze ("soft lockup") | VirtualBox runs on top of Hyper-V (Docker Desktop, WSL). Give each VM one processor |

