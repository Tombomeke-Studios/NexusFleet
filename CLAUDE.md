# NexusFleet — CLAUDE.md

PowerShell 7 module that turns Linux hosts into NexusInfra nodes and manages them as a fleet:
inventory, preflight, idempotent installation with rollback, status, and later bulk actions.
School project for **System Automation & Scripting** (EhB, Toegepaste Informatica) by Tom Dekoning.
This file is **context + rules only** — all tasks and progress live in [TODO.md](TODO.md).

Design source of truth: [docs/projectvoorstel.md](docs/projectvoorstel.md) (the approved proposal, Dutch).
External tool it drives: [Tombomeke-Studios/NexusInfra](https://github.com/Tombomeke-Studios/NexusInfra)
(TypeScript; separate repository, **not** part of this assessment).

---

## 0. Where we are — read this first

**Only this PowerShell module is assessed.** NexusInfra is the external tool it talks to. Three things
follow from that, and they outrank everything else in this file:

1. **Tom has to understand, know and be able to explain every line.** The course penalises code the
   student cannot explain. Work in small slices, prefer plain and readable PowerShell over clever
   tricks, and explain each unit to Tom when it is done (see 2b, step 8). If a construct needs a
   paragraph to explain, look for a simpler one first.
2. **No translated work.** Nothing in this repo may be a translation of existing NexusInfra scripts
   (`deploy/install.sh`, `deploy/install.ps1`). Those install the control plane; NexusFleet does
   something that did not exist (turning a host into a node). Never port them.
3. **The MVP comes first, and it must work.** A non-working MVP cannot pass. No extra is started before
   every "Klaar als" criterion in section 9 holds.

**Current phase: 6, delivery. The scope is frozen since 2026-12-31** (Tom, after his teacher's feedback): the MVP and the approved extras are built. Only fix bugs, finish documentation, and support the demo and the measurements. **Add no new feature or extra**, also not a small one; what was dropped is in TODO.md, "Deliberately not in this project". The three "Klaar als" criteria held on real lab VMs on 2026-12-04 and hold in every CI run; the time measurement against E0 is still Tom's to do. See [TODO.md](TODO.md).

**Boundaries — keep these distinct:**

| | Belongs where |
|---|---|
| Node onboarding, fleet status, bulk actions, drift, maintenance, connectors | **NexusFleet** (this repo) |
| Continuous monitoring, alerts, dashboards, mobile app | **Final Work** (NexusWatch, NexusInfra app) — never add these here |
| Changes NexusInfra needs for NexusFleet | NexusInfra repo, see section 2d |

---

## 1. Language policy

- **English:** code, identifiers, comments, comment-based help (`Get-Help`), log output, error
  messages, test names, README, `docs/architecture.md`, commit messages, PR titles/bodies, this file.
- **Dutch:** the course documents — `docs/projectvoorstel.md`, `docs/leerlogboek.md`, `docs/uitleg/`,
  `docs/ontwerpkeuzes.md`, `docs/nexusinfra-wijzigingen.md`, `docs/draaiboek.md`, the final report.

## 2. Branch strategy — two tiers

```
feature/<topic>  →  dev  →  main
```

| Branch | Purpose | Who merges into it |
|---|---|---|
| `feature/<topic>` | One logical topic per branch | PR into `dev` |
| `dev` | Integration — always CI-green; GitHub default branch | PRs from feature branches |
| `main` | Milestones only (MVP, each finished extra, final delivery) | PR from `dev` |

- A feature branch **never** targets `main`.
- `main` is permanent; tag every merge into it (`v0.x.0` while building, `v1.0.0` = MVP complete).
- After a `dev → main` merge, back-merge `main` into `dev` so `git log --oneline origin/dev..origin/main`
  is empty again.
- A red CI on `dev` is fixed before anything else.

## 2a. GitHub issues — every task is a trackable issue

**TODO.md** is the source of truth for progress; **GitHub issues** mirror every open item for linking.

| Moment | Action |
|---|---|
| You add an actionable item to TODO.md | Create its issue (`gh issue create --title ... --body ... --label type:<x>`) and put `(#N)` on the TODO line |
| You start a branch group | Verify every item in it has an issue; create missing ones first |
| You discover a bug | Issue immediately (`type:bug`), then fix now or backlog |
| You open a PR | One `Closes #N` line **per issue, each on its own line** |
| The PR merges | Verify the issues closed; move the group to Done in TODO.md |

Labels: one `type:*` per issue (`bug` `feature` `refactor` `test` `docs` `ci` `lab`). Title = the TODO
line, imperative. Body = context, acceptance criteria, affected files.

## 2b. The iteration loop (every unit of work)

A unit is the smallest shippable slice: one function, one step, one fix.

1. **Pick** the next unticked item of the active group in TODO.md.
2. **Read context**: the codebase map (section 7), the matching section of the proposal, and section 8.
3. **Write the Pester test first** for the expected behaviour.
4. **Implement** the slice. Match the existing style and reuse existing helpers.
5. **Run** tests and PSScriptAnalyzer (section 6). Both must be clean.
6. **Document**: comment-based help for every new public function; update the affected doc;
   new files also update the codebase map in this file.
7. **Tick** the item in TODO.md; add follow-ups you discovered to the backlog.
8. **Explain it to Tom**, in Dutch, and save the explanation in `docs/uitleg/` (see 2c). In the chat,
   give a short summary and the command he can run to see it work. **Never write
   `docs/leerlogboek.md`**: it is Tom's own account of what he learned.
9. **Commit** (section 3) — code + tests + docs + TODO tick together — and **push**.

**Branch finish:** run the full checks locally, open a PR into `dev`, wait for green CI, merge, move
the group to Done.

## 2c. Explanations — `docs/uitleg/`

The explanations are for Tom to study the code until he can explain it himself. They are written in
Dutch, in plain language, and are **clearly marked as written by Claude Code**.

- **One file per topic**, not per commit: `docs/uitleg/<onderwerp>.md` (e.g. `logging.md`,
  `parallel-uitvoering.md`, `stappen-en-rollback.md`, `api-client.md`). Update the file when the
  topic changes; do not start a new one for every unit.
- Every file starts with: `> Uitleg gegenereerd met Claude Code als studiemateriaal. Niet mijn leerlogboek.`
- Every file has these sections:
  1. **Wat het doet** — in two or three sentences, without jargon.
  2. **Waar het staat** — the files and functions, with paths.
  3. **Hoe het werkt** — walk through the code in the order it runs; quote the few lines that matter.
  4. **Waarom zo** — the choice made and the alternative that was rejected, with the reason.
  5. **PowerShell-concepten** — each concept used (e.g. `$using:`, `ShouldProcess`, `Mock`), what it is,
     and a link to the Microsoft Learn or Pester page.
  6. **Zelf proberen** — commands Tom can run to see it work, and to see it fail.
  7. **Controlevragen** — three to five questions a teacher could ask about this code. **No answers.**
     Tom answers them himself; if he cannot, the code or the explanation is not simple enough yet.
- Keep [docs/uitleg/README.md](docs/uitleg/README.md) as an index: one line per topic file.
- An explanation never claims something Tom did or learned. That belongs in his leerlogboek.

## 2d. Changes to NexusInfra

Allowed — the two tools are built for each other — but they never happen from this repo.

- The NexusInfra state at the start of this project is the tag **`nexusfleet-baseline`** in the
  NexusInfra repo. Everything after it is visible with `git diff nexusfleet-baseline..HEAD` there.
- A change NexusFleet needs is made **in the NexusInfra repo**, following that repo's own CLAUDE.md,
  with the commit prefix `fleet-support:` (e.g. `fleet-support: feat(orchestrator): accept ...`).
- Every such change gets one line in [docs/nexusinfra-wijzigingen.md](docs/nexusinfra-wijzigingen.md)
  (date, commit, what, why NexusFleet needs it). That list is how the teachers see the separation.
- Prefer solving it in NexusFleet when that is reasonable. Ask Tom before touching NexusInfra.

## 3. Commit rules

- **One logical change per commit.** If the message needs "and", split it.
- Never mix refactoring with behaviour changes.
- Format: `type(scope): imperative summary` — body explains *why* when not obvious.
  - **Types:** `feat` `fix` `docs` `chore` `refactor` `test` `ci`
  - **Scopes:** `core` `steps` `transport` `api` `public` `log` `config` `tests` `docs` `ci` `lab`
  - Example: `feat(steps): add agent container step with rollback`
- Before every commit: Pester and PSScriptAnalyzer clean.

## 4. Testing rules

- **Pester v5.** Tests live in `tests/`, mirroring `src/` (`src/steps/Agent.ps1` →
  `tests/steps/Agent.Tests.ps1`).
- **Unit tests never touch the network, SSH or a real NexusInfra.** Mock `Invoke-RestMethod` and the
  transport function (`Invoke-NexusHostCommand`); assert calls with `Should -Invoke`.
- **Mocks do not reach inside `ForEach-Object -Parallel` runspaces.** Therefore the work for one host
  always lives in its own function, which is tested directly; the parallel loop is a thin wrapper.
- **Scale is tested with generated inventories** of 50–100 mocked hosts, a few of them offline or
  failing: every host gets its own correct result and nothing crashes.
- **Local ssh tests** (tag `LocalSsh`) run the real parallel path with the real ssh client against free loopback
  ports (every connection is refused at once); they run in CI and prove one result per host from real runspaces.
- **Install tests use a fake fleet** (`tests/core/FakeFleet.ps1`): mocks of `Invoke-NexusHostCommand` and `Invoke-NexusApi`
  that read and change a hashtable, so the real steps and runner can run twice, fail at a chosen step, and be checked.
  Shared step-test context: `tests/steps/TestStepContext.ps1`. Helper files are not `*.Tests.ps1`.
- **Local HTTP tests** (tag `LocalHttp`) use a real `HttpListener` on a free loopback port, no external hosts;
  they run with the unit tests and in CI, because they catch what mocks of `Invoke-RestMethod` cannot.
- **Integration tests** carry the `Integration` tag, are excluded from the unit run, and run against the labs:
  in CI by `integration.yml` (both labs in Docker), locally with `./tools/Invoke-NexusTests.ps1 -Suite Integration`,
  and later against the lab VMs. Put a test there only when the real thing is the only proof. The Portainer integration
  tests carry `Integration` **and** `Portainer`: the suite `Portainer` runs them against `lab/portainer-lab` (CI job
  `portainer`), the suite `Integration` leaves them out, so each lab job only needs its own lab (a skip fails a CI job).
- **Every bug fix starts with the test that catches it.**
- **A mock of an external program (`ssh`) does not see piped input** (`$input` is empty). Wrap the native call in a
  minimal function with an explicit parameter (`Invoke-NexusSshClient -InputBytes`), mock that, and cover the
  wrapper with an Integration test.
- **Pin Pester to 5.x.** `-MinimumVersion 5.0` alone installs Pester 6, and Windows ships Pester 3.4.
  Tests and CI load it with `Import-Module Pester -MinimumVersion 5.0 -MaximumVersion 5.99`.
- **Import Pester 5 before running PSScriptAnalyzer in the same session.** Analysing the test files makes
  PSScriptAnalyzer load the newest Pester *assembly* (6.x); after that Pester 5 can no longer load
  ("Assembly with same name is already loaded"). Import Pester 5 first, or run lint and tests in separate
  `pwsh` processes (CI does the latter).
- **PSScriptAnalyzer 1.24/1.25 fails intermittently** ("Object reference not set", "Get-Command is not
  recognized"): a race in its shared command lookup (PowerShell/PSScriptAnalyzer#2205). Known triggers:
  `PSUseCorrectCasing` (kept off, #12) and `Export-ModuleMember` in a `.psm1` (never use it; the manifest
  exports). Always lint with `./tools/Invoke-NexusLint.ps1`: it retries only `RULE_ERROR*` errors (max 3),
  never findings. If a new RULE_ERROR shows up, read its stack trace (`$e[0].Exception.StackTrace`) to find
  the rule, and record it in `docs/ontwerpkeuzes.md` (K2).
- **A test that loads `Read-NexusAnswer` mocks `Test-NexusScreen` to `$false`** (or `Read-NexusAnswer` itself): in your own terminal
  a `-Choice` would else wait for a real key.
- **Never let a test touch the user's own files:** set `$env:NEXUSFLEET_HOME` to a TestDrive folder (and restore it) in any test
  that reads the real config or writes settings/secrets; mock `Read-NexusAnswer` (never `Read-Host` from a cmdlet test).
- **A mock body cannot see `$script:` variables of the test file** when the mocked command is called from
  another script file (that file has its own script scope). Use plain variables from `BeforeAll`/`It`, and a
  hashtable for counters. Suppress `PSUseDeclaredVarsMoreThanAssignments` per test file with a justification.
- **In a mock body, read an optional parameter through `$PesterBoundParameters`.** A plain `$KeyFile` for a parameter
  that was not passed finds a test variable of the same name (`$keyFile`, names ignore case) instead of `$null`.
- **The default config's broker is `localhost`** (derived from `Api.BaseUrl` `http://localhost:9400`), which the preflight now fails
  (K25). A test that runs the real preflight with `Get-NexusConfig` sets `$config.Broker.Host` (e.g. `'broker'`, as in `Scale.Tests.ps1`).
- **Backup tests use a fake backup platform** (`tests/public/FakeBackupPlatform.ps1`): `Get-FakeBackupPlatform` + a mock of
  `Invoke-NexusPlatformOperation` that calls `Invoke-FakeBackupOperation`; the connector's backup operations are tested
  against a mocked `Invoke-NexusApi` in `tests/connectors/NexusInfra/Connector.Tests.ps1`. The real thing: `Backup-NexusFleet.Integration.Tests.ps1`
  puts a server on node-lab1 with `lab/node-lab/New-NexusLabServer.ps1` (K36) and **deletes it in `AfterAll`**: a node with a server
  cannot be removed (409), which would break a later removal test. It mocks `Get-NexusConfig` with `Backup.KeepLast = 1`.
- **The fake fleet knows the agent proxy** (K33): a command naming `nexusfleet-agent-proxy` and not the agent is the
  step AgentProxy (`Proxy`/`ProxyPrevious` per host, `FailAt 'AgentProxy'`); `Publish` holds the agent's `-p` value.
  A regex on `-p ` must ask for a digit (`-p ([0-9]\S*)`): the scripts also contain `cp -p`.
  The agent's image pull is a command of its own (`^sudo -n docker pull`); `FailAt 'AgentPull'` makes it fail (#279).
  With TLS (K34) the proxy keeps `Certificate` (the first stdin line) and `CertificateLabel`: pass `-Secret $Secret` from the
  `Invoke-NexusHostCommand` mock to `Invoke-FakeHostCommand` in a TLS test. A test that makes a CA sets `NEXUSFLEET_HOME`.
- **The agent proxy is on by default** (K54): a test of the old route sets `$config.Agent.Proxy.Enabled = $false`; the default itself is `tests/public/ProtectedByDefault.Tests.ps1`
  (`PublicUrl` with an IP address, features `agent-ca`). The lab's orchestrator is not the broker's address, so its config names `AllowFrom`.
- **The fake fleet knows a token per node** (K50): `$fake.AgentTokens = $true`; then `GET /nodes/<id>/disk` fails unless the agent has the
  token NexusInfra sends (`InternalToken`, `OwnToken` per host).
- **The fake fleet knows the broker** (K45): mock `Invoke-NexusBrokerCommand` with `Invoke-FakeBrokerCommand -Fake $fake -Script $Script`
  (`BrokerUsers` by name with `PasswordHash`, `BrokerUnreachable`, `FailAt 'BrokerUser'`); pass `-Secret $PesterBoundParameters.Secret` from the `Invoke-NexusHostCommand`
  mock so the fake host keeps the agent's broker URL (`BrokerUrl`).
- **A host script gets a shell test** (tag `LocalShell`, Linux only): `tests/shell/` runs the bash that NexusFleet sends for real,
  against a fake `docker`/`sudo` (`LocalShell.ps1`; the file `fail` makes one docker command refuse). A mock only sees the text.
  Every path the script changes must be in the test's folder (`Get-LocalConfig`): the fake sudo runs as you.
- **The fake fleet knows fresh hosts** (K24): `Add-FakeHost -Readiness NeedsKey|NeedsSudo -Password <login>`; pass
  `-Password $Password` from the `Invoke-NexusHostCommand` mock to `Invoke-FakeHostCommand`.

## 5. Documentation rules — which doc owns what

| You changed... | Update |
|---|---|
| A public cmdlet's behaviour or parameters | Its comment-based help **and** README |
| Structure, contracts (step, transport), data flow | [docs/architecture.md](docs/architecture.md) |
| A design choice or an experiment result | [docs/ontwerpkeuzes.md](docs/ontwerpkeuzes.md) (Dutch) |
| Anything in the NexusInfra repo | [docs/nexusinfra-wijzigingen.md](docs/nexusinfra-wijzigingen.md) (Dutch) |
| Any code a unit added or changed | Its topic file in [docs/uitleg/](docs/uitleg/) (Dutch, see 2c) |
| New/moved/renamed files, new commands, new gotchas | **This file** (sections 6–8) |
| Tasks, progress, follow-ups | [TODO.md](TODO.md) — and only there |
| The proposal | **Do not edit** `docs/projectvoorstel.md` unless Tom says the teacher agreed; then add a changelog line at its top |

`docs/leerlogboek.md` belongs to Tom. Never write in it.

## 6. Commands

| What | Command (repo root, `pwsh`) |
|---|---|
| Load the module | `Import-Module ./NexusFleet.psd1 -Force` |
| Check the manifest | `Test-ModuleManifest ./NexusFleet.psd1` |
| Unit tests | `./tools/Invoke-NexusTests.ps1` (as CI; report in `TestResults/report-Unit.md`) or `Invoke-Pester -Path ./tests -ExcludeTagFilter Integration -Output Detailed` |
| Integration tests (labs) | `./tools/Invoke-NexusTests.ps1 -Suite Integration` (start the labs first) |
| Lint | `./tools/Invoke-NexusLint.ps1` (same as CI; retries only PSScriptAnalyzer's own `RULE_ERROR`s) |
| Check commit messages | `./tools/Test-NexusCommitMessage.ps1 -Range origin/dev..HEAD` (CI checks the PR title and every commit) |
| Build the shipped module | `./tools/Build-NexusModule.ps1` (→ `out/`) |
| Node lab / demo | `./lab/node-lab/Start-NodeLab.ps1` · `./lab/demo/Invoke-NexusDemo.ps1 -InventoryPath <file>` |
| Portainer lab / tests / demo | `./lab/portainer-lab/Start-PortainerLab.ps1` · `./tools/Invoke-NexusTests.ps1 -Suite Portainer` · `./lab/demo/Invoke-NexusLabDemo.ps1 -Platform Portainer` |
| Help for a cmdlet | `Get-Help Install-NexusNode -Full` |
| Dry run | any changing cmdlet with `-WhatIf` |
| Install tooling | `./tools/Install-NexusTooling.ps1` (pinned versions, retries) |
| Load Pester 5 (not 6, not the built-in 3.4) | `Import-Module Pester -MinimumVersion 5.0 -MaximumVersion 5.99` |

## 7. Codebase map — where is what

Every folder has a `README.md`: what it is for and one line per file (the loader only reads `*.ps1`; the build ships none of them except the root README). `logs/` is created at runtime,
never committed.

| Path | Contents |
|---|---|
| `README.md` | The front page (English): banner, badges, why, a Mermaid diagram of the flow, the steps per host, a short quick start (details in `docs/user-guide.md`), cmdlets, the demo result, docs, dev commands and workflows, layout. Update with every public cmdlet change |
| `NexusFleet.psd1` | Manifest (hand-written, minimal): PowerShell 7.6+ (LTS, decision K4), `Core` only. `FunctionsToExport` is an **explicit list** of the public cmdlets — never `*`; still `@()` until the first cmdlet lands. Cmdlets/Variables/Aliases also `@()` |
| `NexusFleet.format.ps1xml` | Default table views (`FormatsToProcess`) for `InstallResult`, `PreflightResult`, `NodeStatus`, `RemoveResult`, `SyncResult` (differences one per line), `ActionResult`, `MaintenanceResult`, `AgentSecret`, `Backup`, `BackupResult`, `RetentionStatus`, `RetentionResult`; `<Wrap />` so an error is shown whole. Only the display changes, the objects keep every property. Checked per type in `tests/NexusFleet.Tests.ps1`; shipped by the build |
| `.gitignore` | Ignores `logs/`, local config (`config/*.local.*`, `config/inventory.json`), Pester output, OS files |
| `.gitattributes` | `* text=auto`; `eol=lf` for `*.ps1`, `*.psm1`, `*.psd1`, `*.sh` (also in the working copy on Windows) |
| `PSScriptAnalyzerSettings.psd1` | Lint rules: all severities, default rules + formatting (4-space indent, same-line braces, consistent whitespace, aligned hashtables) + syntax compatibility with 7.6. `PSUseCorrectCasing` is off on purpose (see section 4) |
| `NexusFleet.psm1` | Loader: dot-sources `src/<folder>/**/*.ps1` in a fixed folder order (`core` → `utils` → `transports` → `api` → `steps` → `connectors` → `tui` → `public`), files sorted by full path (`-Recurse`, for `src/connectors/<Name>/`); throws if a folder is missing and names the file when a script fails to load |
| `src/core/` | Per-host engines: `Invoke-NexusHostPreflight` (a `Fix:` sentence per failed check from `$fixes`; one ssh `true` for Reachable/SshAuth, one facts script for OS/Sudo/DiskSpace/Docker plus the tests of the platform's own checks (the connector's `GetHostChecks`: Name, Test, Pass, Fail, Fix; fact key = lower-case name; a check without Test fails; NexusInfra: Broker, and AgentLink for a `reach: outbound` host from `-LinkUrl`, `-LinkUnsupported`); never throws), `ConvertTo-NexusPreflightFailure`; `Invoke-NexusHostInstall` (preflight, then builds the step context — HostInfo, Config, Ssh, Api, Secrets, RunContext, State — and runs the steps; result `NexusFleet.InstallResult` with `Changed`; never throws), `ConvertTo-NexusInstallFailure`; `Get-NexusHostStatus` (one ssh call: uptime, disk, Docker, agent container state; never throws), `ConvertTo-NexusHostStatusFailure` (an unreachable status for a host whose runspace failed), `ConvertTo-NexusNodeStatus` (merges a `NexusFleet.PlatformNode`, inventory host and host status; plain-words `Problem`, the platform's name in it (`-Platform`), plus the connector's own `Problem`s); `Invoke-NexusHostRemoval` (one ssh look (also a leftover `<ContainerName>-previous`/`.previous`, and the agent proxy with its Caddyfile (K33), removed with the agent), the connector's `GetNodes`, `RemoveNode` first (`NexusFleet.NodeInUse`, e.g. NexusInfra's 409 = running servers, nothing touched), then the connector's optional `RemoveNodeAccess` (K45: NexusInfra deletes the node's broker user; result `BrokerUser`), then the agent container and env file, then `RemoveNode` again when a last heartbeat brought the node back; result `NexusFleet.RemoveResult`; never throws), `ConvertTo-NexusRemoveFailure`; `Invoke-NexusHostMaintenance` (one node of a rolling run: the connector's `GetNodes` (not a node = Failed, already in maintenance = Skipped), the connector's optional `SetMaintenance` true (NexusInfra `PATCH /nodes/<id>/maintenance`; a connector without it, Portainer, is not drained, K39), with `-Servers Stop` stop its running servers and wait (`Invoke-NexusServerStop`, `Maintenance.StopTimeoutSeconds`), with `-Servers Move` (K49) per server stop, `Invoke-NexusServerMove` (nodes of `Get-NexusMoveTarget`: healthy, not in maintenance, fewest servers first; a refusal tries the next, `NexusFleet.MoveTimeout` does not) and start on the new node, `Install-NexusNode -Force` for the one host, maintenance false, start the stopped servers; on a failure undrain and list the servers still stopped; `NexusFleet.MaintenanceResult`; never throws); `Get-NexusHostReadiness` (K24: one ssh `sudo -n true` → Ready/NeedsKey/NeedsSudo/Unreachable; a host without KeyFile refusing ssh's keys is tried with NexusFleet's own key, returned as `KeyFile`; never throws); `Invoke-NexusHostBootstrap` (K24: one ssh login with the password (`Invoke-NexusHostCommand -Password`), stdin = public key + sudo password: key into `authorized_keys` once, `/etc/sudoers.d/nexusfleet-<user>` after `visudo -cqf` via `sudo -S`, root without sudo → `apt-get install sudo`; `NexusFleet.BootstrapResult`; never throws); `ConvertTo-NexusSyncResult` (an install plan read as drift: every `WouldApply` step is one difference, with the step's `Detail`; a failed plan is an `Error`; `-Unmanaged` for a node the inventory does not know); `Get-NexusServerRetention` (K31: one server's backup retention: the connector's `GetBackupRetention` + `GetBackups`, the backups beyond the configured policy (or its own when none is configured) by `Get-NexusExpiredBackup`, `NexusFleet.RetentionStatus` with `Ok`, `Problem`, `Expired`; never throws). Step helpers: `Invoke-NexusStepCommand` (ssh with the context; throws on ssh failure, and on a failed command unless `-AllowFailure`; names the inventory host), `Invoke-NexusStepApi`. Contracts. Transport: `ConvertTo-NexusCommandResult` builds the `NexusFleet.CommandResult` every transport returns (`HostName`, `ExitCode`, `StdOut`, `StdErr`, `Succeeded`, `TransportFailed` = exit 255). Step: `Register-NexusStep` (Test/Apply/Rollback and optional `Complete`, optional `-Switch 'Section.Key'` (K46: the step runs only when that config value is `$true`), run only when every step of the host succeeded, for steps this run applied, a failure only a logged warning (#243); unique Name and Order among the steps that run together; `-Connector` for a platform's step; registry `$script:NexusStepRegistry`), `Get-NexusStep` (sorted; `-Connector` = shared + that platform; `-Config` leaves out a switched step that is off — Install, Sync and `Invoke-NexusHostInstall` pass it). Connector: `Register-NexusConnector` (name, config sections, `-AgentSection` (the config section of its agent container, default `Agent`; K27), `-Operation` hashtable of platform operations (`Connect`, `GetNodes`, `RemoveNode`, `RemoveNodeAccess`, `GetServers`, `InvokeServerAction`, `GetHostChecks`, `GetSecrets`, the backup ones, optional `SetMaintenance`, `MoveServer`, `ResolveHosts` (K54: before every install and sync; NexusInfra: `Resolve-NexusAgentRoute` fills `Agent.Proxy.AllowFrom` and moves an agentUrl on 9100 to the proxy) and `GetWarnings` (K52: `Install-NexusNode` shows each `Id` once per run, kept in `RunContext.Warned`)), unknown names refused; registry `$script:NexusConnectorRegistry`), `Get-NexusConnector` (`NexusFleet.UnknownPlatform`), `Get-NexusAgentConfig` (the agent section of the config's platform; status and removal read `ContainerName`/`EnvFile` from it; a config without `Platform` uses `Agent`), `Invoke-NexusPlatformOperation` (runs an operation of the connector `Config.Platform` names, context + `Config`; `NexusFleet.OperationNotSupported`; errors pass through unchanged), `Invoke-NexusStepSequence` (Test then Apply; a Test that is not in order may leave `State.Detail`, which lands on the step result as `Detail`; reverse rollback of what this run changed, `-PlanOnly` dry run, optional logging, step output discarded) |
| `src/steps/` | The shared installation steps (every platform), each calling `Register-NexusStep` once with a unique `Order` (gaps: 10, 20, 30); adding, replacing or removing a step is adding, replacing or removing a file. `Docker.ps1` (10: Ubuntu `docker.io`, apt lock time-out, `systemctl` or `dockerd` without systemd; installs only without a `docker` command, else only starts the daemon (never replaces Docker CE), and rolls back only a package it installed, `State.DockerInstalledByRun`, #249) |
| `src/connectors/` | One folder per platform (K15, `docs/connectors.md`); the loader finds its files with `-Recurse`. `NexusInfra/`: `Connector.ps1` (`Register-NexusConnector`, config sections Api/Agent/Broker/Health/Servers/Backup; operations `GetHostChecks` (preflight checks Broker and AgentLink, with their `Fix:`), `Connect` (`GET /me` admin/owner, `GET /users` admin scope, `GET /config` features), `GetServers`, `InvokeServerAction`, `GetNodes` (`GET /nodes` → `NexusFleet.PlatformNode`: id = Name, 1970 heartbeat = never, connection default direct, a down agent link as `Problem`), `SetMaintenance` (`PATCH /nodes/<id>/maintenance`, K39), `MoveServer` (`POST /deployments/<id>/migrate`, then `GET /deployments/<id>` until `migrating` is false; `nodeId` says whether it worked, K49), `RemoveNode` (`DELETE /nodes/<id>`, 409 → `NexusFleet.NodeInUse`), `RemoveNodeAccess` (K45: with `Broker.PerNodeUser` `delete_user nexusfleet-<node>`; NotUsed/Absent/WouldRemove/Removed), `GetHostChecks` also `BrokerUsers` with `Broker.PerNodeUser` (the control plane checked from here: Test `'true'` or none, the `Fix:` split off the error), and for backups (K30–K32) `GetBackups` (`GET /deployments/<id>/backups`), `InvokeBackup` (`POST /deployments/<id>/backups` with `Backup.TimeoutSeconds`; answers `Expired`), `GetBackupRetention` (`backupRetention` of `GET /deployments/<id>`, unset = 0) and `SetBackupRetention` (`PUT .../backups/retention`, 0 sent as null; answers `Expired`)) broker users (K45): `Invoke-NexusBrokerCommand.ps1` (the only place that runs `rabbitmqctl`: ssh with `ControlPlane`, `docker` else `sudo -n docker` (exit 90), `Broker.ContainerName` must exist (exit 91), shell functions `rmq` and `rmq_import` (`import_definitions` from a mode-600 file in the container, removed after), each under `timeout` (`-TimeoutSeconds`, 60; exit 124); nothing on stdin; `NexusFleet.ControlPlaneUnreachable/ControlPlaneDockerDenied/BrokerContainerNotFound/BrokerCommandFailed`, each with `Fix:`), `Get-NexusBrokerUser.ps1` (`Get-NexusBrokerUserName` = `nexusfleet-<node>`; `Get-NexusBrokerUser`: `list_users` + `list_user_permissions` as JSON split by `--nexusfleet--`), `Get-NexusBrokerPermission.ps1` (configure/write/read: own queue `nexusinfra.node-agent.<node>` and `finvault.events(.dlx/.dlq)`, anchored); and its steps, each `Register-NexusStep -Connector 'NexusInfra'`: `Export-NexusServerFile.ps1` (K53, `Export-NexusFleetCertificate -ServerFolder`: CA certificate, `docker-compose.override.yml` and `broker-tls/` (certificate for `Broker.Host`, 5 years; key; RabbitMQ settings, 5671); works with every released bundle), `ConvertTo-NexusTlsBrokerUrl.ps1` (`GetSecrets` with `Broker.Tls`: amqp → amqps on `Broker.Port`), `Get-NexusAuthorityFile.ps1` (the CA file AgentContainer puts at `Agent.CaFile`, trusted through `NODE_EXTRA_CA_CERTS`; its hash is compared in Test); `Install-NexusServerFile.ps1` (K55: one ssh call to `ControlPlane`; five base64 lines over stdin; exit 90/92/93 = refused before a change, 95 = put back; `docker compose up -d --no-deps --pull never rabbitmq orchestrator`; `NexusFleet.ServerFilesFailed`), `Set-NexusBrokerPermission.ps1` (`set_permissions` plus `set_topic_permissions` or `clear_topic_permissions`); `Get-NexusBrokerPermission -NodeRouting` (K51: a NexusInfra with the feature `node-routing`, read from the step context's `Features`) gives only the own queue `nexusinfra.node-commands.<node>` and the own routing keys, AgentContainer then sets `REPORT_KEYS=node` and `Complete` deletes the old queue; `BrokerUser.ps1` (26, `-Switch 'Broker.PerNodeUser'`: Test asks the broker and reads the agent's env file (`sudo -n sed`); Apply makes the user or a new password when the agent has none for it (48 hex; the broker gets only `ConvertTo-NexusBrokerPasswordHash`'s salted SHA-256 hash through `rmq_import`, the password only the agent's env file), always `set_permissions`, hands `State.BrokerUrl` + `State.BrokerUrlChanging` to AgentContainer, whose Test is then false and whose Apply writes that URL; Rollback deletes only a user this run created), `AgentToken.ps1` (27, K50: with `Agent.PerNodeToken` (on) and a NexusInfra that names `agentToken` in `GET /nodes`, else already done: Test compares NexusInfra and `AGENT_TOKEN` in the env file; Apply `POST /nodes/<id>/agent-token` → `State.AgentToken`, which AgentContainer writes as both `AGENT_TOKEN` and `INTERNAL_API_TOKEN` (`State.AgentTokenChanging` makes its Test false); off: `DELETE`; Rollback deletes a token this run made; `-Force` replaces only one that does not work), `RegisterNode.ps1` (20: `POST /nodes`, with `connection: outbound` and no agentUrl for a `reach: outbound` host; rollback deletes a record this run created, and gives a record it changed its old labels back from `State.PreviousRecord`, #244), `AgentContainer.ps1` (30: Test inspects every setting incl. the three silent ones; Apply first pulls the image in a command of its own (a failed pull changes nothing; Rollback does nothing until `State.AgentChanged`, #279), keeps the running agent, then writes `/etc/nexusinfra/agent.env` mode 600 from two stdin lines, then `docker run --env-file`; for `reach: outbound` no published port, a link token minted with `POST /nodes/<id>/link-token` as a third stdin line, and `AGENT_LINK_URL` (a `ws://` link only with `Api.AllowUnencryptedHttp`); a running agent is stopped and kept as `<ContainerName>-previous` with its env file as `.previous`: rollback brings it back and starts it, `Complete` removes both (K26, #243); an outbound host whose link is up keeps its link token (read on the host from the agent kept as `-previous`, an empty third stdin line) instead of a new one; rollback never removes the backups volume), `VerifyHealthy.ps1` (40: polls `GET /nodes`, attempts = time-out / interval; when AgentContainer started an agent this run (`State.AgentStarted`) never "already done" and waits `DegradedAfterSeconds` first, so the old agent's last heartbeat cannot count), `AgentProxy.ps1` (35, K33: with `Agent.Proxy.Enabled` and `reach: direct`, Caddy (`Agent.Proxy.Image`, pinned) on the host network on `Agent.Proxy.Port` (9101) in front of the agent, which AgentContainer then publishes on `127.0.0.1` only (checked with `docker port`); Caddyfile from `ConvertTo-NexusCaddyfile` written by a quoted heredoc, `abort` for every address outside `AllowFrom`; Test compares image, restart policy, network `host`, and the Caddyfile's SHA-256 (`Get-NexusAgentProxyHash`) as container label and as `sha256sum` of the file; a running proxy kept as `<ContainerName>-previous` with `.previous` Caddyfile, Rollback restores, Complete removes; off or outbound: removes a proxy that still runs; with `Agent.Proxy.Tls.Enabled` (K34): Apply makes a certificate with `New-NexusNodeCertificate` for the agentUrl's host, sends it and its key as two base64 stdin lines (`install -m 600 /dev/null` then `tee`) into `Tls.CertificateFile`/`KeyFile`, mounts both into Caddy (`https://:<Port>`, `tls /etc/caddy/agent.crt /etc/caddy/agent.key`) with the label `nexusfleet.certificate=<SHA-256>`; Test reads the certificate back (`base64 -w 0`) and checks it with `Test-NexusNodeCertificate` plus the label; the files move to `.previous` like the Caddyfile; a certificate left with TLS off is removed), `AgentReachable.ps1` (50: `GET /nodes/<id>/disk`, where NexusInfra calls the agent itself: healthy only proves node → broker, this proves orchestrator → agent and the shared token; changes nothing). `-Force` (context `Force`) makes the AgentContainer Test false: the way to apply a changed secret. NexusInfra's `GetSecrets` (K28): `Get-NexusAgentSecret` + `Assert-NexusBrokerUrl`. `Portainer/` (K27–K29, Portainer CE 2.x; `docs/connectors.md#portainer` lists what was verified where): `Connector.ps1` (config sections Api/Portainer/PortainerAgent, agent section `PortainerAgent`; `Connect` `GET /users/me` Role 1 = admin, else `NexusFleet.NotPlatformAdmin`, a non-API answer `NexusFleet.NotPortainer`; `GetNodes` `GET /endpoints?excludeSnapshots=true`, Status 1/2 → healthy/offline, Type 4/7 outbound; `RemoveNode` `DELETE /endpoints/<id>`; `GetServers` the containers of each agent environment (Type 2) via the Docker proxy, id `<env>:<container 12>`, the agent itself left out; `InvokeServerAction` one `POST .../docker/containers/<id>/<action>` each, `NexusApi.NotModified` = success; `GetHostChecks` AgentPort, `reach: outbound` refused; `GetSecrets` `AgentSecret` given or stored under `Portainer.AgentSecretName`), `Invoke-NexusPortainerApi.ps1` (the only caller of Portainer: `Invoke-NexusApi -TokenHeader <Portainer.ApiKeyHeader> -Platform Portainer`, `-Form`), steps `PortainerAgent.ps1` (20: `-p <Port>:9001`, socket, volumes, `--restart`, `AGENT_SECRET` over stdin into `PortainerAgent.EnvFile`; Test reads only whether the secret is set; the image pulled first in a command of its own, then the running agent kept as `-previous` like K26, and Rollback does nothing until `State.AgentChanged` (#305, as #279)), `RegisterEnvironment.ps1` (25: `POST /endpoints` multipart, EndpointCreationType 2, `tcp://<host>:<port>` of the host's `agentUrl` (K38; no port in it → `PortainerAgent.Port`, read from the text because `[uri]` reports the scheme's 80/443), TLS + skip verify; a `500` (the agent just started and does not answer yet) tried again every `PollIntervalSeconds` up to `VerifyTimeoutSeconds`; another URL/group → `PUT`; another type → refused; rollback deletes what it created or puts the old URL/group back), `VerifyEnvironmentUp.ps1` (45: `POST /endpoints/<id>/snapshot` then `GET /endpoints/<id>` Status 1, attempts = `Portainer.VerifyTimeoutSeconds` / `PollIntervalSeconds`; never in order after `State.AgentStarted`). Step names are unique over all platforms and the Portainer orders (20/25/45) avoid 30–39 and ≥ 50, because NexusInfra's tests list `Get-NexusStep` without `-Connector`. Tests in `tests/connectors/<Name>/`; Portainer's use `FakePortainer.ps1` (`Starting`: POST /endpoints answers 500 that many times), and `Portainer.Integration.Tests.ps1` runs against the Portainer lab |
| `src/transports/` | `Invoke-NexusHostCommand`: one command on one host over native ssh (E1): BatchMode, ConnectTimeout, keepalive (`ServerAliveInterval`/`CountMax` when given; `Get-NexusSshParameter` passes `Ssh.ServerAliveIntervalSeconds`, 0 = off), accept-new, LogLevel=INFO (Windows OpenSSH 9.5 reports a refused connection only at INFO; the known-hosts notice is filtered out), `-n` without input, secret as stdin bytes, strict host/user validation; `-Password` (only preparing a host, K24): `BatchMode=no`, `NumberOfPasswordPrompts=1`, `IdentitiesOnly` with a key. `Invoke-NexusSshClient`: the minimal wrapper around `ssh` (seam for tests; covered by the Integration test against the E1 lab container); `-AskPass` sets `SSH_ASKPASS`/`SSH_ASKPASS_REQUIRE=force`/`NEXUSFLEET_SSH_PASSWORD` only while ssh runs (process-wide: never from parallel runspaces). `New-NexusAskPassFile`: the askpass program (sh, mode 700; `.cmd` on Windows that starts this pwsh), holds no password. Jump hosts (K25): `-JumpHostName/-JumpPort/-JumpUserName/-JumpKeyFile` add `ProxyCommand` from `Get-NexusSshProxyCommand` (a second ssh with `-W "[%h]:%p"`, BatchMode, accept-new, key and known_hosts; ssh by full path from `Get-NexusSshPath`; paths double-quoted, `%` doubled, `"` `$` backtick refused) and `HostKeyAlias=<host>:<port>@<jump>:<port>`; not `ssh -J` (no options for the second ssh) |
| `src/api/` | `Invoke-NexusApi` — the **only** place that calls a platform's REST API. Bearer token as SecureString, or with `-TokenHeader` in that header (Portainer `X-API-Key`, K27), `-Form` multipart, `-Platform` name in messages, `{ error }` or `{ message, details }` read, 304 → `NexusApi.NotModified`; time-out, retries a 429 for every method (refused before NexusInfra sees it) and only GET after network errors/502-504 (doubling delay), error ids `NexusApi.Unauthorized/Forbidden/NotFound/Conflict/Unavailable/Unreachable/RequestFailed/UnencryptedNotAllowed/CertificateNotTrusted` (an `AuthenticationException` inside the `HttpRequestException`, never retried), `-SkipCertificateCheck` only from `Api.SkipCertificateCheck` (K40), token over `http://` only to loopback unless `-AllowUnencryptedHttp` (K5) |
| `src/tui/` | The menus (K47, no external library): `Test-NexusScreen` (a person, output not redirected, `TERM` not `dumb`), `Read-NexusKey` (the only `[Console]::ReadKey`; polls `KeyAvailable` so Ctrl+C works), `Get-NexusScreenSize`, `Format-NexusLine` (any text as exactly one line, cut to the width; every line drawn goes through it), `Format-NexusMenu` (text only: cursor `>`, `[x]`, `Bad` red, scrolls, cuts to the width, `NO_COLOR`), `Write-NexusScreen` (the only cursor escape codes; `-FullScreen` = the terminal's second screen), `Select-NexusItem` (the loop; items are hashtables Label/Detail/Bad/Value; `-Multiple`, `-Required`, `-Refresh` (F5 returns `'(refresh)'`); returns the values, nothing after Esc), `Invoke-NexusScreenAction` (command text, `-Plan`, question default no, `-Action`, error as one sentence), `Format-NexusProgress` (text of the live board: average bar, per host bar of finished steps, time, step; busy and failed first when not all fit), `Write-NexusProgressBoard` (draws it only when it changed; `-Clear`), `Get-NexusHostLog` (last lines over the ten newest runs), `Show-NexusNodeScreen`, `Show-NexusServerScreen` (backups only when the connector has `InvokeBackup`; no kill). Tests in `tests/tui/` (`ScreenKeys.ps1`: a queue of fake keys) |
| `src/public/` | The exported cmdlets. `Show-NexusFleet` (the TUI's start menu: connects with the stored token, machines, servers, guided setup (NexusInfra only), connect; no logic of its own, one run folder per session; `NexusFleet.NoScreen`). `Connect-NexusFleet` (`-Platform`, default and must-equal the config's `Platform`, else `NexusFleet.PlatformMismatch`; the token check is the connector's `Connect` operation; session with `Platform`; `-BaseUrl` / `-AllowUnencryptedHttp` remembered after success with `Save-NexusUserConfig` (warns when a local file overrules it); no token given or stored (`TokenNotStored`/`SecretManagementMissing`) → asks via `Read-NexusAnswer` and stores it (a failed store only warns; `-Save` failing is an error); `NexusFleet.TokenEmpty`) and `Connect-NexusInfra` (its short form, `@PSBoundParameters`). `Connect-NexusFleet` gives the one warning of a session about a token over `http://` to another machine (K5), keeps `$script:NexusSession` with the `Features` the connector reports (e.g. `agent-link`) and `PublicUrl` (the connector's `PanelUrl`, NexusInfra's `GET /config` `panelUrl`, when connected on localhost, else `BaseUrl`; K25), and `-Save` stores the token via SecretManagement with ShouldProcess. `Import-NexusInventory` (JSON `defaults` + `hosts` → `NexusFleet.Host` objects one by one; validates name `^[a-z][a-z0-9-]{0,62}$`, address with the transport's pattern, port, user, agentUrl; `reach` direct|outbound (outbound: no AgentUrl); refuses duplicates; warns on unknown fields; reports all problems at once, via `ConvertTo-NexusHostList`; without `-Path` the user folder's `inventory.json`). `Start-NexusFleetSetup` (the guided setup, interactive only: requirements → `Connect-NexusInfra` (retry/stop) → agent secrets (read from NexusInfra's `.env` with `Get-NexusControlPlaneSecret` — `server` over ssh or `here` — and its place saved with `Save-NexusUserConfig`; or typed: `ConvertTo-NexusBrokerUrl` + `Assert-NexusBrokerUrl`, `Set-NexusAgentSecret` only when `Test-NexusSecretStorage` and the user says yes) → hosts via `Read-NexusSetupHost` and `Test-NexusHost -InputObject` (each failed check's Detail with its `Fix:`, retry/skip; only SshAuth/Sudo failing → also `prepare`: password once, `Get-NexusSshKey` + `Invoke-NexusHostBootstrap`, K24; `Get-NexusHostReadiness` first picks NexusFleet's own key for a host prepared before) → `Install-NexusNode -WhatIf` plan → confirm → `Install-NexusNode -Confirm:$false` → `Get-NexusFleetStatus`; offers `Save-NexusUserInventory`; steps 2, 3 and the check of one machine are `Connect-NexusSetupPanel`, `Get-NexusSetupSecret`, `Confirm-NexusSetupHost` in `src/utils/`; keeps an existing connection after a yes; `NexusFleet.SetupRequirementMissing`; no install logic of its own). `Add-NexusNode` (`-Address` one or many hosts, also from the pipeline (lines of a text file; empty lines and `#` skipped, #232), or `-Path` an inventory file through `Import-NexusInventory` (parameter set `Inventory`, #233), so fresh hosts in a file are prepared too: entries → `ConvertTo-NexusHostList` (the checks shared with `Import-NexusInventory`) → `Install-NexusNode` (no second path; `-WhatIf`/`-Confirm` inherited), name `node-<address>`; `-JumpHost`/`-JumpKeyFile` for private networks (K25); successful hosts recorded with `Save-NexusUserInventory` in `<user folder>/inventory.json` (K21); first the session and (not with `-WhatIf`) the agent secrets via the connector's `GetSecrets` (K28), handed to `Install-NexusNode` under the same names, so nothing is asked or touched when the install could not run (#224); then per host one after the other `Get-NexusHostReadiness`, and a NeedsKey/NeedsSudo host is prepared with `Invoke-NexusHostBootstrap` (K24): `-Password`/`-SudoPassword`, or asked once via `Read-NexusAnswer` only when `Test-NexusInteractive`; `-WhatIf` only warns; `NexusFleet.HostInvalid`). `Get-NexusFleetStatus`, `Test-NexusHost` and `Sync-NexusFleet` without input (`$MyInvocation.ExpectingInput` false, nothing bound) use the recorded hosts of the user folder (#228; status: only when the file exists, else the platform's view and a warning when empty; Test/Sync: `Import-NexusInventory`'s `InventoryNotFound`); Remove/Update always need explicit hosts. `Test-NexusHost` (collects hosts in `process`, runs `Invoke-NexusHostPreflight` per host in `end` through `Invoke-NexusHostLoop`; never stops on one host). `Install-NexusNode` (per host `ShouldProcess` before the loop → `PlanOnly`; agent secrets from the connector's `GetSecrets` (K28) with the given `-RabbitMqUrl`/`-InternalApiToken`/`-AgentSecret`: NexusInfra parameters, else stored (`Agent.SecretNames`), else NexusInfra's `.env` (`Get-NexusAgentSecret`, K23); Portainer `-AgentSecret` else stored; only when something is installed; every secret `GetSecrets` gave redacted; `Invoke-NexusHostInstall` through `Invoke-NexusHostLoop`). `Get-NexusFleetStatus` (optional pipeline hosts; the connector's `GetNodes` once, failure is a warning not an error; hosts via `Get-NexusHostStatus` through `Invoke-NexusHostLoop`; merge with `ConvertTo-NexusNodeStatus`: inventory order, then nodes only the platform knows; `Ok` + `Problem`). `Export-NexusFleetStatus` (JSON `{generatedAt, nodes}` or CSV, format from extension or `-Format`, times ISO-8601 UTC, ShouldProcess). `Remove-NexusNode` (ConfirmImpact High, per host `ShouldProcess` → `PlanOnly`; `Invoke-NexusHostRemoval` through `Invoke-NexusHostLoop`; `-IgnoreUnreachableHost` for a machine that is gone). `Set-NexusAgentSecret` (asks only missing broker user/password/`INTERNAL_API_TOKEN` via `Read-NexusAnswer`, builds `amqp://user:pass@Broker.Host:Broker.Port` URL-encoded, `Assert-NexusBrokerUrl`, stores both with ShouldProcess; parameter set `Portainer`: only `-AgentSecret`, stored under `Portainer.AgentSecretName`, asks nothing; `NexusFleet.AgentSecret`). `Install-NexusNode` checks the broker URL with `Assert-NexusBrokerUrl` (also: not on localhost) before the loop, and for outbound hosts the agent link URL (`NexusFleet.AgentLinkLoopback`); with `Agent.Proxy.Tls` it refuses a direct host whose agentUrl is not `https://` (`NexusFleet.AgentUrlNotHttps`) and makes the CA once before the loop (`Get-NexusCertificateAuthority -Create`, not in a dry run). `Export-NexusFleetCertificate` (K34: writes the CA's public certificate, made the first time, for `NODE_EXTRA_CA_CERTS`; ShouldProcess; `NexusFleet.CaCertificate`). `Sync-NexusFleet` (drift: `Invoke-NexusHostInstall -PlanOnly` per host through the loop → `ConvertTo-NexusSyncResult`; nodes not in the inventory (the connector's `GetNodes`) reported as Unmanaged; ConfirmImpact High, `ShouldProcess` per drifted host, repair by calling `Install-NexusNode -Confirm:$false`; `NexusFleet.SyncResult`). `Update-NexusNode` (rolling maintenance: hosts one after the other in this runspace, never parallel; ConfirmImpact High, `ShouldProcess` per node → `PlanOnly`; `Invoke-NexusHostMaintenance` per node; the first failure stops the run, the rest `NotRun`; `-Servers Keep|Stop|Move` (default `Maintenance.Servers`; Move needs the connector's `MoveServer`, else `NexusFleet.MaintenanceUnsupported`); secrets passed on to `Install-NexusNode`; every platform whose connector has `GetNodes` (Portainer without a drain, K39), else `NexusFleet.MaintenanceUnsupported`). `Add-NexusNode` and `Sync-NexusFleet` take `-AgentSecret` (Portainer) like `Install-NexusNode` (#285). `Connect-NexusFleet` keeps `SkipCertificateCheck` (config `Api.SkipCertificateCheck`, K40) in the session and warns once when it is on. `Get-NexusServer` (the connector's `GetServers`: for NexusInfra `GET /deployments` page after page, `Servers.PageSize`; filters `-Node`, `-Status`, `-Name`; `NexusFleet.Server`). `Invoke-NexusFleetAction` (the connector's `InvokeServerAction`: for NexusInfra `POST /deployments/bulk` in batches of `Servers.BulkMaxIds`; ids from the pipeline by property name, one `ShouldProcess` for the group, `NexusFleet.ActionResult` per server; a failed batch does not stop the next). Backups (K30–K32; NexusInfra makes and removes them, NexusFleet never deletes one): every backup cmdlet takes `NexusFleet.Server` objects from the pipeline (`-Server`, parameter set `Server`) or, without input, the connector's `GetServers` with `-Node`/`-Name` (`Resolve-NexusServerList`: an empty pipeline is none, never all); servers one after the other in this runspace, a failing server gets its own result. `Get-NexusBackup` (the connector's `GetBackups` per server → `NexusFleet.Backup`; an unreadable server is a non-terminating `NexusFleet.BackupListFailed`). `Backup-NexusFleet` (without input only `running` servers; `ShouldProcess` per server → `PlanOnly`; the connector's `InvokeBackup`; `NexusFleet.BackupResult` with `Expired` (old backups the platform's retention removed), a time-out (`NexusApi.Unreachable`) gets the hint that the node may still finish, a failed off-site copy is a warning). `Test-NexusBackupRetention` (policy from `-KeepLast`/`-KeepDays`, else `Backup.KeepLast`/`KeepDays`; `Get-NexusServerRetention` per server → `NexusFleet.RetentionStatus`; changes nothing). `Set-NexusBackupRetention` (ConfirmImpact High; no policy → `NexusFleet.BackupRetentionNotSet`; a server that is `Ok` is left alone; else `ShouldProcess` per server (with the number that would go) and the connector's `SetBackupRetention`; `NexusFleet.RetentionResult` with `Changed`, `Removed`). Every exported cmdlet must pass the help test in `tests/NexusFleet.Tests.ps1` |
| `src/utils/` | Safe route (K52): `Set-NexusSetupProtection` (the setup's one question: TLS to the broker, and with NexusInfra 0.4 to the agent proxy; default yes; saves `Agent.Proxy.*`/`Broker.*` and returns the config read again), `Install-NexusSetupServerFile` (K55: offers to do the server step over ssh, deletes the local files after it worked; `no` → the two commands), `Wait-NexusPanel` (`GET /config` until it answers), `Resolve-NexusAddress` (IPv4 first, `-All` for every one; nothing when unknown), `Get-NexusServerFileCommand` (text only: the copy command and the one to run on the server). `Save-NexusUserConfig` (`'Section.Key' = value`, or deeper such as `Agent.Proxy.Tls.Enabled`, into `<user folder>/config.psd1`, keeps the rest; written with `ConvertTo-NexusPsd1`, a small psd1 writer), `Save-NexusUserInventory` (K21: records hosts in `<user folder>/inventory.json`, replacing the same name or address:port; an agentUrl only when it is not the default), `ConvertTo-NexusHostList` (entries + defaults → `{ Hosts, Problems }`; only address and user required, a missing name is `Get-NexusNodeName`, a missing location `default`, #231; `jumpHost`/`jumpKeyFile` → `JumpHost` as `user@host:port` via `ConvertFrom-NexusJumpHost`, `""` turns a default off, duplicates per jump host, K25), `Test-NexusLoopbackHost` (localhost/127.x/::1: refused as broker or agent link for a node, K25), `Test-NexusAddressRange` (exactly one IP address or CIDR range: the entries of `Agent.Proxy.AllowFrom`, K33), `ConvertTo-NexusCaddyfile` (the agent proxy's Caddyfile, LF only, one final line break, so its hash is the file's), `Get-NexusAgentProxyHash` (its SHA-256, lower-case hex), `Get-NexusDefaultAgentUrl` (scheme, address with IPv6 brackets, port), `Copy-NexusHashtable` (case-insensitive copy of a JSON table), `Get-NexusContainerUndoScript` (K48), `Get-NexusAgentPort` (the agent section of the config's platform (`Get-NexusAgentConfig`; Portainer: `PortainerAgent.Port`, K38): `Proxy.Port` with the proxy on, else `Port`: the port of a host's default agentUrl; `Import-NexusInventory`, `Add-NexusNode`, the setup), `Get-NexusAgentScheme` (`https` with proxy and `Agent.Proxy.Tls` on, else `http`; passed as `ConvertTo-NexusHostList -AgentScheme` by the same callers), TLS to the agent proxy (K34, K43, K44): `Get-NexusCertificateAuthority` (the CA's public certificate from `<user folder>/tls/nexusfleet-ca.pem`; `-Create` makes it once: ECDSA P-256, 10 years, `CA:true` pathlen 0, .NET `CertificateRequest`; `NexusFleet.CaMissing`), `Save-NexusCaKey`/`Get-NexusCaKey` (the only two that know where the CA key lives: Windows DPAPI `nexusfleet-ca.key.clixml`, Linux/macOS `nexusfleet-ca.key` mode 600 in a 700 folder, made empty with its mode first; never overwritten; read refused when group/others have bits, `NexusFleet.CaKeyUnprotected`), `New-NexusNodeCertificate` (key + certificate for one address: IP or DNS SAN, serverAuth, AKI/SKI, random serial, never past the CA; returns `CertificatePem`, `KeyPem`, `Thumbprint` SHA-256, `NotAfter`), `Test-NexusNodeCertificate` (plain-words problems: unreadable, not of this CA (`X509Chain` CustomRootTrust, no revocation), not for the address (`MatchesHostname`), within `RenewDays`), `Read-NexusLocalFile` (a local file, else `sudo -n cat` on Linux/macOS: the control plane's root-only `.env`), `Get-NexusUserFolder` (K19: `%APPDATA%\NexusFleet`, `~/.config/nexusfleet`, or `$env:NEXUSFLEET_HOME`, which every test that could touch your files sets to TestDrive; holds `config.psd1`, `secrets/`, `logs/`), `Initialize-NexusRunContext` (RunId, log folder `<Log.Directory or <user folder>/logs>/<RunId>/`, secrets; a plain object so it can go into runspaces via `$using:`; while `$script:NexusActiveRun` is set it returns that run with the new secrets added: a cmdlet that calls others (Add, Update, Sync, the setup) sets it in `try`/`finally`, so one command is one folder, #245), `Add-NexusLogSecret` (a secret born during the run, e.g. a link token, added under a `Monitor` lock: parallel runspaces share the run context), `Write-NexusLog` (one line per event, one file per host + `run.log`, redaction of context secrets and `nxi_` tokens, writes under `-WhatIf` too). `Get-NexusConfig` (reads `config/nexusinfra.psd1`, then `<user folder>/config.psd1` (`-UserPath`), then optional `nexusinfra.local.psd1` (warns about a near miss such as `nexusinfra.local.psd` when that file is missing), or the override `$env:NEXUSFLEET_CONFIG` names (must exist), validates every value with a rules list (a key is found with `ContainsKey`, so an empty list `@()` is a value, not "missing"), reports all problems at once), `Merge-NexusHashtable` (deep merge, warns on unknown keys), `Write-NexusProgress` (a host notes State/Step/Done/Total in `RunContext.Progress`, a `ConcurrentDictionary` shared by the runspaces; called by `Invoke-NexusStepSequence`, `Invoke-NexusHostInstall` and the loop; draws itself only when `$script:NexusProgressBoard` is set, i.e. one after the other), `Get-NexusSession` (the connection or `NexusFleet.NotConnected`), `Get-NexusStoredToken` / `Save-NexusStoredToken` (the only two that know where a secret lives: `Get-NexusSecretStore` (K20, decided 2026-12-10: `Secrets.Store` default Auto = DPAPI file `secrets/<name>.clixml` on Windows, SecretManagement on Linux/macOS; File refused there) — a Windows read falls back to SecretManagement; clear errors), `Assert-NexusBrokerUrl` (before any host: amqp(s), user, password, no `<` `>` (also encoded); host ≠ `Broker.Host` only warns; `NexusFleet.BrokerUrlInvalid` never shows the URL), `Read-NexusAnswer` (the only `Read-Host` caller: prompt, default in brackets, `-AsSecureString`, `-Choice` (a `Select-NexusItem` menu when `Test-NexusScreen`, else word or first letter, asks again otherwise); with redirected input (`Test-NexusInputRedirected`) a secret is read with `Read-NexusInputLine` (not shown; `Read-Host -AsSecureString` ends pwsh there, plain `Read-Host` echoes), and the end of input is `NexusFleet.InputEnded`, #226; mock it in tests). Guided setup helpers: `Write-NexusSetupMessage` (the wizard's only text output, `Write-Information`, and every non-empty line also into the active run's log; mock it to check explanations), `Test-NexusSetupRequirement` (PowerShell 7.6+, ssh client, each with a `Fix:` per OS), `Test-NexusSecretStorage` (file store, or SecretManagement with a vault), `Read-NexusSetupField` (one host field until `ConvertTo-NexusHostList` accepts it), `Read-NexusSetupHost` (one host entry, defaults from the previous one, checked against those entered before). `ConvertTo-NexusBrokerUrl` (user/password/host/port → encoded `amqp://` URL as SecureString, `amqps://` with `-Tls` = config `Broker.Tls`, K35; `Set-NexusAgentSecret`, the wizard and the `.env` reader), `ConvertFrom-NexusEnvFile` (a `.env`'s text → hashtable: comments, `export`, one pair of quotes), `Get-NexusControlPlaneSecret` (K23: the agent's values from NexusInfra's `.env`, on this computer or on the control plane over ssh with `cat` / `sudo -n cat`; broker URL with `Broker.Host` and the `.env`'s `BROKER_PORT` (with `Broker.Tls` always `Broker.Port`); `NexusFleet.EnvFileNotSet/EnvFileUnreadable/EnvFileIncomplete`, each with a `Fix:`), `Get-NexusAgentSecret` (the order: parameters → stored by `Set-NexusAgentSecret` → the `.env`; only "nothing stored" falls through; nothing stored and no `ControlPlane.EnvFile` → `NexusFleet.AgentSecretMissing` naming every way, the `.env` first, #225), `Get-NexusNodeName` (`node-<address>`; `Add-NexusNode` and the wizard), `Get-NexusSshKey` (K24: `-KeyFile` + its `.pub` or `ssh-keygen -y -P ''`, else NexusFleet's own `ssh/nexusfleet_ed25519` in the user folder, made once with `ssh-keygen`), `Test-NexusInteractive` (a user session and input not redirected; any host, the VS Code terminal too, #227), `Get-NexusSshParameter` (the `Invoke-NexusHostCommand` splat of one host: inventory address/port/user/key + config time-out/known_hosts, plus the jump settings of a host with `JumpHost`, the jump key defaulting to `KeyFile`), `Get-NexusApiParameter` (the `Invoke-NexusApi` splat of the session, `SkipCertificateCheck` included), `Get-NexusAgentLinkUrl` (the `ws(s)://` URL an outbound agent dials: `Agent.Link.Url` or the panel address plus `Agent.Link.Path`), `Get-NexusPublicUrl` (the session's `PublicUrl`, else `BaseUrl`: the panel address nodes are told), `Get-NexusUrlPassword` (the password inside the broker URL, registered as a log secret of its own), `ConvertFrom-NexusFactLine` (the key=value lines a host prints → hashtable; first `=` splits), `Resolve-NexusServerList` (the servers of a backup cmdlet: the pipeline's, else `GetServers` with filters), `Get-NexusExpiredBackup` (the backups a policy no longer keeps: NexusInfra's rule, newest always kept; only to report, K31), `Format-NexusRetention` (a policy in words), `ConvertTo-NexusUtcTime` (an API time, `[datetime]` or ISO text, as UTC), `Invoke-NexusHostLoop` (the per-host loop of the cmdlets: `-ThrottleLimit 1` sequential, else `ForEach-Object -Parallel` with the module imported per runspace; in a terminal with a `RunContext` the live board and `-AsJob`, so this runspace can draw, else `Write-Progress`; removes its job in `finally`; a host whose work throws, or whose runspace cannot load the module, still gets a result from `-FailureFunction`). All internal (not exported) |
| `runner/` | K22 (confirmed 2026-12-09, `docs/panel-integration.md`): the HTTP service behind the panel's "New node" button. `NexusFleetRunner.ps1` (settings from the environment, optional `NEXUSFLEET_AGENT_IMAGE` → `Agent.Image`, data folder with its own SSH key and config, routes `/health` `/ssh-key` `/jobs` `/jobs/<id>` with the internal token, `Send-NexusRunnerAnswer` (a caller that left is a warning, never the end of the runner, #288), a queue of one job at a time, `Invoke-NexusRunnerInstall` = `Connect-NexusInfra` + `Add-NexusNode`; optional job fields `password`/`sudoPassword` (K24) kept as `HostSecret` next to the job like the token, dropped at start, passed as `-Password`/`-SudoPassword`), `Start-NexusFleetRunner.ps1` (`HttpListener` loop, `Start-ThreadJob`), `Dockerfile` (non-root, volume `/data`). Not shipped by the build; tested in `tests/runner/`, the image built and checked in CI's build job |
| `config/` | `nexusinfra.psd1` (`Platform`: the connector of a run; every NexusInfra-specific value: `Api`, `Agent` (incl. `EnvFile`, `SecretNames`, `Proxy`: the agent proxy of K33, on by default (K54), an empty `AllowFrom` is worked out; `Proxy.Tls` (K34): `Enabled` (`'Auto'` = on with a NexusInfra that has `agent-ca`; needs the proxy), `ValidDays` 365, `RenewDays` 30 (< ValidDays), `CertificateFile`/`KeyFile` on the host), `Docker`, `Broker` (as the nodes reach it; `PerNodeUser` (K45, off; needs `ControlPlane.Host`/`User`, else the config is refused) and `ContainerName` (`nexusinfra-rabbitmq`); `Host = ''` = the host of the session's `PublicUrl`, else `Api.BaseUrl`, derived in `Get-NexusConfig`), `ControlPlane` (K23: where NexusInfra's `.env` is — `EnvFile`, and `Host`/`User`/`Port`/`KeyFile` for one on the control plane over ssh; only the place is saved, never the values), `Ssh`, `Preflight`, `Install`, `Health`, `Maintenance` (`Servers`, `StopTimeoutSeconds`, `MoveTimeoutSeconds`), `Secrets` (`Store`: Auto (default, K20)/File/SecretManagement), `Log` (`Directory`: where the run folders go, '' = the user folder's `logs/`; `KeepRuns`: the oldest beyond this number are removed), `Servers` (`PageSize`, `BulkMaxIds`), `Backup` (`KeepLast`, `KeepDays`: the policy every server should have, 0 = no limit; `TimeoutSeconds`: one backup, max 300); checked against NexusInfra `docs/images.md`; `Portainer` and `PortainerAgent`, read only with `Platform = 'Portainer'`, where `Api` describes the Portainer server (`BaseUrl` with `/api`, K27); `Api.SkipCertificateCheck` (off; K40) for a self-signed certificate), local overrides in git-ignored `nexusinfra.local.psd1`; `inventory.example.json` (format example; your own `inventory.json` is git-ignored) |
| `tests/` | Pester, mirrors `src/`. `tests/NexusFleet.Tests.ps1`: manifest, loader, exports, and the help quality test (description, parameters, two explained examples that parse, INPUTS/OUTPUTS/NOTES/LINK, about topic), plus for every function of `src/` (internal too) that its help parses and describes every parameter (#242). `tests/Quality.Tests.ps1`: every config key has a rule, every error id is tested, every Markdown link and help link resolves, every script is named in its folder's README. `tests/NoPrompt.Tests.ps1` (#181): `Read-Host` only in `Read-NexusAnswer` (syntax tree), and every exported cmdlet with all its parameters asks nothing (case names in `BeforeDiscovery`; a new cmdlet must be added; `Start-NexusFleetSetup` and `Show-NexusFleet` excepted; `ReadKey` only in `Read-NexusKey`) |
| `lab/` | Experiments (phase 1), not part of the module, but linted; index in `lab/README.md`. `E0-baseline/` (the protocol of the baseline measurement: one node by hand per NexusInfra's guide, against the demo's times; Tom measures), `E1-transport/` (Docker lab targets + transport comparison; keys in git-ignored `.keys/`), `E2-concurrency/` (benchmark), `E3-mocks-parallel/` (Pester proof), `E4-token-scopes/` (source notes, confirmed live). `demo/`: `Invoke-NexusDemo.ps1` (preflight, plan, install, second run, status; times per phase; checks the three criteria; writes `demo/results/<time>/`, git-ignored), `Invoke-NexusLabDemo.ps1` (the demo on the node lab in one command: `NEXUSFLEET_CONFIG` on the lab override, the lab token, every lab host plus `node-broken`, then the backup extra on `backup-demo` (a failure there is a check that does not hold, never a criterion); returns `Backup`; run by CI), `Invoke-NexusBackupDemo.ps1` (K37: the backup extra on one running server: `-KeepLast` + 2 backups, list, `Test-`/`Set-NexusBackupRetention`, second run; times per phase, five checks; section "Backups (extra)" appended to `-Folder`'s `summary.md`, `backup.json`) and `README.md` (what lab VMs need; section 5: the backup extra on them). `vm-template/`: `prepare-template.sh` (on a fresh Ubuntu VM: user `fleet`, key-only SSH, DHCP on every `en*` card, first-boot host keys and hostname from the machine-id, IP on the console, power off) and `New-NexusLabVm.ps1` (Windows: VirtualBox linked clones, IP via MAC, snapshot `fresh`). `portainer-lab/` (#270): `docker-compose.yml` (Portainer CE 2.45.5 by digest, `--http-enabled` + `--admin-password-file`, `AGENT_SECRET`; API `127.0.0.1:29000`, its own HTTPS `127.0.0.1:29443`; two hosts of the node-lab image, ssh `127.0.0.1:2241/2242`, network `172.29.60.0/24`) and `Start-PortainerLab.ps1` (secrets, admin password file, API key with `POST /users/<id>/tokens`, writes `.keys/api-key`, `portainer.lab.psd1` (`Platform = 'Portainer'`, agent image by digest) and `inventory.lab.json` (agentUrl = the lab-network address, K38); `compose up` through the node lab's `Invoke-NexusLabRetry.ps1`; `-ShowLogs`, `-Remove`). `demo/Invoke-NexusLabDemo.ps1 -Platform Portainer` runs the demo there (`Invoke-NexusDemo.ps1 -AgentSecret`). `node-lab/`: `Start-NodeLab.ps1` starts a NexusInfra control plane (published images, default `0.4.1-community`, gateway `127.0.0.1:29400`) and three fresh Ubuntu hosts as privileged containers (ssh `127.0.0.1:2231/2232/2233`, fixed addresses `172.29.50.x`; node3 is the outbound host), a `control-plane` container (K46: ssh `127.0.0.1:2230`, user `fleet`, Docker client with this machine's socket; the broker is `container_name: nexusfleet-node-lab-rabbitmq`; the lab config sets `ControlPlane` and `Broker.ContainerName`, `PerNodeUser` stays off), exports the NexusFleet CA of the user folder to `.keys/nexusfleet-ca.pem` before `compose up` (the orchestrator trusts it through `NODE_EXTRA_CA_CERTS` and a read-only volume, as `docs/security.md` tells an admin; K34), and writes key, lab secrets, API token, config override (incl. the `ws://` agent link) and inventories (`inventory.lab.json` direct, `inventory.outbound.json` outbound) to the git-ignored `node-lab/.keys/`; `-Remove` stops it; `-WithRunner` (profile `fleet`) also starts NexusFleet's runner (172.29.50.40, `FLEET_RUNNER_URL`, `NEXUSFLEET_AGENT_IMAGE` = the lab's agent image) and node4 (172.29.50.24, ssh 2234, user `fresh` with `FRESH_PASSWORD`, set by `chpasswd` over stdin after start, never a build arg; sudo with a password), for `Test-NexusPanelInstall.ps1` (the panel's New node button through the API as the signed-in admin: install with the password, a second press without it, node healthy, password in no answer, job tokens revoked; `TestResults/panel/`); `New-NexusLabServer.ps1` (K36: one real server through NexusInfra's API, `POST /deployments` with `registry:3` by digest (the lab registry's image), `persistPaths` `/var/lib/registry` and `autoRestart` (else a just-started agent's inventory can mark the pending server stopped), returns only when the same `containerId` ran three polls in a row and `GET /deployments/<id>/files?path=<DataPath>` answers (a reconcile restart replaces the first container while it shows `running`, #307; attempts = time-out / 2 s; events in the error), reuses one of the same name, tested in `tests/lab/` against a mocked `Invoke-RestMethod`, `-Remove` deletes it; `-BaseUrl`/`-Token` for any NexusInfra, default the lab token); `Invoke-NexusLabRetry.ps1` (#309: runs a docker command up to 3 times with a growing pause, from `$LASTEXITCODE`; `Start-NodeLab.ps1` wraps `compose up` and the `-BuildFrom` builds in it, because Docker Hub can answer a 502 for one blob; tested in `tests/lab/`); `-BuildFrom <NexusInfra checkout>` builds the images under `-Version` and pushes the agent image into the lab registry (`172.29.50.30:5000`), for an unreleased NexusInfra (dev). Since NexusInfra 9a8b92a (2026-11-26) the migrations run from their own image `orchestrator-migrate` before the orchestrator (which refuses to start without them): the compose service is in profile `migrate`, turned on when that image exists (built with `--target migrate`, or published); the database is in the volume `orchestrator-data` |
| `en-US/` | The about topics, all shipped by the build: `about_NexusFleet` (must mention every exported cmdlet), `about_NexusFleet_Inventory` (every inventory field), `about_NexusFleet_Troubleshooting` (only error ids that exist) |
| `docs/` | English: `README.md` (index), `getting-started.md` (start here: the Azure scenario with `Start-NexusFleetSetup`, one path; the README links it first), `user-guide.md` (anchors per cmdlet are the help's online links), `inventory.md`, `configuration.md` (every key), `security.md`, `troubleshooting.md`, `architecture.md`, `agent-link.md` (design of `reach: outbound`, built with NexusInfra #416), `deployment.md` (where NexusFleet runs × where the machines are, jump hosts, no VPN, K25), `connectors.md` (the connector contract of the approved extra, K15; updated as each part lands), `development.md`, `testing.md`; links checked by `tests/Quality.Tests.ps1`. Dutch: `projectvoorstel.md`; `ontwerpkeuzes.md` (Dutch; E1–E4 for Tom, K1–K3 = choices made during the scaffold); `nexusinfra-wijzigingen.md` (Dutch, one line per `fleet-support:` commit in NexusInfra); `verbeterplan.md` (Dutch, the usability plan after the first lab-VM demo of 2026-12-04 and the approved connectors extra; its tasks are TODO.md phase 4f); `draaiboek.md` (testing and demonstrating everything; **when Tom asks to run it, follow its "Regels voor Claude Code" to the letter**: only its own commands, repair nothing, report what differs); `leerlogboek.md` (Tom's; holds draft notes (facts only) written by Claude Code at Tom's explicit request on 2026-11-02 and 2026-12-30, for Tom to rewrite — only add to it when Tom asks) |
| `docs/uitleg/` | Explanations per topic, written by Claude Code as study material (section 2c) + `README.md` index + `controlevragen.md` (Tom's self-test: the core questions first, then a table of every topic file; a new topic file goes in that table, checked by `tests/Quality.Tests.ps1`) |
| `logs/` | Old run logs (before K19), git-ignored; runs now log to `logs/` in the user folder |
| `tools/` | Dev tooling, not part of the module. `Invoke-NexusLint.ps1`: lint with the repo settings, findings as warnings or GitHub annotations (+ `-SummaryPath` Markdown), retries only `RULE_ERROR*`. `Invoke-NexusTests.ps1`: the test run of CI and of your machine (`-Suite Unit|Integration|Portainer`, `-CI`; Integration excludes the tag Portainer), NUnit + JaCoCo + `report-<suite>.md` in `TestResults/`, throws on a failure. `Test-NexusCommitMessage.ps1`: `type(scope): summary` with the types/scopes of section 3, ≤ 100 chars, no full stop; `-Range` reads `git log --no-merges`. `Invoke-NexusLint.ps1 -SarifPath` writes SARIF 2.1.0 for code scanning; `Invoke-NexusTests.ps1 -MinimumCoverage` fails a run below it. `Write-NexusTestReport.ps1`: Pester result → Markdown (totals, each failure with reason and file:line, per file, slowest, coverage per file) + `::error` annotations (returned, printed by the caller). `Install-NexusTooling.ps1`: the pinned tool versions, with retries. `Build-NexusModule.ps1`: copies only the module files (manifest, loader, format file, README, `src/**/*.ps1`, default config) to `out/NexusFleet/`, checks in a separate `pwsh` that it loads and exports the manifest's list, zips `out/NexusFleet-<version>.zip`. Tested in `tests/tools/` |
| `.github/workflows/ci.yml` | On PRs, pushes to `dev`/`main`, by hand, and reusable (`workflow_call`); a newer push cancels a PR's outdated run (`concurrency`). Jobs `workflows` (actionlint 1.7.7 image), `commits` (PRs: title via `env:`, commits base..head), `build` (`tools/Build-NexusModule.ps1`, zip as artifact `nexusfleet-module`), lint uploads SARIF (`security-events: write`; release.yml grants it to its `checks` call), `lint` (ubuntu, `tools/Invoke-NexusLint.ps1 -GitHubAnnotations -SummaryPath`) and `test` as a matrix on `ubuntu-latest` + `windows-latest` + `macos-26-intel` (the arm64 pool is often empty; label added for actionlint in `.github/actionlint.yaml`) with `-MinimumCoverage 95` (`fail-fast: false`; `tools/Invoke-NexusTests.ps1 -Suite Unit -CI`: report in the job summary, an annotation per failure, artifacts `test-results-<os>`). Versions pinned; read-only token |
| `.github/actions/` | Composite actions for the lab jobs: `start-node-lab` (inputs `version`, `nexusinfra-ref`, `with-runner`: checks out NexusInfra when a ref is given and starts the lab with `-BuildFrom`; inputs via `env:`), `collect-lab-logs` (container, agent and NexusFleet logs into `TestResults/`, uploaded as artifact `inputs.artifact`; its steps carry `if: always()`) |
| `lab/control-planes.json` | The control planes CI tests against: `name`, `version` (image tag), `nexusinfra-ref` (build from that branch, or empty), `id` (artifact suffix). The `control-planes` job of `integration.yml` turns it into the matrix of every lab job |
| `.github/workflows/integration.yml` | On PRs and pushes to `dev`/`main`, every night (`schedule`, catches a breaking NexusInfra dev) and by hand, as a matrix over `lab/control-planes.json` (job `control-planes` → `fromJSON`): starts the E1 lab (`-PlainOnly`) and the node lab on `ubuntu-latest`, runs `tools/Invoke-NexusTests.ps1 -Suite Integration -CI` (a skip fails the job), keeps NexusFleet's `logs/` and every container's log as artifact `integration-results`, always removes the labs. Job `demo` (same control planes): a fresh node lab, `lab/demo/Invoke-NexusLabDemo.ps1`, its `summary.md` into the job summary, fails when a "Klaar als" criterion or a backup check (K37) does not hold, artifact `demo-results[-nexusinfra-dev]`. Job `panel` (K22): a node lab built from NexusInfra `dev` with `with-runner`, then `lab/node-lab/Test-NexusPanelInstall.ps1`, its `summary.md` into the job summary. Jobs `portainer` (`Start-PortainerLab.ps1`, `-Suite Portainer -CI`) and `portainer-demo` (`Invoke-NexusLabDemo.ps1 -Platform Portainer`, fails when a criterion does not hold), once each (not per control plane), with `-ShowLogs` after a failure; `collect-lab-logs` also keeps the Portainer agents' logs |
| `.github/pull_request_template.md`, `ISSUE_TEMPLATE/`, `CODEOWNERS` | The PR checklist of section 2b; issue forms for a bug (`type:bug`) and a feature (`type:feature`, with the NexusFleet/NexusWatch boundary); every path owned by `@tombomeke-ehb` |
| `.github/workflows/secrets.yml` | gitleaks 8.30.1 (released binary, checksum-verified): a PR's commits, the whole history on `dev`/`main` and weekly; config `.gitleaks.toml` (default rules + the tests' fake secrets by value); SARIF to code scanning |
| `.github/workflows/scorecard.yml` | OpenSSF Scorecard on `dev`, weekly, on branch-protection changes; publishes the result (badge) and SARIF |
| `.github/workflows/pr-labels.yml` | `pull_request`, only for this repository's own branches and not Dependabot (GitHub blocks `pull_request_target` in public repositories; a blocked run is a `startup_failure` without a check on the PR, so look at the runs too), title via `env:`: sets the `type:*` label from the title's type; `.github/release.yml` groups the release notes by it |
| `.github/dependabot.yml` | Weekly PRs into `dev` for newer GitHub Actions (prefix `ci(ci)`, label `type:ci`) |
| `.github/workflows/release.yml` | On a tag `v*` (main only, milestones): the CI checks, tag must equal `v<ModuleVersion>`, `tools/Build-NexusModule.ps1`, `gh release create` with the zip. `workflow_dispatch` = dry run (build + artifact, no release) |

## 8. Conventions & gotchas

### PowerShell
- **Approved verbs only** (`Get-Verb`), `Verb-Noun`, noun prefix `Nexus`.
- **Return objects, never formatted text.** No `Write-Host` for data; `Write-Verbose`,
  `Write-Warning`, `Write-Progress` for the human.
- **Pipeline:** cmdlets that take hosts accept pipeline input; collect in `process`, do the parallel
  work in `end`.
- **Every changing cmdlet** has `[CmdletBinding(SupportsShouldProcess)]`. `$PSCmdlet.ShouldProcess`
  is not available inside a `-Parallel` block: decide what will run **before** the parallel loop,
  and with `-WhatIf` only run each step's `Test` and return the plan.
- **`ForEach-Object -Parallel`:** variables come in through `$using:`; the module's functions are
  **not** visible in the runspaces — import the module inside the block by path. Internal (non-exported)
  functions are still invisible after that import: run the work in the module's scope with
  `$m = Import-Module $using:manifest -PassThru; & $m { param(...) ... } $args` (tested in
  `tests/utils/Write-NexusLog.Tests.ps1`). Module variables do not carry over either: pass a context object.
  Always pass `-ThrottleLimit` from a parameter.
- **`$object.PSObject.Properties['X']` is not safe on an object that parallel runspaces share** (the run context): two of them at
  once now and then get nothing. Read `$object.X` and compare with `$null` (`Write-NexusProgress`; found in CI, #314).
- **`-WhatIf` is inherited** (`$WhatIfPreference`) by every command below a cmdlet. Anything that must happen
  in a dry run too (logging) uses `-WhatIf:$false` explicitly. An internal function that changes something but has no
  `-WhatIf` (`Invoke-NexusHostBootstrap`, `Save-NexusUserConfig`, `Save-NexusUserInventory`) is not stopped by it: the
  calling cmdlet asks `$PSCmdlet.ShouldProcess` first (#280).
- **Never `$items | ForEach-Object Name`** (the short form): it supports `-WhatIf`, so in a dry run it returns nothing, and `-WhatIf` is
  inherited (#188, found in the lab). Use `foreach` or a script block; `tests/Quality.Tests.ps1` checks it. `@($empty.Id)` is not empty.
- **In a `catch`, save the error first** (`$caught = $_`): inside a `switch` (and `ForEach-Object`, `Where-Object`)
  `$_` is that block's current value, not the error.
- **`catch` does not run on Ctrl+C, `finally` does.** What must be undone when someone stops a cmdlet (maintenance mode, a job)
  goes in `finally` (#328). Test it with `[powershell]::Create()` and `.Stop()`.
- **`-match`, `-notmatch`, `-eq` and `ValidatePattern` ignore case**: use `-cmatch`/`-cnotmatch` where case counts (node names,
  #326). The other way round, `ConvertFrom-Json -AsHashtable` is case-sensitive: read it through `Copy-NexusHashtable` (#321).
- **`$x = if (...) { $list }` turns an empty list into `$null`** (and a one-item list into the item): the output of an
  `if` goes through the pipeline. Assign directly when an empty list must stay a list (`Get-NexusConfig`, K33).
- **`Invoke-RestMethod` refuses a bearer token over `http://`** unless `-AllowUnencryptedAuthentication`;
  `Invoke-NexusApi` only allows it for loopback or with `-AllowUnencryptedHttp` (K5).
- **`Invoke-RestMethod` writes a JSON array as one object.** `return Invoke-RestMethod ...` hands the caller one array
  object, so `Where-Object` on it finds nothing (#47). Assign to a variable and return that: then it is enumerated.
- **`HttpResponseException` derives from `HttpRequestException`**: check for an HTTP status first, then treat
  `HttpRequestException`/`TaskCanceledException`/`TimeoutException` without a status as a network error.
- **One host failing never stops the others.** Catch per host and return a result object with
  `Host`, `Success`, `Step`, `Error`.
- **Validate parameters** with `ValidateNotNullOrEmpty`, `ValidatePattern`, `ValidateRange`,
  `ValidateScript`, not with checks deep inside the function.
- **A help line must not start with a dot and a word** (`.env of ...`): PowerShell reads it as an unknown help keyword
  and silently drops the whole help block. Reword (`the file .env`); `tests/NexusFleet.Tests.ps1` checks every function.
- **.NET extension methods are not methods in PowerShell**: `$cert.GetECDsaPublicKey()` fails; call
  `[System.Security.Cryptography.X509Certificates.ECDsaCertificateExtensions]::GetECDsaPublicKey($cert)`.
- **Classes** defined in the module are not visible to callers without `using module`. Use them
  internally; return `[pscustomobject]` with a `PSTypeName` from public cmdlets.
- **No hard-coded infrastructure values** in functions: they come from `config/` or parameters.

### Secrets and logging
- Secrets (API token, `INTERNAL_API_TOKEN`, broker password) **never** go on a command line, in a
  log, or in the repo. Store through `Save-NexusStoredToken` (`Secrets.Store` Auto: a DPAPI file on Windows, SecretManagement on Linux/macOS, K20; never plain text); send to a host over **stdin** of the SSH call or
  as a file with mode `600`.
- **Local config** (real addresses, your own inventory) lives in the user folder (K19), or in a clone in `config/*.local.*` and `config/inventory.json`,
  both git-ignored. The repo only holds the examples. Ignoring is not secret storage: secrets still go to SecretManagement.
- Every public cmdlet run gets a `RunId`, one per user command (a cmdlet called by another logs into the caller's run, #245); every cmdlet's NOTES has a `Logs:` line, checked in `tests/NexusFleet.Tests.ps1`. `Write-NexusLog` writes one human-readable line per event:
  time (UTC ISO-8601), RunId, host, step, level, message. It redacts known secrets before writing.
- A dry run is logged too.

### GitHub Actions
- **Every `uses:` is a full commit SHA with `# vX.Y.Z`** (a tag can be moved); `tests/Quality.Tests.ps1` fails otherwise.
  Find a SHA with `gh api repos/<owner>/<repo>/git/ref/tags/<tag>`; Dependabot keeps them current.
- **Docker images by digest** (`image:tag@sha256:...`): the lab base images, the lab's RabbitMQ and registry, the
  actionlint image. Dependabot (`docker`, `docker-compose`) proposes new digests.
- **Never paste `${{ }}` text into a `run:` script** (PR titles, inputs, refs): pass it through `env:` (script injection).
- `permissions: contents: read` at the top; a job gets more only for what it does (`security-events: write`, `id-token: write`).
- A composite action's steps that must run after a failure carry their own `if: always()`.

### SSH and the hosts
- Native `ssh` must never wait for input: `-o BatchMode=yes -o ConnectTimeout=<n>`. Check
  `$LASTEXITCODE` after every call.
- Scripts sent to a Linux host need **LF** line endings (`.gitattributes`); CRLF breaks bash.
- **A string piped to `ssh` gets CRLF appended on Windows** (`[Environment]::NewLine`), so a secret arrives
  with a trailing `
`. Pipe bytes instead: `[Text.Encoding]::UTF8.GetBytes($secret) | ssh ...` (PowerShell 7.4+,
  see `docs/ontwerpkeuzes.md` E1 and K4).
- **A container's name does not say whose it is** (K48): a Rollback only removes a container with this run's label
  `nexusfleet.install=<State.InstallId>`, through `Get-NexusContainerUndoScript` (`$old` = kept, restored or none).
- **Hosts run in parallel, so a temporary file anywhere they share needs `mktemp`** (the broker container, #319).
- **`docker inspect --format` runs on Docker's Go types, not on the JSON**: a field whose Go name differs from its JSON
  key (`HostIp` in JSON, `HostIP` in Go, and other types in newer Docker) breaks the **whole** template, so every fact
  of it is lost. The address a port is published on comes from `docker port` (AgentContainer, K33).
- Use `StrictHostKeyChecking=accept-new` (never `no`): new hosts are trusted, a changed host key is refused.
- In the lab, address containers as `127.0.0.1`: `localhost` tries IPv6 first and costs ~2 s per connection.
- Target hosts: fresh Ubuntu VMs with a key-authorised user that may `sudo`.

### NexusInfra facts (verified at `nexusfleet-baseline`, v0.4.0 — re-check when NexusInfra changes)
- **API:** `Authorization: Bearer nxi_…` (API token, minted with `POST /me/tokens`). Reading is
  always allowed; changing needs scope `write`; `admin` is a separate scope. `GET /me` validates a
  token. Node routes are for platform administrators.
- **Nodes:** `GET /nodes`; `POST /nodes` with `{ id, name, location, agentUrl }` writes **only a
  record**; `PATCH /nodes/:id/maintenance` `{ "maintenance": true|false }`; `DELETE /nodes/:id`
  answers `409` while the node hosts a running deployment.
- **A node exists only once its agent sends heartbeats.** Health: *degraded* after 3 s without a
  heartbeat, *offline* after 10 s. `Install-NexusNode` is done only when `GET /nodes` shows it healthy.
- **No access answers `404`**, too few rights `403`, conflict `409`. `Invoke-NexusApi` turns these into
  clear errors.
- **A heartbeat creates the node** (`upsertNode`): deleting a node whose agent still runs brings the record back
  within a second, without its name and location. `Remove-NexusNode` therefore deletes again after the agent is gone.
- **Servers:** `GET /deployments?limit=&offset=&nodeId=&status=&q=` answers `{ items, total, limit, offset }`,
  at most 200 per page, default 25.
- **Creating a server** (K36, verified 0.4.0–dev 2026-12-14): `POST /deployments` `{ name, dockerImage, nodeId, persistPaths }`
  creates and starts it at once (the agent pulls the image); `GET /deployments/:id` has `status` (`pending` → `running`, or
  `failed`/`crashed`/`stopped`) and `events` (`event`, `message`). No field for a start command: the image must keep running by
  itself (`busybox` exits). A pinned `nodeId` must be healthy and not in maintenance. A backup copies the first `persistPaths`
  directory (else the egg's data path, else `/data`) through Docker's archive API.
- **Moving a server** (K49): `POST /deployments/:id/migrate` `{ nodeId }` only for a stopped server; `202`, then it copies in the
  background (`migrating: true`); refused with databases, an imported directory or a container group.
- **Bulk:** `POST /deployments/bulk` `{ action: start|stop|restart|kill, ids: [...] }`, at most 100 ids,
  always `200` with a result per server.
- **The agent** (`docs/images.md`, "Adding a machine"): image
  `ghcr.io/tombomeke-studios/nexusinfra/node-agent:community`, env `NODE_ID`, `RABBITMQ_URL`,
  `INTERNAL_API_TOKEN`, `AGENT_URL`; port `9100`; Docker socket mounted; `--add-host=host.docker.internal:host-gateway`.
  **Three options fail silently when forgotten:** `--restart unless-stopped`, the port publication,
  and the `nexusinfra-backups` volume. The agent step must always set all three.
- The agent speaks **plain HTTP**; `/health` is open, everything else needs the shared
  `INTERNAL_API_TOKEN`. `AGENT_URL` must be an address the orchestrator can reach.
- The broker default `guest/guest` must not be used on anything reachable (RabbitMQ refuses `guest` from another
  machine anyway). Since NexusInfra #409/#410 (`fleet-support:`) the bundles publish the broker through
  `BROKER_BIND`/`BROKER_PORT` (default `127.0.0.1`), and the installer generates `RABBITMQ_USER`/`RABBITMQ_PASS`.
- `DELETE /nodes/:id` for an unknown node answers `404` since NexusInfra #411 (in the next release; 0.4.0 answers
  `500`).
- **Backups** (K30–K32, verified on `dev` 2026-12-13, present since `nexusfleet-baseline`): per server
  (deployment) only. `GET /deployments/:id/backups` (newest first: `id, name, path, ref, sizeBytes, createdAt, offsite`),
  `POST /deployments/:id/backups` (body `{ path? }`; answers only when the node wrote the tar → `201` + `expired`; `409`
  when not running, `404` when the path is missing), `PUT /deployments/:id/backups/retention` `{ keepLast, keepDays }`
  (1-1000 / 1-3650, `null` = no limit, `0` refused; applied at once → `{ backupRetention, expired }`), the policy in
  `GET /deployments/:id` as `backupRetention`, plus download, restore and `DELETE`. All need server permission
  `backup.manage` (a platform admin is `owner` everywhere) and, for a token, scope `write` to change; not `admin`.
  NexusInfra applies retention itself after every backup and every hour; the newest backup is always kept; an owner's
  plan may add a ceiling (`maxBackupsPerServer`) that no route shows. No fleet-wide or per-node backup list, and
  `POST /deployments/bulk` has no `backup` action. The agent writes the tars to `BACKUP_DIR`
  (`/var/lib/nexusinfra/backups` = the `nexusinfra-backups` volume) and copies them off-site with `BACKUP_S3_*`.
  Scheduled backups are NexusInfra's own schedules (action `backup`).
- **Docker-published ports bypass `ufw`** (Docker writes its own iptables rules); do not rely on `ufw` alone. The agent
  proxy (`Agent.Proxy`, K33) publishes the agent on `127.0.0.1` only and runs Caddy on the host network (so `ufw` does
  apply to it). Docker before 28 could let a neighbour on the same segment reach a port published on `127.0.0.1`.
- **The orchestrator calls `AGENT_URL` with Node's `fetch`** (`agentFetch`, global `fetch`, no own dispatcher, in 0.4.0 too):
  `https://` works, but the certificate is checked against Node's public CAs; the NexusFleet CA only with `NODE_EXTRA_CA_CERTS`
  in its container (read at start). The released bundles (0.4.x) do not pass it: a `docker-compose.override.yml` next to the
  bundle's compose file (service `orchestrator` in both bundles; with `COMPOSE_FILE` in `.env` the override must be added there;
  K34, `docs/security.md`). NexusInfra `dev` since #584 does (`NODE_EXTRA_CA_CERTS=/certs/<file>` in its `.env`, the bundle's
  `certs/` mounted read-only, `EXTRA_CA_CERTS_DIR` for another folder; recreate the orchestrator after a change).
  The terminal uses `ws`/`wss` from the same URL. `POST /nodes` does not check the agentUrl's scheme or port.
- **Per-node agent token** (NexusInfra #602, `dev` only, not released): `POST /nodes/:id/agent-token` (`nodes.manage`, token
  scope `write`) answers `{ token: "nxa_…" }` once; again = rotate; `DELETE` = back to the shared token; `GET /nodes` shows
  `agentToken: true|false`. The agent with `AGENT_TOKEN` accepts only that token (min. 32 characters). The token travels only
  orchestrator → agent; minting makes the running agent refuse calls (401) until it restarts with it. NexusFleet uses it (K50,
  step AgentToken) when `GET /nodes` names `agentToken`; minting needs `SECRETS_KEY` (32 bytes) in NexusInfra, the lab has one.
- **A CA per node** (NexusInfra #608, `dev` only): `PUT /nodes/:id/agent-ca` `{ certificate }` answers `{ agentCa, previous }`; `GET /nodes` shows `agentCa` (SHA-256); used by the step
  AgentAuthority (28, K54) with TLS on; feature `agent-ca` in `GET /config` turns `Agent.Proxy.Tls.Enabled = 'Auto'` on.
- **What an agent needs from the broker** (NexusInfra #605, `docs/security.md`): container `nexusinfra-rabbitmq`, vhost `/`;
  its own queue `nexusinfra.node-agent.<id>`, the exchange `finvault.events` (+ `.dlx`, `.dlq`), routing keys
  `monitoring.heartbeat.node.<id>`, `monitoring.stats.node.<id>`, `infra.server.*`, `infra.node.inventory`. Commands are
  broadcast and filtered on `nodeId` in 0.4 (NexusInfra #604), and configure rights let a node delete the shared exchanges (#603); both fixed on `dev`.
- **Broker users per node in NexusFleet** (K45): **`rabbitmqctl add_user` with the password on stdin hangs** in the lab's
  broker image (waits until `timeout`, exit 124, also with the line piped inside the container): give `import_definitions`
  a user with `password_hash` (RabbitMQ's documented example `test12` + salt `908DC60A` =
  `kI3GCqW5JLMJa4iX1lo7X4D6XbYqlLgxIs30+P6tENUV2POR`); `delete_user` also closes that user's connections. With `node-routing` (NexusInfra
  #603, #604, `dev` only) NexusFleet sets topic permissions too (K51).
- **Run RabbitMQ's tools with `docker exec -u rabbitmq` while the broker may still be starting** (K55): as root they create
  `.erlang.cookie` in a new broker, which the broker then cannot read, and it never starts (#344).
- **The bundle's broker** (`rabbitmq:3-management-alpine`) has no TLS listener of its own (NexusFleet's compose override gives it one, K53; the container's `rabbitmq` user must be able to read the key, so mode 644 in a 700 folder) and does not publish the Management API
  (`15672`), not even on `127.0.0.1`; the agent connects with amqplib (`amqps://` supported). K35.
- Orchestrator `:9200`, gateway `:9400` (fronts the orchestrator, passes `nxi_` tokens through, rate
  limits by address). The base URL is configuration.

### Portainer facts (verified against Portainer CE 2.45.5 in `lab/portainer-lab`, 2026-12-14)
- **`POST /api/users/admin/init` needs the setup token** Portainer prints in its log (`X-Setup-Token`); the lab makes the
  administrator with `--admin-password-file` instead. An API key: `POST /api/users/<id>/tokens` `{ description, password }`
  with the admin's JWT (`POST /api/auth`), answer `rawAPIKey`.
- **A just-started agent does not answer yet**: `POST /endpoints` then gives `500` "Unable to get environment type" and keeps
  nothing; `RegisterEnvironment` tries a `500` again.
- **Docker's `304` through the proxy** (stop a stopped container) reaches `Invoke-NexusApi` as `NexusApi.NotModified`: a success.
- Portainer's own HTTPS (`9443`) has a self-signed certificate: `NexusApi.CertificateNotTrusted` unless `Api.SkipCertificateCheck` (K40).

## 9. MVP — "Klaar als" (from the proposal)

MVP cmdlets: `Connect-NexusInfra`, `Import-NexusInventory`, `Test-NexusHost`, `Install-NexusNode`,
`Get-NexusFleetStatus` — with dry run (`-WhatIf`), logging, Pester tests, `Get-Help` on every
function, PSScriptAnalyzer clean, README, and no hard-coded NexusInfra values.

The MVP is done when:
1. one command turns the lab VMs into *healthy* nodes,
2. a second run changes nothing,
3. one failing host does not stop the others.

Extras, in this order and only after the MVP: bulk actions and removal → drift detection → rolling
maintenance → connectors for other platforms → secured connection → backups → publication.
