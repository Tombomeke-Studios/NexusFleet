# NexusFleet — TODO

Single source of truth for progress. Every actionable line gets a GitHub issue and its `(#N)` ref when
its group starts (see CLAUDE.md, section 2a). Groups are worked top to bottom; one group = one
`feature/<topic>` branch = one PR into `dev`.

Legend: **[Tom]** = Tom does this himself (lab work, decisions, leerlogboek); everything else can be
done with Claude Code, one unit at a time.

---

## Phase 1 — Lab and experiments · `feature/lab`

Results go in `docs/ontwerpkeuzes.md`; scripts in `lab/`. These decide choices the code depends on.

- [ ] **[Tom]** E0 — Lab ready: NexusInfra control plane reachable from the VMs; one fresh Ubuntu VM with SSH key access (#14)
- [ ] **[Tom]** E0 — Add one node **by hand** following `docs/images.md` ("Adding a machine") and note the time and the mistakes (baseline for the Analyse measurement); protocol in `lab/E0-baseline/README.md` (#15)
- [x] E1 — Remoting: compare `ssh`, PowerShell remoting over SSH and Posh-SSH on a fresh VM (setup needed, speed, error behaviour, stdin for secrets) → choose the transport (#16)
- [x] E2 — Concurrency: `ForEach-Object -Parallel` vs `Start-ThreadJob` vs `Start-Job` for 10 and 50 targets (simulated work) → time and memory (#17)
- [x] E3 — Prove that Pester mocks do not reach into `-Parallel` runspaces, and that the per-host-function pattern solves it (#18)
- [x] E4 — API token: which scopes (`write`, `admin`) are needed for `POST /nodes`, `PATCH /nodes/:id/maintenance` and `DELETE /nodes/:id` (#19)
- [x] Confirm E4 live against the lab control plane (#21)
- [ ] **[Tom]** Confirm the decisions of E1–E4 in `docs/ontwerpkeuzes.md` (Claude Code records measurements and a proposed choice) and write your own learnings in the leerlogboek (#20)
- [ ] **[Tom]** `docs/leerlogboek.md` — create the file and the format you want to keep (per topic: verwachting, wat ik probeerde, wat ik leerde) (#9)

## Phase 3 — MVP cmdlets

### `feature/connect`
- [x] `Connect-NexusInfra` — base URL + API token, validate with `GET /me`, store the token with SecretManagement, keep the session in module scope (#30)

### `feature/inventory`
- [x] `Import-NexusInventory` — read and validate a JSON inventory (host/IP, SSH port, user, role, location) into typed objects; `config/inventory.example.json` (#32)
- [x] Tests: valid file, missing file, broken JSON, invalid host name, duplicate host (#33)

### `feature/preflight`
- [x] `Test-NexusHost` — per host: reachable (time-out), SSH auth, OS, sudo, disk space, Docker present, broker reachable; one result object per host (#35)
- [x] Parallel across hosts with `-ThrottleLimit`; one failing host never stops the rest (#36)

### `feature/status`
- [x] `Get-NexusFleetStatus` — merge `GET /nodes` with host data over SSH; offline hosts reported, never fatal (#50)
- [x] Export to JSON and CSV (#51)

## Phase 4 — MVP finished · `feature/mvp-hardening`

- [x] Comment-based help with examples on every public function (`Get-Help -Full` reads well) (#53)
- [x] PSScriptAnalyzer: zero warnings (#54)
- [x] Agent step: notice a changed agent secret (`Install-NexusNode -Force`) (#48)
- [x] Scale test: generated inventories of 50 and 100 mocked hosts, a few offline/failing — correct result per host, no crash (#55)
- [x] README: requirements, quick start, the demo, example output (#56)
- [x] CI: publish test results and code coverage (#57)
- [x] Release workflow: a GitHub release with the module on a `v*` tag (#58)
- [x] Lab VM guide and a demo script that measures the times (#59)
- [x] Retry a 429 from the gateway (#99)
- [x] Check that NexusInfra reaches the agent, not only hears it (#101)
- [x] Demo guide over the internet without a VPN: public name, port forwarding, agentUrl per host (#103)
- [x] Nodes behind NAT: `reach: outbound`, the agent connects to the control plane itself (design `docs/agent-link.md`, with NexusInfra #416) (#105)
- [x] Integration test for an outbound host against a NexusInfra with the agent link (after NexusInfra #416) (#106) — node lab host `node3`, the test, and the CI job `Integration (NexusInfra dev)` (images built from NexusInfra dev with `-BuildFrom`)
- [x] Preflight: the agent link check ran into the broker check (`fiif`) (#109)
- [x] Code review of `src/`: switch a node back from outbound to direct (#113), outbound advice in AgentReachable (#114), link token as log secret without a race (#115), retry a 429 for every method (#116), report a reach/connection mismatch (#117), keep the apply error when the rollback fails (#118)
- [x] `NEXUSFLEET_CONFIG` chooses the local config override (#120); the demo on the node lab in one command (#121)
- [x] CI: the demo with the three criteria on every pull request (#122), one run per change (#123), the build (#124), nightly against NexusInfra dev (#125), Dependabot (#126)
- [x] CI quality gates: commit messages (#134), lint in code scanning (#132), coverage at least 95 % (#135), actionlint (#133), macOS (#136)
- [x] CI for extras: control planes from one file and shared lab actions (#137); release notes by type (#138), checksum and provenance (#139); templates and CODEOWNERS (#140)
- [x] CI security: actions pinned to commit SHAs (#129), gitleaks (#130), OpenSSF Scorecard (#131), images pinned to digests
- [x] Switch the lab jobs to NexusInfra 0.4.1 once it is released (#150)
- [ ] **[Tom]** Turn on branch protection for dev and main (#148)
- [ ] **[Tom]** Choose a license (#149)
- [x] **[Tom]** Decide on a NexusInfra release with the agent link: release it as 0.4.1 (#111)
- [ ] **[Tom]** Demo on 3–5 lab VMs; measure the automated time against the E0 baseline
- [ ] **[Tom]** Check the three "Klaar als" criteria (CLAUDE.md section 9) on the real VMs
- [ ] Merge `dev → main`, tag `v1.0.0` (#251)

## Phase 4g — Rollback, help and logging without gaps

Tom, 2026-12-10: rollbacks, help pages and logging must be perfect. Found in an audit of all three.
- [x] Make the help of every function parse, and test it for all of them (#242)
- [x] Restore the previous agent when an installation is rolled back (#243)
- [x] Restore the node record's labels when an installation is rolled back (#244)
- [x] Give every cmdlet run one log, also when one cmdlet calls another (#245)
- [x] Never replace or remove Docker that was on the host before (#249)

## Bug hunt before the demo (2026-12-14)

Found by reading every file of `src/` and `runner/` against CLAUDE.md section 8 (findings in the PR descriptions).
- [x] Keep the running agent when the new agent image cannot be pulled (#279)
- [x] `Start-NexusFleetSetup -WhatIf` must not prepare hosts or save settings (#280)
- [x] Name the right port and the real problem in three error messages (#281)
- [x] Keep the runner running when a caller disconnects before its answer (#288)

## Running the demo guide on the lab and on real VMs (2027-01-01)

Found by running parts A and B of `docs/draaiboek.md`. Branch `feature/runbook-fixes`.
- [x] `Export-NexusFleetStatus` used a parameter that PowerShell 7.7 warns about (#350)
- [x] The demo guide: what Claude Code skips, a removed node in the inventory, the clock after a snapshot (#351)
- [x] With nothing stored yet, NexusFleet asked for a vault password without saying why (#352)
- [x] The guided setup did not offer to do the server step in its first run (#353)
- [x] A dry run with several hosts left its background job behind (#354)
- [x] The demo said "a second run changes nothing" when no host was installed (#355)

## Second bug hunt, before Tom tests everything (2026-12-30)

Found by reading `src/` again, and by running the host scripts for real in bash (`tests/shell/`). Branch `feature/bug-hunt-2`.
- [x] Broker users: parallel installs overwrote each other's definitions file (#319)
- [x] Recorded hosts lost their agentUrl, and drift repair then used the wrong address (#320)
- [x] Inventory fields in another case were ignored without a word (#321)
- [x] A rollback could remove the old, running agent (#322); a damaged certificate stopped every installation (#325)
- [x] Preparing a host broke an existing SSH key without a final line break (#323)
- [x] Without sudo, `Remove-NexusNode` said it was done while the agent ran on (#324)
- [x] Upper case in node names (#326), IPv6 in the default agentUrl (#331)
- [x] An error of several lines broke the live board and the menus (#327)
- [x] Ctrl+C left a node in maintenance (#328)
- [x] `Update-NexusNode -AgentSecret` for Portainer (#329)
- [x] `docs/uitleg/controlevragen.md`, two more about topics, leerlogboek points 10-23 (#330)
- [x] Leerlogboek points 24-26: what Tom said and expected, next to the facts (#333)
- [ ] **[Tom]** Confirm K48 (a label says whose container it is) in `docs/ontwerpkeuzes.md`
- [ ] **[Tom]** Put the points of `docs/leerlogboek.md` in your own words

## Phase 4f — Usability after the first lab-VM demo

Plan and reasons: [docs/verbeterplan.md](docs/verbeterplan.md) (Dutch). The demo on the lab VMs (2026-12-04) met all
three "Klaar als" criteria, but took far too many small steps. Goal: a user who knows little PowerShell or Linux adds a
VM as a node in at most three commands, without writing a file or opening NexusInfra's `.env`. Issues are created when
a group starts. One group = one branch, in this order.

### `feature/config-and-secrets`
- [x] Decide (K-keuze) where config, inventory, logs and secrets live outside the repository clone (#189) — K19: the user folder
- [x] **[Tom]** Confirm K19 (the per-user folder), confirmed 2026-12-13, in `docs/ontwerpkeuzes.md`
- [x] Store secrets without SecretManagement (DPAPI on Windows; a deliberate choice for Linux/macOS); SecretManagement stays optional (#190) — K20 is a proposal: `Secrets.Store` Auto/File are built, but the default stays SecretManagement until Tom decides
- [x] **[Tom]** Decide K20 (Auto, 2026-12-10) (secrets without a vault: DPAPI on Windows, and the choice for Linux/macOS) in `docs/ontwerpkeuzes.md`
- [x] Read the agent secrets from NexusInfra's own `.env` (on this computer or over ssh), so they are never typed or stored; K23, Tom's choice (#218). Since then K20 only concerns the API token
- [x] Validate the broker URL before anything runs on a host (scheme, user, password, no `<` `>`, host matches `Broker.Host`) (#191)
- [x] `Set-NexusAgentSecret`: asks user, password and `INTERNAL_API_TOKEN` separately and builds the broker URL itself (#192)

### `feature/enrollment` — with NexusInfra (CLAUDE.md 2d)
- [x] Every node its own credentials instead of the shared ones. No separate enrollment was needed: a broker user per node (K45, K51) and an agent token per node (K50)
- [x] Check the control plane before the nodes: the preflight tests the broker from each host (Broker) and the control plane itself (BrokerUsers), and an installation warns about what is not encrypted (K52)

### `feature/panel-add-node` — with NexusInfra (CLAUDE.md 2d)
Tom, 2026-12-05: the panel's "Add node" button runs NexusFleet, as the demo of real use. After connectors and guided setup.
- [x] Design: `docs/panel-integration.md` and K22 (a `nexusfleet-runner` container, its own SSH key, a short-lived token per job) (#206)
- [x] **[Tom]** Confirm K22, and whether the prototype branches may be merged (confirmed 2026-12-09; NexusInfra #523 merged, the panel CI job follows NexusInfra dev)
- [x] NexusFleet: the runner (`runner/`): HTTP API with JSON results, one `Add-NexusNode` job at a time, image checked in CI (#206)
- [x] NexusInfra: the button calls it (`fleet-support:`), one line in `docs/nexusinfra-wijzigingen.md` (#206)

### `feature/getting-started`
- [x] `docs/getting-started.md`: the Azure scenario, one path; the README points there first (#209)
- [x] Troubleshooting for Windows: PowerShell 7 in Windows Terminal, `Unblock-File`, VirtualBox on Hyper-V (#346)

### `feature/lab-vms`
- [x] `lab/vm-template/`: the template script (netplan on `en*`, hostname from the machine-id, IP on the console, user `fleet`), the linked-clone script and a README (#213)
- [x] `lab/demo/README.md` section 2: Bridged network, 1 vCPU per node on Hyper-V, a snapshot `fresh` before the first run, `node-broken` as a closed port (#214)

### `feature/host-bootstrap`
Tom, 2026-12-05: install Ubuntu with SSH on, and add it as a node right away, without preparing the user by hand.
- [x] Prepare a fresh host over a password login: key in `authorized_keys`, `/etc/sudoers.d/nexusfleet`, sudo for root; `Add-NexusNode` and the guided setup offer it (K24) (#220)
- [x] The panel's New node form: login and sudo password fields, through the runner (on `feature/panel-add-node`) (#221)
- [x] Test the panel's New node button end to end in the node lab (`-WithRunner`, `Test-NexusPanelInstall.ps1`, CI job `Panel install`) (#223)

### `feature/usability-fixes`
Found walking through the setup and `Add-NexusNode` by hand against a fake panel and a fresh sshd host (2026-12-09).
- [x] Add-NexusNode: check the connection and the agent secrets before preparing a fresh host (#224)
- [x] Missing agent secrets: name the .env as the first way, not only SecretManagement (#225)
- [x] Read-NexusAnswer: a secret from a pipe or file without ending PowerShell or echoing it; an error at the end of input (#226)
- [x] Test-NexusInteractive: count VS Code's terminal as interactive (#227)
- [x] Get-NexusFleetStatus, Test-NexusHost and Sync-NexusFleet: use the recorded hosts when none are given (#228)
- [x] Small wording fixes: double full stop, -Port in the Fix, next step after a failed install, panel address message (#229)

### `feature/many-hosts`
Tom, 2026-12-09: a hundred machines must stay as simple as one.
- [x] Inventory: name and location optional (node-<address> and default), so a big inventory is a list of addresses (#231)
- [x] Add-NexusNode: take addresses from the pipeline, e.g. one per line of a text file (#232)
- [x] Add-NexusNode -Path: an inventory file through the same front door, so fresh hosts in it are prepared too (#233)

### `feature/reach-anywhere`
Tom, 2026-12-09: from a Windows PC and from the NexusInfra server, nodes on the same LAN, in another datacenter and in Azure, no VPN (K25).
- [x] Reach hosts on a private network through a jump host: `jumpHost`/`jumpKeyFile`, `Add-NexusNode -JumpHost`, ProxyCommand, host key per jump host (#235)
- [x] Refuse a broker or agent-link address on localhost before installing; read the control plane's root-only `.env` with `sudo -n cat` (#236)
- [x] `docs/deployment.md`: where NexusFleet runs, where the machines are, Azure conventions, jump hosts (#237)
- [x] NexusInfra publishes its public panel address (`PANEL_URL`) in `GET /config`; NexusFleet connected on localhost tells nodes that address (Tom agreed 2026-12-10; NexusInfra #578) (#240)

### Later, after agreement
- [x] A log line when a step starts (`applying: <description>`), and the Docker step says it may wait for the apt lock (F10) (#211)
- [x] Progress per step per host in the terminal (#314)

## Phase 5 — Extras (only after `v1.0.0`, in this order)

The first two extras were built before `v1.0.0` at Tom's request (2026-11-10), while the demo on the lab VMs waits.

### `feature/bulk-actions`
- [x] `Invoke-NexusFleetAction` — start/stop/restart groups of servers via `POST /deployments/bulk` (max 100 ids per call, batch above that), result per server, `-WhatIf`; with `Get-NexusServer` to select the servers (#158)
- [x] `Remove-NexusNode` — deregister (`DELETE /nodes/:id`, handle `409`) and clean up the host (#157)

### `feature/drift`
- [x] `Sync-NexusFleet` — compare a desired state (JSON) with reality; report differences; repair with `-WhatIf` support (#160) — the desired state is the inventory plus the config (K14)

### `feature/rolling-maintenance`
- [x] Per node: maintenance on (`PATCH /nodes/:id/maintenance`), stop servers or keep them running, upgrade the agent, verify, maintenance off; stop the whole run at the first failure — `Update-NexusNode` (#187, K16)
- [x] Move servers to another node during the upgrade: `Update-NexusNode -Servers Move` via `POST /deployments/:id/migrate`, one server at a time, tested with a real server in the node lab (#188)
- [ ] **[Tom]** Confirm K49 (how `-Servers Move` moves servers) in `docs/ontwerpkeuzes.md`

### `feature/connectors`
Approved by the teacher on 2026-10-29 (quote and approach in [docs/verbeterplan.md](docs/verbeterplan.md), section 6).
Design: K15 in `docs/ontwerpkeuzes.md` and [docs/connectors.md](docs/connectors.md). Built in small PRs; until the
Portainer connector, nothing changes for NexusInfra: existing tests and the CI demo stay green unchanged.
- [x] Inventory of what is NexusInfra-specific and the connector contract: K15, `docs/connectors.md` (#175)
- [x] Connector registry (`Register-NexusConnector`, `Get-NexusConnector`), config key `Platform`, steps with `-Connector`; the NexusInfra steps move to `src/connectors/NexusInfra/` (#176)
- [x] Platform operations `GetNodes` and `RemoveNode` (`NexusFleet.PlatformNode`); status, drift and removal use them. `VerifyHealthy`, `RegisterNode` and `AgentReachable` are NexusInfra's own steps and keep calling its API directly (#177)
- [x] **[Tom]** Confirm K17 (what a `NexusFleet.PlatformNode` carries, and that the connector adds its own problems), confirmed 2026-12-13, in `docs/ontwerpkeuzes.md`
- [x] `Connect-NexusFleet -Platform` with `Connect-NexusInfra` as its short form; `GetServers` and `InvokeServerAction` for the server cmdlets (#178)
- [x] **[Tom]** Confirm K18 (`-Platform` must be the config's platform, `NexusFleet.PlatformMismatch`), confirmed 2026-12-13, in `docs/ontwerpkeuzes.md`
- [x] The Broker and AgentLink preflight checks come from the NexusInfra connector (`GetHostChecks`) (#179)
- [x] Portainer connector: operations, steps (agent container, register environment, verify up), tests with a fake Portainer (#180). Engine changes for it: `Invoke-NexusApi -TokenHeader/-Form/-Platform`, `Register-NexusConnector -AgentSection` + `Get-NexusAgentConfig`, the operation `GetSecrets`, `Install-NexusNode -AgentSecret`, `Set-NexusAgentSecret -AgentSecret`
- [x] A Portainer lab (Portainer CE 2.45.5 by digest) and an integration test for the Portainer connector, in `integration.yml` as the jobs `Integration (Portainer CE)` and `Demo (Portainer CE)` (#270)
- [x] The demo against the Portainer lab: `Invoke-NexusLabDemo.ps1 -Platform Portainer`, the three "Klaar als" criteria in CI (#277)
- [x] Register the Portainer environment at the inventory's `agentUrl` (K38, #276)
- [x] Skip the certificate check only with `Api.SkipCertificateCheck`; name an untrusted certificate (`NexusApi.CertificateNotTrusted`) (K40, #278)
- [x] Pass `-AgentSecret` through `Add-NexusNode` and `Sync-NexusFleet` (#285)
- [x] `Update-NexusNode` for Portainer: rolling agent upgrade without a drain, optional operation `SetMaintenance` (K39, #289)
- [x] Wait for a Portainer agent that is still starting before `POST /endpoints` (found in the lab, #270)
- [ ] **[Tom]** Confirm K38 (`agentUrl` is where Portainer calls the agent), K39 (`Update-NexusNode` for Portainer without a drain) and K40 (`Api.SkipCertificateCheck`), proposals in `docs/ontwerpkeuzes.md`
- [x] An `agentUrl` without a port means `PortainerAgent.Port` for Portainer, not the scheme's 443 (K38 update, #310); the Portainer lab's `compose up` retries like the node lab's (#309)
- [ ] **[Tom]** Confirm K27 (one `Api` section for the chosen platform, the key in its own header), K28 (`GetSecrets`) and K29 (how Portainer maps onto the contract), proposals in `docs/ontwerpkeuzes.md`
- [x] A test that no cmdlet prompts when every parameter is given, so other tools can call NexusFleet (#181)
- [x] `docs/connectors.md` complete with both connectors, and `docs/uitleg/connectoren.md` (#182)

### `feature/secure-connection`
Design: K33–K35 in `docs/ontwerpkeuzes.md` (proposals of Claude Code, for Tom to confirm). Off by default
(`Agent.Proxy.Enabled`, `Broker.Tls`, `Broker.PerNodeUser`): the demo and the existing tests do not change.
- [x] Extra steps: Caddy in front of the agent with an IP allowlist, agent bound to `127.0.0.1` (`Agent.Proxy`, step AgentProxy, K33) (#258)
- [x] Node lab: an integration test that the agent port is closed except to the allowlist (#259)
- [x] TLS to the broker: `amqps://` with `Broker.Tls`, for a broker that has a TLS listener (K35) (#260)
- [x] Own revocable broker user per node: option A chosen by Tom (2026-12-14), built behind `Broker.PerNodeUser` — `rabbitmqctl` over ssh on the control plane, step BrokerUser (26), `Remove-NexusNode` deletes the user (K45, K46) (#261)
- [x] Node lab: a control-plane container, and an integration test for the broker user per node (K46) (#296)
- [ ] **[Tom]** Confirm K46 (a step with a config switch; the control-plane container in the lab) (#297)
- [x] Limit a node to its own queue and routing keys (topic permissions) with a NexusInfra that has `node-routing` (NexusInfra #603, #604; K51) (#298)
- [ ] **[Tom]** Confirm K51 (the narrow broker rights) in `docs/ontwerpkeuzes.md`
- [x] Every agent its own token when NexusInfra supports it (step AgentToken, `Agent.PerNodeToken`), revoked with the node (#299)
- [ ] **[Tom]** Confirm K50 (a token per node) in `docs/ontwerpkeuzes.md`
- [x] TLS between the orchestrator and the agent proxy (K34, built after Tom's decision of 2026-12-14): `Agent.Proxy.Tls`, the orchestrator trusts the CA through a `docker-compose.override.yml` (#262)
- [x] One NexusFleet CA in the user folder (.NET `CertificateRequest`), its key protected per K43, and a certificate per node with the agentUrl's address as SAN (K44) (#291)
- [x] The step AgentProxy serves https with the node certificate: sent over stdin into mode-600 files, checked on every run, renewed 30 days before its end, rolled back like the Caddyfile (#292)
- [x] `Export-NexusFleetCertificate` and the override guide in `docs/security.md` (#293)
- [x] Node lab: the orchestrator trusts the CA (`NODE_EXTRA_CA_CERTS`); integration test for TLS on 0.4.0, 0.4.1 and dev (#294)
- [ ] **[Tom]** Confirm K43 (the CA key: DPAPI on Windows, a mode-600 file on Linux/macOS) and K44 (P-256, CA 10 years, node certificates 365 days renewed at 30) (#300)
- [ ] When NexusInfra's next release (with PR #584: `certs/` + `NODE_EXTRA_CA_CERTS` in `.env`) is out: put its version number in `docs/security.md` ("the next release after 0.4.1") and add it to `lab/control-planes.json` (#301)
- [x] Warn about an open agent port or readable traffic, and offer Caddy and TLS in the guided setup; the safe route in `docs/getting-started.md` (K52) (#338)
- [x] TLS to the broker with the NexusFleet CA: the server files (`Export-NexusFleetCertificate -ServerFolder`), the agent trusts the CA, offered by the guided setup, proven in the node lab (K53) (#340)
- [x] Caddy and TLS on by default: the allowed address worked out and proven, the CA given to NexusInfra per node through its API (K54, NexusInfra #608) (#342)
- [x] Guided setup: NexusFleet puts the TLS files on the NexusInfra server itself, after a yes, and puts everything back on a failure (K55) (#344)
- [ ] **[Tom]** Confirm K52, K53, K54 and K55 in `docs/ontwerpkeuzes.md`
- [ ] **[Tom]** Lab test: is the Docker-published port really closed from outside? (#263)

### `feature/backups`
- [x] `Get-NexusBackup` and `Backup-NexusFleet`: list and start server backups across the fleet, through NexusInfra's own backups (K30, K32) (#256)
- [x] `Test-NexusBackupRetention` and `Set-NexusBackupRetention`: check every server's retention policy against `Backup.KeepLast`/`KeepDays`, and set it so NexusInfra removes the rest (K31) (#257)
- [ ] **[Tom]** Confirm K30–K32 (proposals of Claude Code in `docs/ontwerpkeuzes.md`) (#265)
- [ ] **[Tom]** Lab VMs: `Backup-NexusFleet` on a real running server, then `Get-NexusBackup`, `Test-`/`Set-NexusBackupRetention -KeepLast 1` (CI now does this on the node lab, #274; the steps and what to see: `lab/demo/README.md`, "5. Backups (extra)") (#266)

### `feature/tui`
Asked by Tom, 2026-12-25. Design: K47 in `docs/ontwerpkeuzes.md`.
- [x] Split `Start-NexusFleetSetup` into one function per step; `Show-NexusFleet`, a menu for machines and servers; choices of the setup as a menu (#312)
- [x] Live progress per machine while they are handled in parallel, and in the menu: add from a file, F5, the log of a machine, check the backup retention (#314)
- [x] **[Tom]** Confirm K47, confirmed 2026-12-25
- [ ] **[Tom]** Try `Show-NexusFleet` in Windows Terminal against the node lab

### `feature/backup-demo`
Design: K36–K37 in `docs/ontwerpkeuzes.md` (proposals of Claude Code, for Tom to confirm).
- [x] Node lab: a real running server through NexusInfra's API (`lab/node-lab/New-NexusLabServer.ps1`), and an integration test of the four backup cmdlets on it, against NexusInfra 0.4.0, 0.4.1 and dev (K36) (#274)
- [x] Demo: the backup extra as a section of `summary.md`, with times and five checks, in CI and for the lab VMs (`lab/demo/Invoke-NexusBackupDemo.ps1`, K37) (#275)
- [x] Fix the lab backup server: wait until it runs in the container that stays and its data directory can be read; a backup right after a reconcile restart read a removed container (#307)
- [x] Retry the node lab start when an image registry fails for a moment: a 502 of Docker Hub stopped a CI job before any test ran (#309)
- [ ] **[Tom]** Confirm K36–K37 (#283)

### `feature/publish`
- Not built; see "Deliberately not in this project"

## Phase 6 — Delivery

- [ ] **[Tom]** Final report (Dutch), with the measurements and the decisions from `docs/ontwerpkeuzes.md`
- [ ] **[Tom]** Check `docs/nexusinfra-wijzigingen.md` is complete
- [ ] **[Tom]** Rehearse the demo; final tag on `main`

- [x] Final polish: every script in the README of its folder (with a test), stale texts, pitfalls on Windows, this list (#346)

- [x] A lab started again is no longer refused by ssh; the demo guide is up to date and in the repository, `docs/draaiboek.md` (#348)
- [ ] **[Tom]** Let Claude Code run part A of `docs/draaiboek.md` on your own machine, then do it yourself

## Deliberately not in this project

Tom decided on 2026-12-31, after his teacher's feedback: finish what exists and stop adding. This list and its reasons are
from Claude Code; Tom can always take something back.

| Idea | Why not |
|---|---|
| Publish to the PowerShell Gallery | Needs a licence and an account first; the release builds a zip |
| A third connector (Pterodactyl) | Portainer already proves that the connector contract works for another platform |
| A jump host in the guided setup and the panel | `Add-NexusNode -JumpHost` and the inventory have it |
| `Get-`/`Set-NexusFleetConfig` | The config is one readable file, and the setup writes it |
| A time-out per host for the whole installation | Every step has its own time-out |
| Paging for hundreds of Portainer environments | Portainer's API answers every environment without it |
| A fleet-wide backup list in NexusInfra (#267) | NexusFleet reads the servers one by one, which works |
| NexusInfra's installer completing an old `.env` | Belongs to NexusInfra, not to this assessment |
| A separate control-plane checklist | `docs/getting-started.md` and the `Fix:` of each check cover it |
| The lint rule `PSUseCorrectCasing` (#12) | Waits for a fix in PSScriptAnalyzer (#2205 there) |

---

## Done

### Phase 4f — `feature/guided-setup` (#205)

Tom, 2026-12-05: part of the MVP's usability, no change to the proposal.
- [x] `Start-NexusFleetSetup` — an interactive, guided setup in the normal terminal (no full-screen TUI) that only calls the existing cmdlets and explains every failed check (#93)
- [x] Bug: a port that is not a whole number is reported as a problem, not a cast exception (#208)

### Phase 4f — `feature/simple-path` (#204)

- [x] `Connect-NexusInfra -BaseUrl` remembers the panel address (and `-AllowUnencryptedHttp` for a lab) for later sessions and prompts for the token itself (#196)
- [x] The broker host defaults to the panel's host (#197)
- [x] `Add-NexusNode -Address`: one or a few hosts without an inventory file, through the same preflight and steps (#198) — K21: recorded in the user inventory

### Phase 4f — `feature/quick-wins` (#174)

- [x] Default table views for every result type (`NexusFleet.format.ps1xml`), so `Format-Table` is no longer needed (#169)
- [x] Warn once per session that the API token goes over `http://`, not on every call (K5 stays) (#170)
- [x] A plain-words fix hint on every failed preflight check and step (what to do, not only what failed) (#171)
- [x] Warn when a local config file is not read because of its name (e.g. `nexusinfra.local.psd`) (#172)
- [x] ssh keepalive (`ServerAliveInterval`, `ServerAliveCountMax` from the config): a host that freezes fails instead of hanging the run (#173)


### Phase 4e — READMEs (#92)

- [x] Rewrite the main README (#89)
- [x] Expand the folder READMEs (#90)

### Phase 4d — Logging (#91)

- [x] Never let a log write fail a host (#85)
- [x] Make the log folder configurable (#86)
- [x] Keep only the newest runs in the log folder (#87)
- [x] Redact longer secrets first and the broker password on its own (#88)

### Phase 4c — Code quality (#83)

- [x] Build the ssh parameters of a host in one place (#79)
- [x] Build the API parameters of a session in one place (#80)
- [x] Parse key=value facts from a host in one place (#81)
- [x] Run per-host work in one shared loop (#82)

### Phase 4b — Quality before `v1.0.0` (#73, #74, #75, #77)

Tom's review (2026-11-04): good tests, a CI/CD pipeline that shows which test failed and why, real English
documentation, good comments and help pages.

#### `feature/ci-reporting`
- [x] CI: test report with every failed test, its reason and location (#62)
- [x] CI: run the unit tests on Windows and Linux (#63)
- [x] Fix: ssh's reason was empty on Windows OpenSSH 9.5 (found by the Windows job) (#72)

#### `feature/ci-integration`
- [x] Node lab: default to the public NexusInfra 0.4.0-community images (#65)
- [x] CI: run the integration tests against the node lab in the pipeline (#64)
- [x] Fix: wait for the lab broker, not only for the panel (found by the integration job) (#76)

#### `feature/test-quality`
- [x] Help quality test: descriptions, parameters, examples that parse, inputs, outputs, links (#66)
- [x] Test review: close the gaps (every config rule, every error id, missed lines) (#67)

#### `feature/docs`
- [x] Help pages: INPUTS, OUTPUTS, NOTES and LINK on every public cmdlet (#69)
- [x] `about_NexusFleet` help topic (#68)
- [x] English project documentation: user guide, configuration, inventory, testing, development, troubleshooting (#70)
- [x] Code comments: review every file in `src/` (#71)

### Phase 3 — `feature/install` (#49)

- [x] Slice: `Install-NexusNode` with only the preflight + agent step, end to end on **one** VM (#38) — proven in the node lab; the real VM follows with the demo (#14)
- [x] Step: Docker — test present, install if missing (idempotent) (#39)
- [x] Step: agent container — with `--restart unless-stopped`, the port, the `nexusinfra-backups` volume, the Docker socket and the host-gateway mapping; secrets via stdin (#40)
- [x] Step: register node — `POST /nodes` with id, name, location, `agentUrl` (#41)
- [x] Step: verify — poll `GET /nodes` until *healthy* (thresholds 3 s / 10 s, configurable time-out) (#42)
- [x] Rollback per step, tested with a failure in each step (#43)
- [x] `-WhatIf` returns the plan per host and changes nothing (tested: no changing call is made) (#44)
- [x] Second run changes nothing (idempotency test) (#45)
- [x] Parallel across hosts; one failing host gets its own error and the rest finish (#46)
- [x] Fix: `Invoke-NexusApi` returned a JSON list as one object (found in the node lab) (#47)

### Phase 2 — Foundations · `feature/foundations`

- [x] `Write-NexusLog` — one readable line per event (UTC time, RunId, host, step, level, message) + secret redaction; tests for redaction (#23)
- [x] Config loading — `config/nexusinfra.psd1` with every NexusInfra-specific value (agent image, env names, port 9100, volume name, health thresholds, API base URL); validation with clear errors (#24)
- [x] `Invoke-NexusApi` — Bearer token, time-out, retry only for `GET` and network errors, `401/403/404/409` mapped to clear error types; fully mocked tests (#25)
- [x] Transport contract + `Invoke-NexusHostCommand` (method from E1) — returns `ExitCode`, `StdOut`, `StdErr`; secrets via stdin; `BatchMode` and connect time-out (#26)
- [x] Step contract + step runner — each step has `Test` / `Apply` / `Rollback` and declares its order; the runner reads the steps from `src/steps/` (adding a step = adding a file), applies what `Test` says is missing, rolls back applied steps in reverse on failure, and with `-WhatIf` returns the plan only (#27)

### Phase 0 — Scaffold · `feature/scaffold`

- [x] Create the folder structure from CLAUDE.md section 7 (empty files with a one-line purpose comment) (#1)
- [x] `NexusFleet.psd1` manifest (PowerShell 7.2+, explicit empty `FunctionsToExport`) + `NexusFleet.psm1` loader in the fixed order (#2)
- [x] `PSScriptAnalyzerSettings.psd1` + a first test: the module imports and exports exactly the listed functions (#3)
- [x] `.gitignore` (`logs/`, local config with secrets) and `.gitattributes` (LF for `*.ps1`, `*.sh`, `*.psd1`, `*.psm1`) (#4)
- [x] CI: `.github/workflows/ci.yml` — `pwsh` on ubuntu-latest, Pester (no `Integration` tag) + PSScriptAnalyzer (#5)
- [x] README skeleton (what it is, requirements, quick start placeholder) (#6)
- [x] `docs/architecture.md`, `docs/ontwerpkeuzes.md`, `docs/nexusinfra-wijzigingen.md` (headers only) (#7)
- [x] `docs/uitleg/README.md` index + a first topic file `docs/uitleg/module-opbouw.md` explaining the manifest and the loader (format in CLAUDE.md 2c) (#8)
- [x] **[Tom]** GitHub: default branch `dev`, labels `type:bug|feature|refactor|test|docs|ci|lab` (#10)
- [x] Fix intermittent PSScriptAnalyzer failures in lint (#11)

