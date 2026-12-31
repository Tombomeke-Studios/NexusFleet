# NexusFleet — Ontwerpkeuzes

Per keuze: de vraag, de opties die bekeken of uitgetest zijn, het resultaat, wat weerhouden werd en waarom.
De experimenten E1–E4 (fase 1) bepalen keuzes waar de code van afhangt; hun resultaten vult Tom in.

Format per keuze:

- **Vraag** — wat er beslist moest worden
- **Opties** — wat bekeken of uitgetest werd
- **Resultaat** — metingen of observaties
- **Keuze** — wat weerhouden werd, en waarom
- **Gevolg** — wat dit betekent voor de code

---

## Experimenten (fase 1)

### E1 — Transport: `ssh`, PowerShell-remoting over SSH of Posh-SSH

- **Vraag:** hoe voert NexusFleet commando's uit op een Linux-host?
- **Opzet:** `lab/E1-transport/`. Twee Docker-containers als stand-in voor een verse Ubuntu 24.04-VM: OpenSSH,
  een gebruiker `fleet` die alleen met een sleutel inlogt en zonder wachtwoord `sudo` mag
  (`Start-LabTarget.ps1`). De tweede container heeft ook PowerShell en het `powershell`-subsystem in sshd,
  nodig voor remoting. `Measure-Transport.ps1` meet per transport. Controlemachine: Windows 10, PowerShell 7.6.9,
  OpenSSH-client van Windows, Posh-SSH 4.0.0. Een echte VM volgt in E0 (#14).
- **Wat er nodig is:**

  | | Op de controlemachine | Op elke host |
  |---|---|---|
  | `ssh` | OpenSSH-client (standaard in Windows 10+, Linux, macOS) | niets extra |
  | PowerShell-remoting | niets extra | **PowerShell installeren** (Microsoft-repository, image +87 MB) en sshd aanpassen |
  | Posh-SSH | externe module (Posh-SSH, op SSH.NET) | niets extra |

- **Resultaat** (verbinding via `127.0.0.1`):

  | Test | `ssh` | PowerShell-remoting | Posh-SSH |
  |---|---|---|---|
  | Verbinden | 0,21 s (één volledige oproep) | 0,46 s | 0,23 s |
  | Per commando (10×) | 0,20 s (telkens nieuwe verbinding) | 0,09 s (sessie hergebruikt) | 0,07 s (sessie hergebruikt) |
  | Exitcode `exit 7` | `$LASTEXITCODE` = 7 | 7, als object terug | `ExitStatus` = 7 |
  | Geheim via stdin | ja, als `byte[]` (zie hieronder) | als argument, versleuteld naar de host | **geen stdin** bij `Invoke-SSHCommand` |
  | Verkeerde sleutel | exit 255 na 0,21 s, geen prompt | fout na 0,17 s | fout na 0,19 s |
  | Onbereikbaar (time-out 5 s) | exit 255 na 5,1 s | fout na 5,1 s | fout na 5,1 s |

- **Twee valkuilen gevonden:**
  1. **`localhost` kost 2 s per verbinding** op deze Windows-machine: eerst wordt IPv6 (`::1`) geprobeerd,
     terwijl de lab-poorten alleen op IPv4 luisteren. Met `127.0.0.1` 0,2 s. Geldt voor het lab, niet voor
     echte hosts, maar het verklaart trage verbindingen bij een hostnaam die naar IPv6 én IPv4 wijst.
  2. **Een string die je in PowerShell naar `ssh` pijpt, krijgt `\r\n` erachter op Windows.** Een geheim komt
     aan als `...E1\r`: één onzichtbaar teken te veel, dus een token zou niet werken. Opgelost door **bytes** te
     pijpen (`[Text.Encoding]::UTF8.GetBytes($secret) | ssh ...`): dan komen exact die bytes aan. Dat kan sinds
     PowerShell 7.4 (`PSNativeCommandPreserveBytePipe`). Alternatief dat ook op 7.2 werkt: de `\r` op de host
     wegknippen (`s=${s%$'\r'}`).
- **Voorstel (Claude Code, door Tom te bevestigen):** native `ssh`.
  - Niets te installeren op de hosts (PowerShell-remoting vraagt PowerShell op élke host: een extra
    installatiestap bij de onboarding en meer aanvalsoppervlak) en geen externe module (Posh-SSH).
  - Geheimen gaan via stdin, en dat lukt alleen met `ssh` en remoting; Posh-SSH zou ze op de commandoregel of
    in een bestand moeten zetten.
  - Exitcodes en fouten zijn duidelijk, en met `BatchMode=yes` hangt er nooit een prompt.
  - Nadeel: een nieuwe verbinding per commando (0,2 s). Met een paar commando's per stap en parallelle
    hosts (E2) is dat klein. Kan later met minder, grotere scripts per oproep.
- **Gevolg:** `Invoke-NexusHostCommand` roept `ssh` aan met `BatchMode=yes`, `ConnectTimeout`, een eigen
  `UserKnownHostsFile`-keuze en `StrictHostKeyChecking=accept-new`; geheimen gaan als `byte[]` naar stdin.
  Minimumversie: 7.6 (keuze K4), dus de byte-pijp is altijd beschikbaar.

### E2 — Parallel werken: `ForEach-Object -Parallel`, `Start-ThreadJob` of `Start-Job`

- **Vraag:** welke manier van parallel werken gebruikt NexusFleet om veel hosts tegelijk te behandelen?
- **Opzet:** `lab/E2-concurrency/Measure-Concurrency.ps1`. Per host gesimuleerd werk: 0,5 s wachten (staat voor
  SSH) en een kleine rekenlus. Elke meting draait in een nieuw `pwsh`-proces; mediaan van 3 rondes;
  `ThrottleLimit` 10. Machine: 16 logische CPU's, PowerShell 7.6.9, Windows 10.
- **Resultaat:**

  | Methode | 10 hosts | 50 hosts | Geheugen bij 50 hosts |
  |---|---|---|---|
  | Na elkaar (referentie) | 5,25 s | 26,02 s | 99 MB |
  | `ForEach-Object -Parallel` | **0,71 s** | **2,89 s** | **124 MB** |
  | `Start-ThreadJob` | 0,89 s | 3,36 s | 173 MB |
  | `Start-Job` | 2,69 s | 9,57 s | 464 MB* |

  Het theoretische minimum voor 50 hosts is 50 / 10 × 0,5 s = 2,5 s. `-Parallel` zit daar dicht bij.
  `Start-Job` start voor elke job een volledig nieuw `pwsh`-proces: dat opstarten domineert de tijd, en er
  is geen `-ThrottleLimit`.

  \* Gemeten door elke 100 ms de werkgeheugens van de kindprocessen op te tellen. Omdat de jobs na elkaar
  opstarten en snel klaar zijn, leven er maar een paar tegelijk; bij langer werk per host loopt dit verder op
  (ongeveer 60–70 MB per proces).
- **Voorstel (Claude Code, door Tom te bevestigen):** `ForEach-Object -Parallel` met `-ThrottleLimit` uit een
  parameter. Het snelst, het minst geheugen, ingebouwd, en de uitvoer komt gewoon door de pijplijn.
  `Start-ThreadJob` is een redelijk alternatief (job-objecten, dus later opvragen), maar trager en zwaarder
  zonder dat NexusFleet de jobfuncties nodig heeft. `Start-Job` valt af.
- **Gevolg:** de patronen uit CLAUDE.md sectie 8 gelden: variabelen via `$using:`, de module per runspace
  importeren, en `ShouldProcess` beslissen vóór de parallelle lus. Het werk per host zit in een eigen functie
  (E3).

### E3 — Pester-mocks en `-Parallel`-runspaces

- **Vraag:** werkt een Pester-`Mock` ook voor code die in `ForEach-Object -Parallel` draait? En lost het
  patroon "het werk voor één host in een eigen functie" dat op?
- **Opzet:** `lab/E3-mocks-parallel/`. Een mini-module `FleetDemo.psm1` met dezelfde opbouw als NexusFleet:
  `Get-DemoAnswer` (staat voor SSH of de API, wordt gemockt), `Invoke-DemoHostWork` (het werk voor één host),
  en twee dunne wrappers: een gewone lus en een `ForEach-Object -Parallel` die de module per runspace
  importeert. Uitvoeren: `Invoke-Pester -Path ./lab/E3-mocks-parallel -Output Detailed`.
- **Resultaat** (3 van 3 tests slagen, Pester 5.7.1, PowerShell 7.6):

  | Hoe aangeroepen | Uitkomst | Mock-oproepen geteld |
  |---|---|---|
  | `Invoke-DemoHostWork` rechtstreeks | `mock:host1` | 1 |
  | Gewone lus (`ForEach-Object`) | `mock:host1`, `mock:host2` | 2 |
  | `ForEach-Object -Parallel` | `real:host1`, `real:host2`, `real:host3` | **0** |

  In `-Parallel` draait de **echte** functie. Elke runspace is een nieuwe, lege omgeving die de module opnieuw
  importeert; de mock bestaat alleen in de runspace van de test.
- **Voorstel (Claude Code, door Tom te bevestigen):** het patroon uit CLAUDE.md houden. Het werk voor één host
  staat altijd in een eigen functie die rechtstreeks getest wordt met mocks; de parallelle lus is een dunne
  wrapper zonder logica. Die wrapper test je met een echte, onschuldige uitvoering (zoals hier) of in een
  integratietest.
- **Gevolg:** in `Test-NexusHost`, `Install-NexusNode` en `Get-NexusFleetStatus` komt de logica per host in
  een aparte functie (bijv. `Test-NexusHostSingle`); unit tests mocken nooit iets "door" een `-Parallel` heen.

### E4 — Scopes van het API-token

- **Vraag:** welke rechten heeft het API-token van NexusFleet nodig voor `POST /nodes`,
  `PATCH /nodes/:id/maintenance` en `DELETE /nodes/:id`?
- **Opzet:** broncode van de orchestrator gelezen in de lokale NexusInfra-clone (branch `dev`, tag
  `nexusfleet-baseline` aanwezig): `services/orchestrator/src/api.ts`, `auth.ts`, `apiTokens.ts`, en de eigen
  tests van NexusInfra (`api.test.ts`, `auth.test.ts`). Notities in `lab/E4-token-scopes/README.md`.
- **Resultaat:** twee controles, die allebei moeten slagen:
  1. *Methode-controle* (`requireAuth` → `scopeAllowsMethod`): `GET`/`HEAD`/`OPTIONS` mag elk token; elke
     andere methode vraagt scope **`write`**.
  2. *Beheerroutes* (`requirePlatformAdmin`): het **account** moet `platformRole` `admin` of `owner` hebben,
     en een token moet daarbovenop scope **`admin`** hebben ("this API token does not have the admin scope").

  | Route | Account | Token-scopes |
  |---|---|---|
  | `GET /nodes` | elk aangemeld account | geen extra |
  | `POST /nodes` | admin of owner | `write` + `admin` |
  | `PATCH /nodes/:id/maintenance` | admin of owner | `write` + `admin` |
  | `DELETE /nodes/:id` | admin of owner | `write` + `admin` (`409` zolang er een deployment draait) |

  Verder: een token kan geen nieuw token aanmaken (`POST /me/tokens` → `403`), en een token valt niet onder de
  verplichte 2FA-inschrijving (`requireTotpEnrolment` laat `principal.tokenId` door).
- **Wat `Connect-NexusInfra` vooraf kan controleren:** `GET /me` geeft het account terug met `platformRole`,
  maar **niet** de scopes van het token. De `admin`-scope kan wel zonder bijwerkingen getest worden met
  `GET /users` (een leesroute achter `requirePlatformAdmin`: `200` met de scope, `403` zonder). De
  `write`-scope kan niet zonder iets te wijzigen getest worden.
- **Voorstel (Claude Code, door Tom te bevestigen):** NexusFleet vraagt een token met scopes `write` en `admin`
  van een platformbeheerder. `Connect-NexusInfra` controleert `platformRole` via `GET /me` en de `admin`-scope
  via `GET /users`, en geeft meteen een duidelijke fout in plaats van pas bij `POST /nodes` een `403`. Een
  ontbrekende `write`-scope vangt `Invoke-NexusApi` op bij de eerste wijzigende oproep (`403` → duidelijke
  fout). Mogelijke kleine NexusInfra-wijziging voor later: de scopes van het huidige token in `GET /me`
  teruggeven (`fleet-support:`, alleen na overleg met Tom).
- **Live bevestigd (2026-11-04, #21)** tegen het node-lab (`lab/node-lab/`, NexusInfra `0.4.0-qa-community`), met
  een token per combinatie van scopes van het lab-account (rol `owner`). Gemeten HTTP-statussen:

  | Scopes | `GET /nodes` | `GET /users` | `POST /nodes` | `PATCH /nodes/:id/maintenance` | `DELETE /nodes/:id` |
  |---|---|---|---|---|---|
  | geen | 200 | 403 | 403 | 403 | 403 |
  | `write` | 200 | 403 | 403 | 403 | 403 |
  | `admin` | 200 | 200 | 403 | 403 | 403 |
  | `write` + `admin` | 200 | 200 | 201 | 200 | 204 |

  Dat is precies wat de broncode zei: de drie wijzigende node-routes vragen `write` **en** `admin`, en `GET /users`
  test de `admin`-scope zonder iets te wijzigen. `Connect-NexusInfra` en `Install-NexusNode` werken met zo'n token
  end-to-end in het lab (`tests/public/Install-NexusNode.Integration.Tests.ps1`).

---

## Keuzes tijdens de opbouw (fase 0)

### K1 — Pester 5.x vastpinnen

- **Vraag:** welke Pester-versie gebruiken lokaal en in de CI?
- **Opties:** de nieuwste (`-MinimumVersion 5.0`), of een vaste 5.x-versie.
- **Resultaat:** `Install-Module Pester -MinimumVersion 5.0` installeerde Pester 6.2.0. Windows levert zelf
  Pester 3.4.0 mee.
- **Keuze:** Pester 5.7.1, vast (`-RequiredVersion`) in de CI, en lokaal geladen met
  `Import-Module Pester -MinimumVersion 5.0 -MaximumVersion 5.99`. Het voorstel en de tests gaan uit van
  Pester 5, en een vaste versie geeft vandaag en later hetzelfde resultaat.
- **Gevolg:** CLAUDE.md (secties 4 en 6), README en CI gebruiken deze versie.

### K2 — PSScriptAnalyzer stabiel krijgen (`PSUseCorrectCasing` uit, lintscript met herkansing)

- **Vraag:** hoe voorkomen dat PSScriptAnalyzer af en toe zelf faalt (`Object reference not set to an
  instance of an object`, of `The term 'Get-Command' is not recognized`)?
- **Opties en resultaat, ronde 1** (telkens een nieuw `pwsh`-proces per run, analyzer op de hele repo):

  | Optie | Mislukte runs |
  |---|---|
  | 1.25.0, alle regels | ongeveer 1 op 10 |
  | 1.24.0 (voorgesteld in het upstream-issue) | 10 op 40 |
  | Bestand per bestand analyseren | 8 op 30 |
  | Tot drie keer opnieuw proberen | 1 op 40 (ook na drie pogingen) |
  | 1.25.0 zonder `PSUseCorrectCasing` | 0 op 105 |

- **Ronde 2:** na het toevoegen van E3 kwam de fout terug (3 op 30). De stack trace toonde
  `PSReservedCmdletChar` → `Helper.GetExportedFunction` → `CommandInfo.ResolveParameter`, uitgelokt door
  `Export-ModuleMember` in `lab/E3-mocks-parallel/FleetDemo.psm1`. De oorzaak is dus de gedeelde
  commando-opzoeking van PSScriptAnalyzer (race condition,
  [PowerShell/PSScriptAnalyzer#2205](https://github.com/PowerShell/PSScriptAnalyzer/issues/2205)), niet één regel.
  Zonder `Export-ModuleMember`: 0 op 60.
- **Keuze:**
  1. `PSUseCorrectCasing` uit (cosmetisch; terug aan zodra de bug opgelost is, issue #12).
  2. Geen `Export-ModuleMember` in de repo; exporteren gebeurt via de manifest.
  3. `tools/Invoke-NexusLint.ps1`, lokaal en in de CI: probeert alleen fouten met `FullyQualifiedErrorId`
     `RULE_ERROR*` opnieuw (max. 3 keer). Meldingen over code en andere fouten worden nooit opnieuw
     geprobeerd; na 3 mislukte pogingen faalt het script.
- **Gevolg:** één lintcommando voor iedereen, getest met een gemockte analyzer (6 tests). Bug: #11.

### K3 — Lint en tests als aparte CI-jobs

- **Vraag:** PSScriptAnalyzer en Pester in één job of in twee?
- **Resultaat:** PSScriptAnalyzer laadt bij het analyseren van de testbestanden de assembly van de nieuwste
  Pester (6.x). Daarna kan Pester 5 niet meer laden in hetzelfde proces ("Assembly with same name is already
  loaded").
- **Keuze:** twee aparte jobs. Ze draaien tegelijk, tonen apart welke controle faalt, en de botsing kan niet
  optreden.
- **Gevolg:** lokaal eerst Pester 5 importeren, of lint en tests in aparte processen draaien (CLAUDE.md, sectie 4).

### K4 — Minimale PowerShell-versie

- **Vraag:** blijft de manifest op PowerShell 7.2, of gaat de ondergrens omhoog?
- **Feiten** ([PowerShell support lifecycle](https://learn.microsoft.com/powershell/scripting/install/powershell-support-lifecycle),
  geraadpleegd 2 november 2026):

  | Versie | Einde ondersteuning |
  |---|---|
  | 7.2 (LTS) | 8 november 2024 — al voorbij |
  | 7.4 (LTS) | 10 november 2026 |
  | 7.5 | 10 november 2026 |
  | 7.6 (LTS) | 14 november 2028 |

  Uit E1: geheimen als `byte[]` naar stdin pijpen kan pas vanaf 7.4. Op 7.2 moet elke host de `\r` zelf
  wegknippen.
- **Opties:** 7.2 houden (breedst, maar niet meer ondersteund) · 7.4 (byte-pijpen, nog een week ondersteund) ·
  7.6 (de enige ondersteunde LTS na 10 november 2026).
- **Voorstel (Claude Code):** 7.6. Dat is na volgende week de enige ondersteunde versie, de CI draait er al op
  (`PowerShell 7.6.9 on Ubuntu 26.04.1 LTS`, uit het CI-log), en
  het maakt de byte-pijp uit E1 vanzelfsprekend. Het voorstel noemt "PowerShell 7" zonder subversie, dus dit
  verandert het goedgekeurde voorstel niet.
- **Keuze (Tom, 2 november 2026):** 7.6, voor de langdurige ondersteuning (LTS). Doorgevoerd in de manifest,
  de PSScriptAnalyzer-instellingen en de documentatie (#28).

### K5 — Het API-token over `http://`

- **Vraag:** mag NexusFleet het API-token over gewone `http://` sturen? NexusInfra draait in de MVP zonder TLS
  (`http://localhost:9400`), en `Invoke-RestMethod` weigert standaard een token over `http://` te sturen
  (gevonden met de lokale HTTP-test).
- **Opties:** altijd toestaan (eenvoudig, maar een token met beheerrechten kan onderweg meegelezen worden) ·
  nooit (dan werkt de MVP niet met een lokaal panel) · alleen naar de eigen machine, en voor andere hosts alleen
  als het uitdrukkelijk aangezet is.
- **Keuze (Claude Code, door Tom te bevestigen):** de laatste. `localhost`, `127.0.0.1` en `::1` mogen altijd
  (het verkeer verlaat de machine niet). Voor een andere `http://`-host is `Api.AllowUnencryptedHttp = $true` in
  `config/nexusinfra.local.psd1` nodig, met een waarschuwing bij elke oproep. Anders stopt `Invoke-NexusApi` met
  `NexusApi.UnencryptedNotAllowed`, vóór er iets verstuurd is.
- **Gevolg:** veilig als standaard; de beveiligde verbinding (TLS, extra) maakt de uitzondering overbodig.
- **Bijgestuurd na de eerste demo op de lab-VM's (#170, voorstel van Claude Code, door Tom te bevestigen):** de
  waarschuwing bij **elke** oproep gaf tot tien keer dezelfde regel per commando (elke API-oproep, ook in de parallelle
  runspaces), en verborg zo de meldingen die er wel toe doen. Nu waarschuwt `Connect-NexusInfra` één keer, voor de hele
  sessie, en schrijft dat ook in de log; `Invoke-NexusApi` waarschuwt niet meer. De regel zelf (weigeren zonder
  `Api.AllowUnencryptedHttp`) is ongewijzigd.

---

## Keuzes tijdens de MVP (fase 3)

### K6 — De volgorde van de installatiestappen

- **Vraag:** in welke volgorde gaan Docker, de agent, de registratie en de controle?
- **Keuze (Claude Code, door Tom te bevestigen):** Docker (10) → RegisterNode (20) → AgentContainer (30) →
  VerifyHealthy (40). De registratie komt vóór de agent: `POST /nodes` maakt het record aan of werkt het bij, en de
  eerste heartbeat vindt de node dan al met de juiste naam en locatie. Andersom zou de heartbeat eerst een record
  zonder naam maken, en zou de rollback van de registratie niet weten of dat record van deze run was.
- **Gevolg:** de rollback van RegisterNode verwijdert het record alleen als het vóór de run niet bestond (de Test
  onthoudt dat in de stapcontext).

### K7 — De geheimen van de agent op de host

- **Vraag:** hoe komen `RABBITMQ_URL` en `INTERNAL_API_TOKEN` in de agent zonder op een opdrachtregel te staan?
- **Opties:** `docker run -e NAAM=waarde` (staat in `ps` op de host) · een env-bestand · Docker secrets (vraagt
  Swarm).
- **Keuze:** beide geheimen gaan over stdin van één `ssh`-oproep (één regel per geheim, het transport kan nu
  meerdere geheimen sturen) en worden op de host weggeschreven in `/etc/nexusinfra/agent.env` (map `700`, bestand
  `600`, eigenaar root). `docker run --env-file` leest ze daar. De Test van de stap leest van de omgeving alleen
  `NODE_ID` en `AGENT_URL`, zodat de geheimen de host nooit verlaten.
- **Beperking:** wie op de host `docker inspect` mag doen (root), ziet de waarden wel. Een gewijzigd geheim wordt
  niet opgemerkt door de Test (die leest de geheimen nooit terug, en kent ze niet in een dry run).
- **Gevolg (#48):** `Install-NexusNode -Force` maakt de agent-container opnieuw, ook als hij in orde lijkt. Gekozen
  boven een hash van de geheimen als label op de container: eenvoudiger, en er staat niets over de geheimen op de
  host buiten het env-bestand. Mislukt zo'n vervanging (bijvoorbeeld een fout wachtwoord), dan verwijdert de rollback
  de nieuwe container en is de oude al weg; een gewone run met de juiste geheimen herstelt de node.
- **Gevonden in het node-lab:** na het opnieuw starten van de agent zei VerifyHealthy meteen "in orde": de laatste
  heartbeat van de **oude** agent hield de node nog tot `DegradedAfterSeconds` *healthy*. Een nieuwe agent met een
  fout geheim zou zo als geslaagd gemeld zijn. Nu onthoudt de agent-stap dat hij een agent startte, en dan is
  VerifyHealthy nooit "al in orde" en wacht hij eerst `DegradedAfterSeconds` voor de eerste controle.

### K8 — Docker installeren

- **Keuze:** het pakket `docker.io` uit Ubuntu zelf, met `apt-get` zonder vragen (`DEBIAN_FRONTEND=noninteractive`)
  en een wachttijd voor het apt-slot (`DPkg::Lock::Timeout`, voor unattended-upgrades op een verse VM). Geen extra
  apt-repository of sleutel die vertrouwd moet worden. Pakketnaam en wachttijd staan in de config.
- **Gevonden in het node-lab:** het Ubuntu-pakket heeft geen init-script, dus op een host zonder systemd (een
  container, WSL) startte de daemon niet (`docker: unrecognized service`). Daar start de stap `dockerd` nu zelf op de
  achtergrond; een echte VM gebruikt altijd `systemctl enable --now docker`. De rollback van die mislukte poging
  verwijderde Docker netjes weer.

### K9 — Het node-lab (in plaats van, en vóór, de echte VM's)

- **Vraag:** hoe bewijs je `Install-NexusNode` end-to-end voordat de lab-VM's (#14) klaar zijn?
- **Keuze:** `lab/node-lab/`: een NexusInfra-controlekant uit de gepubliceerde images (RabbitMQ, orchestrator,
  gateway, control-room) en twee verse Ubuntu-"hosts" als *privileged* containers, op vaste adressen in één
  Docker-netwerk. `Start-NodeLab.ps1` maakt sleutels en lab-geheimen, een API-token (`write` + `admin`), een
  config-override en een inventaris. De integratietest doorloopt daar de drie criteria van "Klaar als".
- **Beperking:** Docker in Docker is geen VM (geen systemd, gedeelde kernel). De echte bevestiging blijft de demo op
  de lab-VM's (#14, fase 4).
- **Gevonden met het lab, niet met mocks:** `Invoke-RestMethod` geeft een JSON-lijst terug als één object, zodat
  `Where-Object` op `GET /nodes` nooit een node vond (#47); en het ontbrekende init-script van K8.


### K10 — Controleren dat NexusInfra de agent bereikt (#101)

- **Vraag:** is *healthy* genoeg om een installatie geslaagd te noemen?
- **Gevonden:** nee. *Healthy* betekent dat de heartbeats aankomen, en die gaan van de node naar de broker. Deployen,
  bestanden, de console en backups gaan de andere kant op: de orchestrator belt de agent op zijn `agentUrl`, met het
  `INTERNAL_API_TOKEN` (gezien in de broncode van NexusInfra: `agentFetch` in `services/orchestrator/src/api.ts`).
  Over het internet kan die richting dicht zitten (firewall, security group, geen port forwarding, een adres dat
  alleen thuis werkt), of het token kan verschillen. De node is dan *healthy*, maar er kan niets op draaien.
- **Keuze:** een aparte stap `AgentReachable` (50) die `GET /nodes/<id>/disk` vraagt. Bij die vraag belt NexusInfra
  zelf de agent, met het token, en antwoordt `502` als het niet lukt. Ze bestaat al in 0.4.0, leest alleen, en is
  alleen voor platformbeheerders: NexusInfra hoeft niet te veranderen.
- **Verworpen:** `GET <agentUrl>/health` vanaf de beheermachine. Dat test de verkeerde richting: de beheermachine is
  niet de orchestrator (een `agentUrl` in het thuisnetwerk werkt voor de orchestrator, niet vanaf school), en
  `/health` vraagt geen token. Ook verworpen: een nieuw endpoint in NexusInfra, omdat er al een is.

### K11 — Nodes achter NAT: de agent verbindt zelf (#105)

- **Vraag:** hoe kan NexusInfra een node besturen die geen adres heeft dat de orchestrator kan bellen, zoals de VM
  op een laptop op de school-wifi, een server thuis of een 4G-verbinding (CGNAT)?
- **Gevonden:** zo'n node wordt *healthy* (de heartbeats gaan naar buiten), maar `GET /nodes/<id>/disk` faalt
  (K10): de orchestrator belt de agent op zijn `agentUrl`, en dat adres bestaat niet van buitenaf. Bovendien gaat
  het gedeelde `INTERNAL_API_TOKEN` op die weg in klare tekst over het internet.
- **Keuze:** per host een `reach`. `direct` is wat er al was. `outbound` is nieuw: de agent opent zelf één
  WebSocket naar de gateway (`wss://`, dus via 443 en TLS), en de orchestrator stuurt zijn aanroepen daarover
  terug. Elke node krijgt een eigen link-token. Dit wordt gebouwd in NexusInfra (#416, `fleet-support:`); NexusFleet
  registreert de node als `outbound`, publiceert poort 9100 niet en geeft de agent de link-URL en het token.
  Ontwerp: [agent-link.md](agent-link.md).
- **Verworpen:** een VPN (Tailscale): dan moet elke node eerst in een privénetwerk, wat het voorstel uitsluit.
  Een SSH-tunnel per node vanuit NexusFleet: werkt voor elk platform, maar vraagt een sshd op de control plane en
  een tunnel-account per node, en past slecht op een netwerk dat alleen 443 doorlaat. Voor NexusInfra, dat we zelf
  kunnen aanpassen, is een verbinding die de agent zelf opent netter. De tunnel blijft een optie (`reach: tunnel`)
  voor andere platformen, bij de extra over connectors. Ook verworpen: het gedeelde `INTERNAL_API_TOKEN` als
  sleutel van de link, want daarmee kan een node zich voordoen als een andere node.
- **Nog niet opgelost:** de broker heeft nog zijn eigen poort (5672) nodig. Een netwerk dat alleen 443 doorlaat,
  blokkeert dus nog altijd de heartbeats.

## Keuzes tijdens de extra's (fase 5)

### K12 — Een node uitschrijven: eerst NexusInfra, dan de server (#157)

- **Vraag:** in welke volgorde haalt `Remove-NexusNode` een node weg: eerst de agent van de server, of eerst het
  record in NexusInfra?
- **Gevonden:** NexusInfra weigert `DELETE /nodes/<id>` met `409` zolang er een server op de node draait of start.
  Er is geen andere aanroep die dat vooraf zegt. En NexusInfra maakt een node opnieuw aan uit een heartbeat
  (`upsertNode`), dus een agent die nog draait, zet een verwijderd record binnen de seconde terug.
- **Keuze:** eerst `DELETE` (de weigering is dan de beveiliging: een geweigerde node houdt zijn agent en er is niets
  veranderd), dan de agent en zijn env-bestand weg, dan nog één keer kijken en opnieuw `DELETE` als een laatste
  heartbeat de node teruggezet heeft. Docker en het backup-volume blijven staan.
- **Verworpen:** eerst de agent weghalen. Dan staat een node die NexusInfra weigert zonder agent, en zijn de servers
  erop niet meer te besturen. Ook verworpen: zelf de draaiende servers tellen met `GET /deployments?nodeId=` vóór de
  `DELETE`. Dat bootst een regel van NexusInfra na op een tweede plaats; verandert de regel daar, dan klopt de
  controle hier niet meer.
- **Gevolg:** een droge run (`-WhatIf`) kan niet zeggen of NexusInfra de node zal weigeren.

### K13 — Bulkacties: één verzoek per 100 servers, na elkaar (#158)

- **Vraag:** hoe stuurt `Invoke-NexusFleetAction` een actie naar meer dan 100 servers, en moet dat parallel?
- **Gevonden:** `POST /deployments/bulk` weigert meer dan 100 ids (`MAX_BULK`) en antwoordt altijd `200` met een
  resultaat per server. De orchestrator verwerkt de servers van één verzoek bewust na elkaar: bij elke start leest
  hij de bezetting van de nodes, en tien starts tegelijk zouden allemaal dezelfde stand lezen.
- **Keuze:** pakketten van `Servers.BulkMaxIds` (config, 100), na elkaar. Een pakket dat helemaal mislukt, geeft
  zijn servers die fout; het volgende pakket wordt toch verstuurd. `ShouldProcess` één keer voor de hele groep.
- **Verworpen:** de pakketten parallel versturen: dat doorkruist precies wat de orchestrator met zijn volgorde wil
  bereiken. Ook verworpen: per server een eigen `POST /deployments/<id>/stop`: honderden verzoeken lopen tegen de
  limiet van de gateway aan (429), en het bulk-endpoint bestaat al.

### K14 — Drift detection: de inventaris is de gewenste staat (#160)

- **Vraag:** het voorstel zegt dat `Sync-NexusFleet` "een gewenste staat (JSON)" vergelijkt met de werkelijkheid. Is
  dat een nieuw bestand, en hoe wordt er vergeleken en hersteld?
- **Gevonden:** de gewenste staat bestaat al. De inventaris (JSON) zegt welke servers nodes zijn, met naam, locatie,
  `agentUrl` en `reach`; de config zegt hoe de agent-container moet draaien. En elke installatiestap heeft al een
  `Test` die nagaat of de server daarvoor in orde is: dat is een vergelijking van gewenst met werkelijk.
- **Keuze:** geen tweede bestand. `Sync-NexusFleet` draait per server de droge run van de installatie. Elke stap die
  niet in orde is, is één verschil; de stap zegt zelf in woorden wat er afwijkt (`State.Detail`). Herstellen is
  `Install-NexusNode` op de servers met verschillen, die alleen de stappen toepast die niet in orde zijn. Nodes die
  NexusInfra kent maar de inventaris niet, worden gemeld (`Unmanaged`) en nooit verwijderd.
- **Verworpen:** een apart "desired state"-bestand met een eigen vergelijker. Dan staat dezelfde kennis (wat is een
  goede node?) op twee plaatsen, en moet elke nieuwe stap ook daar bijgeschreven worden. Ook verworpen: onbekende
  nodes automatisch verwijderen. Een vergeten regel in de inventaris zou dan een draaiende node kosten.
- **Gevolg:** een nieuwe installatiestap wordt vanzelf ook op drift gecontroleerd. Wat de stappen niet kunnen zien,
  ziet `Sync-NexusFleet` ook niet: een gewijzigd geheim van de agent wordt nooit teruggelezen van de server.

### K15 — Connectoren: wat is NexusInfra, wat is NexusFleet (extra, goedgekeurd 2026-10-29)

- **Vraag:** de docent keurde de extra goed: "NexusFleet moet ook voor een ander platform dan NexusInfra kunnen
  werken, door alles wat specifiek is voor NexusInfra achter een connector te zetten." Wat is vandaag specifiek voor
  NexusInfra, waar komt de grens, en hoe ziet een connector eruit zonder dat de code moeilijker uit te leggen wordt?
- **Inventaris (de stand op `dev` na #174):**

  | Onderdeel | NexusInfra-specifiek? | Waarom |
  |---|---|---|
  | Inventaris, `Import-NexusInventory` | nee | hosts, adressen, gebruikers, sleutels: elk platform heeft dat nodig |
  | Transport (`ssh`), stap-runner, rollback, parallelle lus, logging, `-WhatIf`, resultaatobjecten, weergave | nee | de motor van NexusFleet |
  | Preflight: Reachable, SshAuth, OS, Sudo, DiskSpace, Docker | nee | gaan over de host zelf |
  | Preflight: Broker, AgentLink | **ja** | de RabbitMQ-broker en de agent link bestaan alleen bij NexusInfra |
  | Stap `Docker` (10) | nee | elk platform met een agent-container heeft Docker nodig |
  | Stappen `RegisterNode`, `AgentContainer`, `VerifyHealthy`, `AgentReachable` (20–50) | **ja** | `/nodes`, de agent-image, `NODE_ID`, `RABBITMQ_URL`, heartbeats, `/nodes/<id>/disk` |
  | `Invoke-NexusApi` | grotendeels | Bearer-token, foutcodes en retries zijn algemeen; de paden zijn NexusInfra |
  | `Connect-NexusInfra` (`/me`, `/users`, `/config`) | **ja** | hoe je controleert dat een token nodes mag beheren |
  | `Get-NexusFleetStatus`, `Sync-NexusFleet`, `Remove-NexusNode` | gemengd | de lus en de vergelijking zijn algemeen; `GET /nodes`, `DELETE /nodes/<id>`, `health`, `lastHeartbeat` niet |
  | `Get-NexusServer`, `Invoke-NexusFleetAction` | **ja** | `/deployments`, `/deployments/bulk` |
  | Config: `Api`, `Agent`, `Broker`, `Health`, `Servers` | **ja** | waarden van NexusInfra |
  | Config: `Ssh`, `Preflight`, `Docker`, `Install`, `Log` | nee | over de hosts en de module |

- **Opties:**
  1. een aparte module per platform, zoals SecretManagement en zijn extensies (`NexusFleet.NexusInfra`,
     `NexusFleet.Portainer`);
  2. een map per platform binnen de module (`src/connectors/<Naam>/`), die zich registreert zoals een stap dat doet;
  3. alles laten zoals het is en per platform `if`-blokken toevoegen.
- **Keuze (voorstel van Claude Code, door Tom te bevestigen):** optie 2, naar hetzelfde patroon als de stappen.
  - Een connector is een map `src/connectors/<Naam>/` met één bestand `Connector.ps1`, dat
    `Register-NexusConnector` aanroept met de **platform-operaties** als scriptblokken (verbinden, nodes ophalen in
    een vaste vorm, een node verwijderen, servers ophalen, een bulkactie), en de **stappen van dat platform**
    (`Register-NexusStep -Connector '<Naam>'`) in dezelfde map.
  - De motor kiest de connector uit de config: een nieuwe sleutel `Platform` (standaard `'NexusInfra'`). Alleen de
    stappen zonder connector (`Docker`) en die van de gekozen connector draaien.
  - Elke connector geeft nodes terug in één vorm (`NexusFleet.PlatformNode`: `Id`, `Name`, `Location`, `Health`
    `healthy|degraded|offline|unknown`, `LastSeen`), zodat status, drift en verwijderen niets van het platform weten.
  - De config-secties blijven waar ze zijn: geen bestaande sleutel verhuist, dus geen enkel lokaal bestand breekt.
    Elke connector zegt welke secties van hem zijn.
  - De bestaande cmdlets blijven werken zoals nu. Er komt `Connect-NexusFleet -Platform <Naam>` bij;
    `Connect-NexusInfra` wordt daar een verkorte vorm van.
  - **Het bewijs dat het contract klopt:** een tweede, echte connector. Voorstel: **Portainer** (CE). Het heeft
    hetzelfde model als NexusInfra: een agent-container op elke host (`portainer/agent`, poort 9001) en een REST-API
    waarin je die host als "environment" registreert (`POST /api/endpoints`, `EndpointCreationType=2`), opvraagt
    (`GET /api/endpoints`) en verwijdert (`DELETE /api/endpoints/<id>`), met een API-sleutel (`X-API-Key`). Een
    verzonnen demo-platform zou alleen bewijzen dat het contract op zichzelf past.
- **Verworpen:** optie 1 (aparte modules): voor een schoolproject en twee platformen te veel publicatie- en
  versiewerk, en moeilijker te testen in één CI. Het contract wordt wel zo gemaakt dat een map later een eigen module
  kan worden. Optie 3: elke nieuwe connector zou in alle bestanden `if`-blokken toevoegen; dat is precies wat de
  extra wil vermijden.
- **Gevolg:** de motor praat met "een platform" in plaats van met NexusInfra. Een platform toevoegen is een map
  toevoegen. Het tweede punt van de docent (aanroepbaar door andere tools) wordt bewaakt met een test: geen cmdlet
  vraagt iets interactief als alle parameters gegeven zijn. De ombouw gebeurt in kleine PR's waarin het gedrag voor
  NexusInfra niet verandert: de bestaande tests en de CI-demo moeten ongewijzigd groen blijven. Het ontwerp in het
  Engels, en hoe je een connector schrijft: [connectors.md](connectors.md).

### K16 — Rolling onderhoud: de upgrade is een installatie met `-Force` (#187)

- **Vraag:** het voorstel zegt "per node: in onderhoud zetten, servers verplaatsen, agent upgraden, terugzetten, en
  stoppen zodra er iets misloopt". Wat doet NexusInfra zelf al, en wat moet NexusFleet toevoegen?
- **Gevonden (NexusInfra, ook in 0.4.0):** `PATCH /nodes/:id/maintenance` betekent "laat draaien wat er draait, neem
  niets nieuws aan"; het stopt geen servers. Een server op een node in onderhoud kan niet starten (409). Een agent die
  opnieuw start, stopt de servers niet: dat zijn eigen containers, en de nieuwe agent meldt bij het starten wat er
  draait (#244). Verplaatsen bestaat (`POST /deployments/:id/migrate`), maar alleen voor een gestopte server, zonder
  databases, en het kopiëren loopt op de achtergrond.
- **Keuze:** een nieuwe cmdlet `Update-NexusNode`. Hij doet de nodes één na één, nooit tegelijk, en per node:
  onderhoud aan, eventueel de servers stoppen (`-Servers Stop`), `Install-NexusNode -Force` voor die ene server
  (image ophalen, agent opnieuw maken, wachten op healthy en bereikbaar), onderhoud uit, de gestopte servers weer
  starten. De eerste node die mislukt, stopt de run; de nodes erna krijgen `NotRun`. Standaard blijven de servers
  draaien (`Keep`): dan merkt geen enkele server iets van de upgrade.
- **Wat er na een fout overblijft:** de node gaat weer uit onderhoud, want hij stond er voor de run ook niet in. Na
  een mislukte upgrade is hij offline, en NexusInfra zet niets op een node die niet healthy is. Gestopte servers
  blijven gestopt en staan in het resultaat. Een node die al in onderhoud stond toen de run begon, wordt overgeslagen
  (`Skipped`): iemand heeft hem bewust uit de pool gehaald, en de run mag dat niet terugdraaien.
- **Verworpen:** een eigen upgradestap naast de installatie. Dan bestaan er twee manieren om een agent te maken, die
  uit elkaar kunnen groeien; nu maakt de upgrade de agent met precies de instellingen die `Install-NexusNode` en
  `Sync-NexusFleet` controleren. Ook verworpen: de nodes parallel doen met een limiet. Dan kan een slechte versie
  meerdere nodes tegelijk breken, en "stoppen bij de eerste fout" is niet meer eenduidig.
- **Later gebouwd (K49):** servers verplaatsen (`-Servers Move`, #188). Dat vraagt een keuze van doelnode, wachten op een
  kopie op de achtergrond, en servers in het node-lab om het echt te bewijzen. Het hoort bij dezelfde cmdlet; de
  vraag voor Tom is of het voor de oplevering nodig is, of dat `Keep` en `Stop` volstaan.

### K17 — Wat een platform over een node zegt: `NexusFleet.PlatformNode` (#177)

- **Vraag:** status, drift en verwijderen lazen de velden van NexusInfra zelf (`id`, `health`, `lastHeartbeat`,
  `connection`, `linked`, `maintenance`, `cpuPercent`, ...). Achter een connector mag de motor die namen niet meer
  kennen. Maar `ConvertTo-NexusNodeStatus` heeft controles die alleen bij NexusInfra bestaan (de agent link, het
  verschil tussen `reach` in de inventaris en `connection` in NexusInfra) en toont velden die NexusInfra geeft
  (onderhoud, CPU, RAM). Waar komen die?
- **Opties:**
  1. `PlatformNode` heeft alleen `Id`, `Name`, `Location`, `Health`, `LastSeen` en `Raw`; de status leest de rest uit
     `Raw` (de velden van NexusInfra);
  2. elke connector maakt zelf het hele statusobject;
  3. `PlatformNode` krijgt ook de velden die meer platformen kunnen hebben (`Maintenance`, `Connection`, `Linked`,
     `AgentUrl`, `CpuPercent`, `RamUsedMb`, `RamTotalMb`, `$null` als het platform ze niet heeft) en een lijst
     `Problem`: wat alleen het platform zelf kan zien, al in gewone woorden.
- **Keuze (voorstel van Claude Code, bevestigd door Tom op 2026-12-13):** optie 3.
  - De `GetNodes` van NexusInfra zet elk record om: id = `Id` = `Name` (de naam in de inventaris), een hartslag van
    1970 = nooit (`LastSeen` `$null`), geen `connection` = `direct`, en een outbound node waarvan de link niet op is
    krijgt het probleem "its agent link is down" in `Problem`.
  - `ConvertTo-NexusNodeStatus` leest alleen de velden van `PlatformNode`. Het voegt de algemene problemen toe (niet
    geregistreerd, niet healthy, `reach` tegen `Connection`, de host, de agent-container) aan de `Problem` van de
    connector. Het krijgt de naam van het platform (`-Platform`), zodat de zinnen kloppen ("not registered in
    Portainer"); voor NexusInfra blijven ze letterlijk dezelfde.
  - Het statusobject (`NexusFleet.NodeStatus`) houdt dezelfde eigenschappen, in dezelfde volgorde: de tabelweergave,
    de CSV-export en wie de uitvoer al gebruikt, merken niets.
- **Verworpen:** optie 1: dan leest de motor nog steeds de veldnamen van NexusInfra, alleen via een omweg, en een
  tweede platform moet zijn velden onder die namen in `Raw` zetten. Optie 2: elke connector zou dezelfde logica
  (inventaris, host, agent-container) opnieuw schrijven, en het statusobject zou per platform verschillen.
- **Gevolg:** `PlatformNode` is groter dan in het eerste ontwerp (K15), maar elk veld zegt iets dat ook bij een ander
  platform kan bestaan; wat een platform niet heeft, is `$null`. `RemoveNode` meldt een weigering met de fout-id
  `NexusFleet.NodeInUse`; `Remove-NexusNode` laat de host dan ongemoeid, zoals vroeger bij een `409`. De stappen van
  NexusInfra (`RegisterNode`, `VerifyHealthy`, `AgentReachable`) blijven de API van NexusInfra zelf aanroepen: ze
  zitten in de connector, dus daar mag dat.

### K18 — `Connect-NexusFleet -Platform` moet het platform van de config zijn (#178)

- **Vraag:** `Connect-NexusFleet` krijgt `-Platform`. Maar elke cmdlet daarna (`Install-NexusNode`,
  `Get-NexusFleetStatus`, ...) kiest zijn connector uit de config (`Platform`). Wat als die twee verschillen?
- **Opties:**
  1. de sessie bepaalt het platform: elke cmdlet leest het platform uit de sessie in plaats van uit de config;
  2. `-Platform` moet gelijk zijn aan `Platform` in de config; anders stopt `Connect-NexusFleet` met
     `NexusFleet.PlatformMismatch`, nog voor er iets verstuurd is. Zonder `-Platform` geldt de config.
- **Keuze (voorstel van Claude Code, bevestigd door Tom op 2026-12-13):** optie 2. De config blijft de enige plek die het
  platform kiest, zoals voor elke andere waarde. De sessie onthoudt het platform wel (`Platform`), zodat je ziet waarmee
  je verbonden bent. `Connect-NexusInfra` blijft bestaan als verkorte vorm (`Connect-NexusFleet -Platform NexusInfra`,
  met dezelfde parameters), zodat geen script of document breekt.
- **Verworpen:** optie 1: dan zouden sessie en config elk een deel van de keuze maken (de stappen komen uit de config,
  de verbinding uit de sessie), en moet elke cmdlet het platform uit twee plaatsen halen. Een verschil tussen de twee
  zou pas halverwege een installatie opvallen.
- **Gevolg:** van platform wisselen is: `Platform` in `config/nexusinfra.local.psd1` aanpassen, en dan
  `Connect-NexusFleet`. Wie de config achteraf verandert zonder opnieuw te verbinden, krijgt de fouten van het nieuwe
  platform met de sessie van het oude; dat wordt niet apart gecontroleerd.

## Keuzes na de eerste demo op de lab-VM's (fase 4f)

### K19 — Waar config, inventaris, logs en geheimen staan (#189)

- **Vraag:** de eigen bestanden van de gebruiker (`config/nexusinfra.local.psd1`, `config/inventory.json`, `logs/`)
  staan vandaag in de clone van de repository. Zodra NexusFleet uit de PowerShell Gallery komt, is er geen clone:
  de module staat dan in een map van PowerShell, die bij een update vervangen wordt. Waar komen ze dan?
- **Opties:** (1) in de modulemap zelf (verdwijnt bij een update, en vraagt soms beheerdersrechten) · (2) in de
  map waar je het commando start (elke map een andere config, logs verspreid over je schijf) · (3) een vaste map van
  de gebruiker, zoals andere tools dat doen (`git`, `gh`, `az`).
- **Keuze (voorstel van Claude Code, bevestigd door Tom op 2026-12-13):** optie 3. `Get-NexusUserFolder` geeft de map:
  Windows `%APPDATA%\NexusFleet`, Linux en macOS `$XDG_CONFIG_HOME/nexusfleet` of `~/.config/nexusfleet`.
  `NEXUSFLEET_HOME` kiest een andere map (de tests gebruiken dat, zodat ze nooit aan je eigen bestanden komen).
  - **Config:** `config.psd1` in die map. De volgorde, elk over het vorige heen: `config/nexusinfra.psd1` (de
    standaard) → `config.psd1` in de gebruikersmap → `config/nexusinfra.local.psd1`, of het bestand dat
    `NEXUSFLEET_CONFIG` noemt. Het meest specifieke wint, zoals bij `git config` (systeem → gebruiker → repository).
    Zo blijft elk bestaand lokaal bestand van Tom werken en wint het zoals vroeger, en een sessievariabele
    (`NEXUSFLEET_CONFIG`, het node-lab) wint van alles.
  - **Logs:** `Log.Directory = ''` betekent nu `logs/` in de gebruikersmap, niet meer in de map waar je het commando
    start. Een eigen pad blijft mogelijk. CI haalt de logs daar op (`collect-lab-logs`).
  - **Geheimen:** `secrets/` in dezelfde map, zie K20.
  - **Inventaris:** `inventory.json` in dezelfde map, voor hosts die `Add-NexusNode` toevoegt (K21).
- **Verworpen:** optie 1 en 2, om de redenen hierboven. Ook verworpen: de gebruikersmap boven het lokale bestand
  laten winnen. Dan zou een adres dat `Connect-NexusInfra` onthoudt stil een bestand overschrijven dat Tom zelf
  schreef.
- **Gevolg:** wie vroeger `logs/` in de repository opende, vindt ze nu in de gebruikersmap. Een bestand in de
  repository dat een waarde zet, wint van wat `Connect-NexusInfra` onthoudt; `Connect-NexusInfra` zegt dat dan.

### K20 — Geheimen bewaren zonder kluis (#190, beslist door Tom op 2026-12-10: `Auto`)

- **Vraag:** bij de demo van 4 december waren voor het bewaren van drie geheimen twee extra modules, een kluis en
  een kluiswachtwoord nodig dat elke sessie terugkwam (F5). Kan het eenvoudiger, zonder een geheim ooit als leesbare
  tekst op schijf te zetten?
- **Wat er bestaat:** `Export-Clixml` schrijft een `SecureString` naar een bestand. Op **Windows** versleutelt het
  die met DPAPI: alleen hetzelfde Windows-account op dezelfde pc kan het terug lezen, zonder extra wachtwoord. Op
  **Linux en macOS** versleutelt `Export-Clixml` een `SecureString` **niet**: het bestand bevat het geheim als hex,
  dus gewoon leesbaar.
- **Opties voor Linux en macOS:** (a) toch een bestand, met rechten `600` en een waarschuwing · (b) een eigen
  versleuteling met een sleutel in een ander bestand (dan ligt de sleutel naast het slot) · (c) daar
  SecretManagement gebruiken als het er is, en anders weigeren te bewaren: de gebruiker geeft het geheim dan per run
  mee, of `Connect-NexusInfra` vraagt het token opnieuw.
- **Beslist (Tom, 2026-12-10): `Auto` is de standaard.** Tot dan bleef de standaard `SecretManagement`. Het
  voorstel van Claude Code: een sleutel `Secrets.Store` met de waarde `Auto`: op Windows een bestand per geheim in `secrets/` van de gebruikersmap (DPAPI), op Linux en macOS optie (c).
  `File` en `SecretManagement` kiezen het zelf; `File` op Linux of macOS wordt geweigerd
  (`NexusFleet.SecretFileUnsupported`). Op Windows wordt een geheim dat vroeger met SecretManagement bewaard werd nog
  altijd gevonden als er geen bestand is, zodat niets van vroeger breekt. Alleen `Get-NexusStoredToken` en
  `Save-NexusStoredToken` weten waar een geheim staat (via `Get-NexusSecretStore`).
- **Verworpen:** (a), omdat "600 en een waarschuwing" nog altijd een leesbaar geheim op schijf is, in back-ups en
  op elke schijf zonder versleuteling; (b), omdat het alleen het probleem verplaatst en moeilijk uit te leggen is.
- **Gevolg:** de doelgebruiker (Windows) heeft geen extra module en geen kluiswachtwoord meer nodig. Wie op Linux of
  macOS werkt (ook NexusFleet op de NexusInfra-server, K25), kiest bewust voor een kluis of voor geheimen per run;
  daar leest NexusFleet de agent-geheimen toch uit de `.env` (K23), zodat alleen het API-token overblijft.

### K21 — `Add-NexusNode` schrijft de hosts in de inventaris van de gebruiker (#198)

- **Vraag:** `Add-NexusNode -Address` installeert hosts zonder inventarisbestand (F3). Maar `Get-NexusFleetStatus`,
  `Sync-NexusFleet` en `Remove-NexusNode` werken met hosts uit een inventaris. Moet `Add-NexusNode` de hosts ergens
  bewaren, zodat die cmdlets ze later kennen?
- **Opties:** (1) niets bewaren: wie later drift wil zien, schrijft alsnog een inventaris · (2) elke host bewaren
  vóór de installatie · (3) alleen de hosts bewaren die na de installatie een gezonde node zijn.
- **Keuze (voorstel van Claude Code, door Tom te bevestigen):** optie 3. Na een geslaagde installatie (niet bij
  `-WhatIf`, niet bij een mislukte host) schrijft `Save-NexusUserInventory` de host in `inventory.json` in de
  gebruikersmap (K19), in hetzelfde formaat als elke inventaris. Een host met dezelfde naam, of hetzelfde adres en
  dezelfde poort, wordt vervangen in plaats van verdubbeld. `Import-NexusInventory` zonder `-Path` leest dat bestand,
  dus `Import-NexusInventory | Get-NexusFleetStatus` werkt meteen. `Add-NexusNode` vraagt daarvoor `ShouldProcess`.
- **Verworpen:** optie 1, omdat de doelgebruiker dan na de eerste stap toch een JSON-bestand moet schrijven, precies
  wat F3 wil vermijden. Optie 2, omdat een host die niet geïnstalleerd raakte (een tikfout in het adres) dan blijft
  terugkomen als probleem in de status en als drift.
- **Gevolg:** geen tweede installatiepad: `Add-NexusNode` maakt met `ConvertTo-NexusHostList` (de controles van
  `Import-NexusInventory`, naar daar verhuisd) dezelfde `NexusFleet.Host`-objecten en geeft ze aan
  `Install-NexusNode`. Een host weghalen uit de inventaris van de gebruiker gebeurt voorlopig met de hand (later:
  inventaris-cmdlets, "Later" in TODO.md).

### K22 — De knop "Nieuwe node" in het panel draait NexusFleet (#206, bevestigd door Tom op 2026-12-09)

**Vraag.** Tom wil (2026-12-05) dat de knop "Nieuwe node" in NexusInfra een machine echt tot node maakt, met
NexusFleet. Wie voert NexusFleet dan uit, waar staat de SSH-sleutel, en hoe komen de geheimen en de voortgang mee?

**Voorstel.** Een eigen container `nexusfleet-runner` naast de control plane (PowerShell 7, ssh, de module), alleen
op het interne netwerk. De orchestrator start een job; de runner voert `Add-NexusNode` uit en geeft de
resultaatobjecten als JSON terug. De runner heeft een eigen SSH-sleutel; het panel toont de publieke helft, die je
op de nieuwe machine zet. De agent-geheimen komen uit de `.env` van de control plane. De orchestrator maakt per job
een API-token van 20 minuten op naam van de beheerder die op de knop drukt, en trekt het daarna in. Het contract
staat in [panel-integration.md](panel-integration.md).

**Verworpen.**
- *Het panel toont alleen een commando om te kopiëren* (zoals Portainer en Rancher doen): veilig en simpel, maar dan
  doet de knop zelf niets; Tom wil juist de echte integratie als demo.
- *De orchestrator voert `pwsh` zelf uit*: dan komen PowerShell, ssh en de SSH-sleutels in de orchestrator, het
  onderdeel met de meeste rechten. Een aparte container houdt dat gescheiden en is uit te zetten (profiel `fleet`).
- *Een vast API-token voor de runner*: een geheim dat altijd geldig is en in geen enkel log naar een persoon wijst.

**Gevolg.** Eén installatiepad blijft: de runner roept alleen `Add-NexusNode` aan. De NexusInfra-kant zijn
`fleet-support:`-commits, op een aparte branch tot Tom beslist.

### K23 — De agent-geheimen uit de `.env` van NexusInfra lezen (#218, Tom, 2026-12-05)

**Vraag.** Elke node-agent heeft drie waarden nodig (`RABBITMQ_USER`, `RABBITMQ_PASS`, `INTERNAL_API_TOKEN`). Die
moest je overtypen uit de `.env` van NexusInfra en daarna bewaren, wat zonder kluis niet lukte (K20). Kan het
eenvoudiger?

**Keuze (Tom).** De waarden staan altijd in de `.env` van de NexusInfra-installatie. NexusFleet leest ze daar zelf,
bij elke installatie: op deze computer, of op de control plane over ssh (`cat`, of `sudo -n cat` als de gebruiker het
bestand niet mag lezen). Alleen **waar** het bestand staat wordt onthouden (configsectie `ControlPlane`, in de
gebruikersmap); de waarden zelf nooit. De volgorde: parameters, dan wat `Set-NexusAgentSecret` bewaarde (een waarde
die je met de hand instelt), dan de `.env`. De begeleide setup vraagt de plaats één keer.

**Verworpen.**
- *De waarden laten overtypen en bewaren*: dat was de oude weg; ze verouderen als het wachtwoord verandert en ze
  hebben een kluis nodig.
- *Een API-route in NexusInfra die de geheimen teruggeeft*: dan kan elk API-token de broker- en agent-geheimen lezen,
  terwijl de `.env` alleen leesbaar is voor wie al op de control plane kan inloggen.

**Gevolg.** Voor de agent-geheimen is K20 (bewaren zonder kluis) niet meer nodig; voor het API-token blijft K20 open.
Leest NexusFleet de `.env` over ssh, dan heeft het SSH-toegang tot de control plane nodig.


### K24 — Een vers geïnstalleerde host zelf klaarzetten met het wachtwoord (#220, Tom, 2026-12-05)

**Vraag.** Een node toevoegen vroeg een host die al klaarstond: inloggen met een sleutel, en `sudo` zonder wachtwoord.
Een cloud-VM heeft dat meteen, een vers geïnstalleerde Ubuntu niet: daar log je in met een wachtwoord, en `sudo` vraagt
een wachtwoord. Dan moest je eerst zelf een sleutel en een sudoers-regel zetten. Kan "Ubuntu installeren met SSH aan,
en meteen de node toevoegen"?

**Keuze (Tom).** NexusFleet zet zo'n host zelf klaar, één keer, met het wachtwoord van de gebruiker:
- Eerst één snelle ssh-oproep (`sudo -n true`, `Get-NexusHostReadiness`): klaar, sleutel ontbreekt, sudo vraagt een
  wachtwoord, of onbereikbaar.
- Is de host niet klaar, dan logt NexusFleet één keer in **met het wachtwoord** (`Invoke-NexusHostBootstrap`), zet de
  publieke sleutel in `~/.ssh/authorized_keys` en schrijft `<user> ALL=(ALL) NOPASSWD:ALL` naar
  `/etc/sudoers.d/nexusfleet-<user>`, nadat `visudo -c` de regel goedkeurde. Als root zonder `sudo` wordt `sudo`
  geïnstalleerd.
- De sleutel is die van `-KeyFile`, of anders NexusFleet's eigen sleutel `ssh/nexusfleet_ed25519` in de gebruikersmap
  (eenmalig gemaakt met `ssh-keygen`).
- `Add-NexusNode` vraagt het in de terminal (of krijgt `-Password`); de begeleide setup biedt "prepare" aan wanneer
  alleen SshAuth of Sudo faalt; het panel krijgt velden voor de wachtwoorden (#221).

Hoe het wachtwoord reist: ssh leest een wachtwoord nooit van stdin, alleen van de terminal of van een programma in
`SSH_ASKPASS`. NexusFleet schrijft zo'n klein programma (zonder wachtwoord erin) dat de omgevingsvariabele
`NEXUSFLEET_SSH_PASSWORD` afdrukt; die variabele bestaat alleen zolang ssh loopt (`SSH_ASKPASS_REQUIRE=force`,
OpenSSH 8.4+). Het sudo-wachtwoord gaat als stdin-regel naar `sudo -S`. Geen wachtwoord komt op een opdrachtregel, in
een log of op schijf.

**Verworpen.**
- *Een eigen gebruiker `nexusfleet` aanmaken op de host*: dat is een stap meer, geen minder. Je moet nog steeds met de
  bestaande gebruiker en zijn wachtwoord binnen om die gebruiker te maken.
- *Elke run met het wachtwoord werken (`sudo -S` bij elke stap)*: dan moet het wachtwoord bewaard worden, of bij elke
  run opnieuw getypt. Na één keer klaarzetten is het nooit meer nodig.
- *`sshpass`*: een extra programma op elke computer (niet op Windows), en het geeft het wachtwoord via een
  opdrachtregel of een bestand.
- *De terminal-prompt van ssh zelf laten vragen*: werkt niet zonder terminal (het panel, CI) en vraagt het wachtwoord
  twee keer (login en sudo).

**Gevolg.**
- De gebruiker krijgt `sudo` zonder wachtwoord, zoals `ubuntu` of `azureuser` op een cloud-VM. NexusFleet had die
  rechten toch al nodig.
- Omgevingsvariabelen gelden voor het hele PowerShell-proces: klaarzetten gebeurt daarom host na host, nooit in
  parallelle runspaces.
- Op Windows draait het askpass-programma als `.cmd` dat deze PowerShell start; dat is nog niet op een echte
  Windows-computer getest (de unit-tests draaien wel op Windows, de echte ssh-login alleen op Linux).
- De host moet wachtwoord-logins toestaan (`PasswordAuthentication yes`, de standaard op Ubuntu Server; root mag
  standaard niet met een wachtwoord inloggen).

### K25 — Overal bereikbaar zonder VPN: een jump host, en NexusFleet op de NexusInfra-server (#235, #236, Tom, 2026-12-09)

**Vraag.** Tom (2026-12-09): NexusFleet moet werken vanaf een Windows-pc én vanaf de server waar NexusInfra op draait,
voor machines op hetzelfde LAN, in een ander datacenter en in Azure, en zonder VPN (dat werd al vroeg vastgelegd). Een
productie-VM heeft vaak geen publiek IP of geen SSH open naar internet: hoe komt NexusFleet er dan bij?

**Gekozen.**
- *Een jump host (bastion)* per host of in `defaults`: `jumpHost` (`[user@]host[:port]`) en optioneel `jumpKeyFile`;
  `Add-NexusNode -JumpHost`. Dat is de gangbare manier in datacenters en in Azure (Microsoft raadt SSH rechtstreeks naar
  internet af). De login naar de host zelf gaat nog altijd end-to-end; de jump host geeft alleen bytes door.
- Gebouwd als `ProxyCommand`: een tweede ssh naar de jump host met `-W`, met dezelfde regels als elke NexusFleet-call
  (BatchMode, ConnectTimeout, accept-new, de sleutel, het known_hosts-bestand), het ssh-programma met zijn volledige
  pad en elk pad tussen aanhalingstekens, zodat het op Windows en Linux hetzelfde werkt.
- De host key van een host achter een jump host staat in known_hosts als `<adres>:<poort>@<jump>:<poort>`
  (`HostKeyAlias`): `10.0.0.4` bestaat in veel netwerken, en twee netwerken mogen elkaars sleutel niet "wijzigen".
- *NexusFleet op de NexusInfra-server*: wie daar met `http://localhost:9400` verbindt, gaf elke node `localhost` als
  broker en als agent link mee. Dat wordt nu geweigerd vóór er een host aangeraakt wordt, met een `Fix:`
  (`Test-NexusLoopbackHost`; preflight Broker en AgentLink; `NexusFleet.BrokerUrlInvalid`,
  `NexusFleet.AgentLinkLoopback`). En de `.env` van NexusInfra, die alleen root mag lezen, wordt daar gelezen met
  `sudo -n cat` (`Read-NexusLocalFile`), net zoals over ssh.
- *Het publieke adres van NexusInfra* (Tom, 2026-12-10): NexusInfra geeft `PANEL_URL` in `GET /config` (`panelUrl`,
  NexusInfra #577, `fleet-support:`). Verbindt NexusFleet op localhost, dan bewaart `Connect-NexusFleet` dat adres als
  `PublicUrl` op de sessie, en daaruit komen het broker-adres en de agent link. Zonder `PANEL_URL` blijft de weigering
  met een `Fix:`.

**Verworpen.**
- *`ssh -J`*: start de tweede ssh zonder onze opties. Die zou kunnen wachten op "yes" bij een nieuwe host key of op een
  wachtwoord, en kent de sleutel niet. Op Windows vond oudere OpenSSH het programma `ssh` voor `-J` zelfs niet.
- *Een eigen ssh-configbestand met `-F`*: OpenSSH geeft `-F` wel door aan de tweede ssh, maar zonder
  aanhalingstekens, dus een pad met een spatie (`C:\Users\Tom Dekoning\...`) breekt.
- *Een VPN (WireGuard, Tailscale)*: tegen de afspraak van het project, en een extra stuk software op elke machine.
- *Azure Bastion (de beheerde dienst)*: dat is geen gewone SSH-server; ermee werken vraagt `az network bastion` per
  VM. Een kleine Linux-VM als jump host, of NexusFleet in hetzelfde Azure-netwerk, doet hetzelfde met gewone ssh.
- *Altijd het publieke adres van NexusInfra gebruiken*, ook als je niet op localhost verbindt: wie het panel op een
  LAN-adres gebruikt met LAN-nodes, zou dan een publiek adres opgedrongen krijgen. Alleen bij localhost dus.

**Gevolg.**
- Een host achter een jump host heeft meestal ook `reach: outbound` nodig: de control plane kan een privé-adres
  evenmin bereiken, tenzij ze in hetzelfde netwerk staat.
- Twee hosts met hetzelfde privé-adres achter verschillende jump hosts mogen in één inventaris, met verschillende namen.
- De standaardconfig (`http://localhost:9400`) laat de Broker-check nu falen tot het panel-adres ingesteld is: dat is
  de bedoeling, want met `localhost` werkte geen enkele node.
- Getest: unit-tests, een LocalSsh-test met de echte ssh op Linux, Windows en macOS (ProxyCommand met een pad met een
  spatie), en een Integration-test door de E1-labcontainer als zijn eigen jump host. Een echte jump host in Azure is
  niet getest.

### K26 — Een rollback zet terug wat er was, niet alleen weg wat erbij kwam (#243, #244, Tom, 2026-12-10)

**Vraag.** Tom (2026-12-10): rollbacks moeten perfect zijn. Een audit vond twee gaten:
- `AgentContainer` verving een draaiende agent (`-Force`, `Update-NexusNode`, een herstel door `Sync-NexusFleet`) door
  hem te verwijderen. Faalde een latere stap, dan haalde de rollback ook de nieuwe weg: de node had **geen** agent meer.
  Bij een outbound-host was bovendien een nieuw link-token gemaakt, dat de link van de oude agent verbrak.
- `RegisterNode` verwijderde alleen een record dat de run zelf maakte. Een bestaand record waarvan de run naam, locatie
  of agentUrl veranderde, hield na een rollback de nieuwe waarden.

**Gekozen.**
- `Apply` van `AgentContainer` stopt de oude agent en hernoemt hem naar `<naam>-previous`, en kopieert zijn env-bestand
  naar `.previous`. `Rollback` verwijdert de nieuwe container, hernoemt de oude terug, zet zijn env-bestand terug en
  start hem. Pas als **alle** stappen van de host gelukt zijn, verwijdert een nieuwe, optionele fase van het stapcontract,
  `Complete`, de bewaarde agent.
- Een outbound-agent waarvan de link werkt, houdt zijn eigen link-token: het wordt op de host uit de draaiende container
  gelezen en verlaat de host nooit. Alleen een node zonder werkende link krijgt een nieuw token.
- `RegisterNode` onthoudt in zijn `Test` het record zoals het was, en `Rollback` stuurt die waarden terug met `POST /nodes`.
- `Remove-NexusNode` ruimt ook een `<naam>-previous` op die een onderbroken run achterliet.

**Verworpen.**
- *De oude agent pas verwijderen na de controle, zonder hernoemen*: twee containers kunnen niet tegelijk poort 9100
  publiceren, en twee agents voor één node sturen allebei heartbeats.
- *Bij een rollback de oude agent opnieuw aanmaken uit de config*: dan komt niet de agent terug die er was (een ander
  image, andere geheimen), maar een nieuwe.
- *Altijd een nieuw link-token*: dan kan een rollback van een outbound-host de oude agent nooit terugbrengen.

**Gevolg.**
- Tijdens een installatie staat de oude agent even gestopt op de host; dat was al zo (hij werd verwijderd).
- Getest met de nep-fleet, met de echte scripts tegen een nagebootste `docker` en `sudo`, en in de integratietest op het
  node-lab: een vervanging die faalt start dezelfde container weer, een vervanging die lukt laat niets achter.

## Keuzes voor de tweede connector (Portainer, #180)

### K27 — De Portainer-connector: dezelfde `Api`, eigen secties, de sleutel in een eigen header (#180)

> Voorstel van Claude Code, door Tom te bevestigen.

**Vraag.** De motor kende maar één manier om een API aan te spreken (`Invoke-NexusApi`: een bearer-token, de
foutmeldingen van NexusInfra) en las de agent-container altijd uit de sectie `Agent`. Portainer wil zijn API-sleutel
in de header `X-API-Key`, maakt een environment aan met een multipart-formulier, en heeft een andere agent
(`portainer_agent`, poort 9001). Waar komen die verschillen?

**Gekozen.**
- `Invoke-NexusApi` blijft de enige functie die een API aanroept. Ze krijgt drie optionele parameters: `-TokenHeader`
  (de sleutel in die header in plaats van als bearer-token), `-Form` (een multipart-formulier) en `-Platform` (de naam
  in de foutmeldingen, standaard NexusInfra). Een `304` wordt `NexusApi.NotModified`, en een fout
  `{ message, details }` wordt gelezen zoals NexusInfra's `{ error }`. Voor NexusInfra verandert er niets.
- De Portainer-connector roept Portainer alleen aan via één eigen functie, `Invoke-NexusPortainerApi`, die die
  parameters invult.
- **Eén platform per config.** De sectie `Api` beschrijft de server van het gekozen platform: met `Platform =
  'Portainer'` is `Api.BaseUrl` het Portainer-adres met `/api`, en `Api.SecretName` de naam van de opgeslagen
  Portainer-sleutel. Zo blijven `Connect-NexusFleet`, de sessie en `Get-NexusApiParameter` zoals ze zijn.
- Wat alleen van Portainer is, staat in twee nieuwe secties: `Portainer` (header, groep, naam van het geheim, wachttijd)
  en `PortainerAgent` (image, containernaam, poort, herstartbeleid, socket, volumes-map, env-bestand, naam van de
  variabele).
- Een connector zegt welke sectie zijn agent-container beschrijft: `Register-NexusConnector -AgentSection` (standaard
  `Agent`). Status en verwijderen lezen `ContainerName` en `EnvFile` via `Get-NexusAgentConfig` uit die sectie.

**Verworpen.**
- *Een eigen `Invoke-PortainerApi` naast `Invoke-NexusApi`*: dan bestaan er twee kopieën van de time-outs, de retries,
  de foutcodes en de weigering van `http://`, die uit elkaar groeien.
- *Een `Api`-sectie per platform* (`PortainerApi.BaseUrl`, ...): dan moet elke cmdlet die een verbinding maakt weten
  welke sectie bij welk platform hoort, en dat is precies wat de connector moest verbergen.
- *De Portainer-waarden in `Agent` zetten*: dan moet je bij elke wissel van platform tien sleutels aanpassen.

**Gevolg.** Van NexusInfra naar Portainer wisselen is `Platform`, `Api.BaseUrl` en `Api.SecretName` aanpassen en
opnieuw verbinden. Twee platformen tegelijk beheren kan niet met één config; dat was met K18 al zo.

### K28 — De geheimen van de agent: een platform-operatie `GetSecrets` (#180)

> Voorstel van Claude Code, door Tom te bevestigen.

**Vraag.** `Install-NexusNode` en `Add-NexusNode` zochten zelf de twee geheimen van NexusInfra (de broker-URL en
`INTERNAL_API_TOKEN`). De Portainer-agent heeft er één ander: het `AGENT_SECRET` dat de Portainer-server en al zijn
agents delen. Hoe vindt een installatie de geheimen van het juiste platform, zonder `if`-blokken per platform?

**Gekozen.**
- Een zevende platform-operatie, `GetSecrets`. Ze krijgt de geheimen die als parameter meegegeven zijn (`Given`) en geeft
  een hashtabel met SecureStrings terug, met dezelfde namen als de parameters van `Install-NexusNode`. Die wordt de
  `Secrets` van de stapcontext.
- NexusInfra's `GetSecrets` doet wat `Install-NexusNode` deed: `Get-NexusAgentSecret` (meegegeven, opgeslagen, of de
  `.env`, K23) en `Assert-NexusBrokerUrl`. Portainer's: `-AgentSecret`, anders het geheim dat
  `Set-NexusAgentSecret -AgentSecret` opsloeg.
- `Install-NexusNode` krijgt `-AgentSecret`; `Set-NexusAgentSecret` een tweede parameterset met alleen `-AgentSecret`.
- Het logboek verbergt elk geheim dat `GetSecrets` teruggeeft (en het broker-wachtwoord apart, zoals voorheen).

**Verworpen.**
- *Een `if ($config.Platform -eq ...)` in de cmdlets*: elke nieuwe connector zou dan alle cmdlets aanpassen (K15, optie 3).
- *Het geheim zonder `AGENT_SECRET`*: Portainer laat een agent zonder geheim toe, maar dan vertrouwt die agent de eerste
  Portainer-server die hem aanspreekt. Op een host die op het netwerk staat, is dat een open deur.

**Gevolg.** `Add-NexusNode` controleert de broker-URL nu ook vóór het een host klaarzet (vroeger pas in
`Install-NexusNode`); de waarschuwing over een andere broker-host komt één keer, uit `Install-NexusNode`.

### K29 — Hoe Portainer op het contract past (#180)

> Voorstel van Claude Code, door Tom te bevestigen.

**Vraag.** Portainer heeft geen "node" en geen "server" zoals NexusInfra. Hoe vertaal je zijn begrippen naar het
contract, en wat laat je weg?

**Gekozen.**
- **Een node is een agent-environment** (type 2), met dezelfde naam als de host in de inventaris. Status 1 (up) is
  `healthy`, 2 (down) is `offline`. Portainer heeft geen locatie, geen tijdstip van het laatste teken van leven en geen
  onderhoudsmodus: die velden zijn `$null` (K17).
- **Een server is een container** van een agent-environment. De id is `<environment>:<container>`, zodat een actie weet
  waar ze heen moet. De Portainer-agent zelf staat niet in de lijst: hem stoppen zou de environment afsnijden. Docker
  kent geen bulkactie, dus één verzoek per container; een `304` (staat al zo) telt als gelukt.
- **De volgorde 20 (agent), 25 (environment), 45 (controle).** Portainer roept de agent aan terwijl het de environment
  maakt, dus de agent komt eerst. De nummers 25 en 45 laten de plaatsen vrij waar de tests van NexusInfra op steunen.
- **De controle vraagt Portainer om opnieuw te kijken** (`POST /endpoints/<id>/snapshot`): uit zichzelf doet Portainer
  dat maar om de paar minuten, en de status kan nog die van de oude agent zijn.
- **Een environment van een ander type met dezelfde naam wordt niet overgenomen**: de stap stopt met een duidelijke
  fout. Een agent-environment met een ander adres of een andere groep krijgt `PUT` (zijn rechten en stacks blijven).
- **Weggelaten:** de optionele `-v /:/host` van de wizard (de agent zou het hele bestandssysteem van de host zien),
  Edge-agents (`reach: outbound` faalt in de preflight met een `Fix:`), en `Update-NexusNode` (Portainer heeft geen
  onderhoudsmodus).

**Verworpen.** *Een stack van Portainer als server*: een stack kan over meerdere containers en (bij Swarm) meerdere hosts
lopen, en starten of stoppen werkt per stack anders dan per container. Containers passen één op één op wat
`Invoke-NexusFleetAction` doet.

**Gevolg.** Status, drift, verwijderen en de servercmdlets werken voor Portainer zonder één regel eigen code in de
cmdlets. Geverifieerd tegen de broncode en de documentatie van Portainer CE ([connectors.md](connectors.md#verified)).

*Bijgewerkt 2026-12-23.* Twee dingen zijn sinds dit voorstel veranderd:
- **Bewezen tegen een echte Portainer.** Het Portainer-lab (Portainer CE 2.45.5, #270) draait in CI: de integratietest
  en de demo met de drie "Klaar als"-criteria (#277). Het lab vond één ding dat de broncode niet toonde: een agent die
  net start, geeft Portainer een `500` bij `POST /endpoints`, en de stap probeert dan opnieuw.
- **`Update-NexusNode` is niet meer weggelaten.** K39 maakte het rollende deel platform-onafhankelijk: voor Portainer is
  het host na host `Install-NexusNode -Force`, zonder onderhoudsmodus. De zin "`Update-NexusNode` (Portainer heeft geen
  onderhoudsmodus)" hierboven geldt dus niet meer; de rest van "Weggelaten" wel.

## Keuzes voor de extra back-ups (`feature/backups`)

### K30 — Back-ups: NexusFleet stuurt aan wat NexusInfra al heeft (#256, voorstel van Claude Code, door Tom te bevestigen)

- **Vraag:** wat doet `Backup-NexusFleet`, en maakt NexusFleet daarvoor zelf back-ups?
- **Gevonden** (NexusInfra `dev`, 2026-12-13; de routes bestaan al sinds `nexusfleet-baseline`):
  - Een back-up is een tar van de datamap van één server (deployment). De orchestrator vraagt hem aan de agent van
    de node (`POST /backups` op de agent), die hem schrijft in `BACKUP_DIR` = `/var/lib/nexusinfra/backups`: het
    volume `nexusinfra-backups` dat de stap `AgentContainer` altijd koppelt. Een node met een S3-bucket
    (`BACKUP_S3_*`) kopieert hem ook off-site; het record zegt `offsite: stored|failed|null`.
  - API per server: `GET /deployments/:id/backups` (lijst), `POST /deployments/:id/backups` (nu een back-up, antwoordt
    pas als de tar geschreven is, `409` als de server niet draait), `PUT /deployments/:id/backups/retention`,
    `GET .../:backupId/download`, `POST .../:backupId/restore`, `DELETE .../:backupId`. Het beleid staat in
    `GET /deployments/:id` als `backupRetention`.
  - Rechten: elke back-uproute vraagt de serverrechten `backup.manage`; een platformbeheerder heeft op elke server de
    rol `owner`, dus ook dat. Voor een API-token: lezen mag altijd, `POST`/`PUT`/`DELETE` vragen scope `write`. De
    scope `admin` is niet nodig (alleen voor `nodes.*`, `accounts.*` en dergelijke).
  - Planning bestaat al: schema's per server met de actie `backup` (`/deployments/:id/schedules`, cron).
  - Er is geen route voor de back-ups van de hele fleet of van één node, en `POST /deployments/bulk` kent geen actie
    `backup`.
- **Keuze:** vier connector-operaties (`GetBackups`, `InvokeBackup`, `GetBackupRetention`, `SetBackupRetention`) en
  vier platformneutrale cmdlets: `Get-NexusBackup` (lijst), `Backup-NexusFleet` (nu een back-up per server),
  `Test-NexusBackupRetention` en `Set-NexusBackupRetention` (K31). Alleen via `Invoke-NexusApi`; ssh is niet nodig.
- **Verworpen:**
  - *Zelf back-ups maken over ssh* (`docker cp` of een tar van de volumes): dan bestaan er back-ups die NexusInfra
    niet kent, die het panel niet kan terugzetten en die geen retentie hebben. Een tweede back-upsysteem naast
    NexusInfra.
  - *Een eigen planning* (NexusFleet als cron): NexusInfra heeft schema's met de actie `backup`, en iets wat
    doorlopend draait hoort niet in NexusFleet (dat is NexusWatch).
  - *`Restore-NexusBackup` en downloaden*: terugzetten overschrijft de bestanden van één draaiende server; dat is werk
    voor één server in het panel, niet voor de fleet. Kan later, als Tom het wil.
- **Gevolg:** een back-up die NexusFleet start, staat in het panel zoals elke andere, met restore, download en retentie.

### K31 — Retentie: één beleid uit de config, NexusInfra verwijdert (#257, voorstel van Claude Code, door Tom te bevestigen)

- **Vraag:** "controleer de retentie": wie beslist welke back-ups weg mogen, en wie verwijdert ze?
- **Gevonden:** NexusInfra houdt per server een beleid `{ keepLast, keepDays }` (allebei grenzen; de nieuwste back-up
  blijft altijd) en past het zelf toe: na elke back-up, elk uur (`sweepRetention`) en meteen na een
  `PUT .../retention`, dat antwoordt met het aantal verwijderde back-ups (`expired`). Een back-up die de node niet kon
  verwijderen, blijft in de lijst en wordt het volgende uur opnieuw geprobeerd. Een abonnement kan er een plafond
  (`maxBackupsPerServer`) bovenop leggen, maar dat plafond staat niet in `GET /deployments/:id`.
- **Keuze:** de config zegt welk beleid elke server moet hebben (`Backup.KeepLast`, `Backup.KeepDays`; `0` = geen
  grens). `Test-NexusBackupRetention` meldt per server een afwijkend beleid en de back-ups buiten het beleid.
  `Set-NexusBackupRetention` zet het beleid met `PUT` op de servers die niet in orde zijn (`ConfirmImpact High`,
  `ShouldProcess` per server); NexusInfra verwijdert dan zelf. NexusFleet roept nooit `DELETE` op een back-up aan.
  Een server die al in orde is, wordt overgeslagen: een tweede run verandert niets.
- **Bewust nagebootst:** de regel welke back-ups buiten een beleid vallen (`Get-NexusExpiredBackup`, dezelfde regel
  als `expiredBackups` in NexusInfra). Alleen om te melden: hoeveel er met `-WhatIf` zouden verdwijnen, en welke
  NexusInfra nog niet verwijderd heeft. Wat echt verdwijnt, beslist NexusInfra. Verandert de regel daar, dan klopt
  alleen het getal in het rapport niet meer (vergelijk K12, waar zo'n nabootsing verworpen werd omdat ze iets
  tegenhield).
- **Verworpen:**
  - *`Remove-NexusBackup` met een eigen regel* (`DELETE` per back-up): twee plaatsen die back-ups weggooien, en het
    beleid van de server blijft fout, dus na de volgende back-up groeit de stapel weer.
  - *Een beleid weghalen* (alles bewaren) met `Set-NexusBackupRetention`: `0`/`0` betekent "niets ingesteld" en
    geeft `NexusFleet.BackupRetentionNotSet`. Wie alles wil bewaren, doet dat in het panel.
- **Gevolg:** het plafond van een abonnement ziet NexusFleet niet; zo'n server kan minder back-ups hebben dan zijn
  beleid zegt.

### K32 — Back-ups na elkaar, met een eigen time-out (#256, voorstel van Claude Code, door Tom te bevestigen)

- **Vraag:** maakt `Backup-NexusFleet` de back-ups parallel, en welke servers neemt het?
- **Gevonden:** `POST /deployments/:id/backups` antwoordt pas als de node de tar geschreven heeft: bij een grote
  server langer dan `Api.TimeoutSeconds` (30 s). Elke back-up kost schijf-I/O op de node, en de gateway begrenst het
  aantal verzoeken per adres (429).
- **Keuze:**
  - De servers na elkaar, in de runspace van de cmdlet (zoals `Invoke-NexusFleetAction`, K13). Dan kan
    `ShouldProcess` per server vragen, en geeft een mislukte server zijn eigen resultaat terwijl de volgende toch
    doorgaat.
  - Een eigen time-out per back-up: `Backup.TimeoutSeconds` (300 s, het maximum van `Invoke-NexusApi`). Na een
    time-out zegt de fout dat de node de back-up misschien nog afmaakt (`Get-NexusBackup`). Een `POST` wordt nooit
    opnieuw verstuurd (`Invoke-NexusApi`), dus er komt geen dubbele back-up.
  - Zonder invoer: alle **draaiende** servers (`-Node`, `-Name` filteren). Met invoer: precies de servers uit de
    pijplijn; een lege pijplijn is niets, nooit "alles" (`Resolve-NexusServerList`).
- **Verworpen:**
  - *Parallel per node* (`ForEach-Object -Parallel`): sneller bij veel nodes, maar meer werk tegelijk op de
    orchestrator en de gateway, `ShouldProcess` moet dan vooraf, en het levert alleen tijd op, geen functie.
  - *`Invoke-NexusFleetAction -Action backup`*: het bulk-endpoint van NexusInfra kent geen `backup`.
- **Gevolg:** honderd servers betekent honderd back-ups na elkaar. Komt dat in de praktijk voor, dan is parallel per
  node de volgende stap.

## Keuzes voor de beveiligde verbinding (extra, fase 5)

Wat NexusInfra doet, is nagelezen in de NexusInfra-repo (alleen gelezen, niets veranderd):
- De orchestrator roept een agent op met `agentFetch` (`services/orchestrator/src/api.ts`): de gewone `fetch` van Node,
  naar de `AGENT_URL` die de agent in zijn heartbeat meestuurt. `https://` werkt dus, en Node controleert dan het
  certificaat tegen zijn eigen lijst van publieke CA's. Een eigen CA vertrouwen kan alleen met de omgevingsvariabele
  `NODE_EXTRA_CA_CERTS` in de container van de orchestrator; de compose-bestanden van NexusInfra geven die niet door.
- De terminal gaat over een WebSocket naar dezelfde URL (`toWsUrl`: `http` → `ws`, `https` → `wss`).
- `POST /nodes` controleert het schema van `agentUrl` niet; een andere poort in de URL is geen probleem (de proxy-routes
  halen er alleen het IP-adres uit, `addressFromAgentUrl`).
- De agent verbindt met de broker via `amqp.connect(url)` (amqplib, `shared/src/rabbitmq.ts`): `amqps://` werkt, met
  dezelfde controle van het certificaat. De broker van de NexusInfra-bundel (`rabbitmq:3-management-alpine`) heeft
  geen TLS-listener; alleen `5672` wordt gepubliceerd (`BROKER_BIND`), de Management API (`15672`) helemaal niet.

### K33 — Caddy voor de agent, met een allowlist; de agent alleen op `127.0.0.1` (#258, voorstel van Claude Code, door Tom te bevestigen)

**Vraag.** De agent spreekt gewone HTTP op poort 9100, en `/health` is open. Alles anders vraagt het gedeelde
`INTERNAL_API_TOKEN`, maar wie dat token heeft (of raadt), bestuurt elke node. Een poort die Docker publiceert, gaat
langs `ufw` heen (Docker schrijft zijn eigen iptables-regels), dus een firewall op de host sluit 9100 niet af. Hoe laat
NexusFleet alleen de orchestrator bij de agent van een `reach: direct`-host? (Een `reach: outbound`-host publiceert al
niets, K11.)

**Gekozen.**
- Een schakelaar `Agent.Proxy.Enabled`, standaard **uit**: de demo, de tests en bestaande nodes veranderen niet.
- Aan: de agent publiceert zijn poort alleen op `127.0.0.1` (`-p 127.0.0.1:9100:9100`, stap AgentContainer). Een nieuwe
  stap **AgentProxy** (Order 35, tussen de agent en de controle) draait een vastgepinde Caddy-container
  (`Agent.Proxy.Image`) op het netwerk van de host, op `Agent.Proxy.Port` (9101). Zijn Caddyfile laat alleen de adressen
  van `Agent.Proxy.AllowFrom` (het adres van de orchestrator zoals de nodes het zien, of een CIDR-bereik) door naar
  `127.0.0.1:9100`; elke andere verbinding wordt meteen gesloten (`abort`).
- De standaard-`agentUrl` van een host wordt `http://<adres>:9101` zodra de proxy aan staat (`Get-NexusAgentPort`).
  De bestaande stappen doen de rest: AgentContainer ziet dat `AGENT_URL` en de poort niet meer kloppen en maakt de agent
  opnieuw, RegisterNode stuurt de nieuwe `agentUrl`, en AgentReachable (50) bewijst dat NexusInfra de agent via de proxy
  nog bereikt.
- Test/Apply/Rollback/Complete zoals elke stap (K26): Test vergelijkt image, herstartbeleid, hostnetwerk en de
  SHA-256 van de Caddyfile (als label op de container én van het bestand op de host). Apply bewaart een draaiende proxy
  als `<naam>-previous` en zijn Caddyfile als `.previous`; Rollback zet ze terug; Complete ruimt ze op.
- Uit (of een outbound-host) en er draait nog een proxy: de stap haalt hem weg. `Remove-NexusNode` verwijdert hem ook.

**Verworpen.**
- *Regels in de `DOCKER-USER`-keten van iptables*: werkt, maar blijft niet bewaard na een herstart zonder extra pakket
  (`iptables-persistent`), botst met `ufw` en andere regels die al op de host staan, is moeilijk te testen en terug te
  draaien, en geeft geen weg naar TLS.
- *De agent alleen op het LAN-adres van de host publiceren* (`-p 10.0.0.5:9100:9100`): beperkt het netwerk, niet de
  afzender; elke machine op dat netwerk kan er nog bij.
- *Caddy op dezelfde poort 9100*: dan houden de oude agent en de proxy (bij aanzetten) of de proxy en de nieuwe agent
  (bij uitzetten) dezelfde poort vast, en mislukt een van de twee stappen. Een eigen poort maakt aan- en uitzetten in
  beide richtingen mogelijk; de prijs is dat de `agentUrl` verandert, en dat doen de bestaande stappen al.
- *Caddy en de agent op een eigen Docker-netwerk, de agent zonder gepubliceerde poort*: de agent zou van netwerk
  veranderen (hij start zelf containers en praat met `host.docker.internal`), en de poort van Caddy zou weer door Docker
  gepubliceerd zijn, dus opnieuw langs `ufw`. Op het hostnetwerk gelden `ufw` en het echte afzenderadres gewoon.
- *nginx of HAProxy*: kan hetzelfde; Caddy is één statisch programma met een korte, leesbare config, en kan later TLS
  (K34) zonder extra stuk.

**Gevolg.**
- `Agent.Proxy.AllowFrom` is verplicht als de proxy aan staat. NexusFleet raadt het adres niet: de orchestrator gaat
  vaak via NAT naar buiten, en alleen de beheerder weet welk adres de nodes zien.
- Een host met een expliciete `agentUrl` in de inventaris houdt die; zet er dan de poort van de proxy in.
- **Docker vóór versie 28** liet een machine op hetzelfde netwerk soms bij een poort die op `127.0.0.1` gepubliceerd is
  (een pakket naar `127.0.0.1` met het MAC-adres van de host). Daarom de labtest van Tom (#263), met de Docker-versie van
  de VM's erbij.
- Getest met de nep-fleet (aan, een tweede keer, een andere allowlist, weer uit, rollback met de oude proxy terug) en
  met een integratietest in het node-lab (#259): node-lab1 mag node-lab2 niet meer bereiken op 9100, de proxy moet zijn
  verbinding sluiten, en NexusInfra moet de node nog besturen.

### K34 — TLS tussen de orchestrator en de agent-proxy (#262, gebouwd; bouwen bevestigd door Tom op 2026-12-14)

**Vraag.** Met K33 ziet alleen de orchestrator de agent, maar het verkeer (met het `INTERNAL_API_TOKEN` in elke
aanvraag) gaat nog leesbaar over het netwerk. Kan de proxy TLS doen?

**Wat NexusInfra kan** (nagelezen in `services/orchestrator/src/api.ts`, alleen gelezen). `agentFetch` roept de gewone
`fetch` van Node op, zonder eigen dispatcher en zonder `rejectUnauthorized`; in 0.4.0 net zo. `https://` in `AGENT_URL`
werkt dus, maar het certificaat wordt gecontroleerd tegen de publieke CA's van Node. Een zelfondertekend certificaat
wordt geweigerd, en een publiek certificaat (Let's Encrypt) vraagt een domeinnaam per node en een open poort 80 of 443.
Een eigen CA vertrouwt Node alleen via de omgevingsvariabele `NODE_EXTRA_CA_CERTS`, die de bundels niet doorgeven.

**Gebouwd (Tom besliste op 2026-12-14 dat K34 gebouwd wordt, zonder NexusInfra te veranderen).**
- Een schakelaar `Agent.Proxy.Tls.Enabled`, standaard **uit**, en alleen geldig met de proxy aan. De demo, de bestaande
  tests en bestaande nodes veranderen niet.
- NexusFleet maakt één eigen CA in de gebruikersmap (`tls/`), met .NET `CertificateRequest` (geen openssl), op Windows,
  Linux en macOS gelijk. Hoe de sleutel bewaard wordt: K43. Sleuteltype en levensduur: K44.
- Elke node krijgt een eigen certificaat met het adres van zijn agentUrl als SAN. Certificaat en sleutel gaan over stdin
  naar de host, in bestanden met mode 600; Caddy gebruikt ze met `tls <cert> <key>` op `Agent.Proxy.Port`. De
  standaard-agentUrl wordt `https://<adres>:9101` (`Get-NexusAgentScheme`); een `http://`-agentUrl in de inventaris wordt
  geweigerd (`NexusFleet.AgentUrlNotHttps`).
- De stap AgentProxy leest het certificaat op de host terug en controleert het zoals de orchestrator: van deze CA, voor
  dit adres, nog minstens `RenewDays` geldig, en de proxy serveert precies dat certificaat (vingerafdruk als label).
  Een tweede run verandert dus niets; Rollback en Complete zoals K26/K33 (certificaat en sleutel ook als `.previous`).
- De orchestrator vertrouwt de CA via een **`docker-compose.override.yml`** die de beheerder naast het compose-bestand
  van NexusInfra zet: `NODE_EXTRA_CA_CERTS` en het bestand van `Export-NexusFleetCertificate` als read-only volume
  (stap voor stap in `docs/security.md`). Dat werkt met elke uitgebrachte NexusInfra. Let op: staat er in `.env` een
  regel `COMPOSE_FILE` (het installatiescript zet die bij een GPU), dan moet het override-bestand daar bij.
- Het node-lab doet hetzelfde in zijn eigen compose, en een integratietest
  (`tests/public/Install-NexusNode.Tls.Integration.Tests.ps1`) bewijst het op NexusInfra 0.4.0, 0.4.1 en `dev`.

**Een `fleet-support:`-wijziging in NexusInfra** haalt de handmatige override weg. Tom keurde ze goed; ze staat sinds
NexusInfra PR #584 op `dev` (nog niet uitgebracht, niet vanuit deze branch gemaakt): de bundels geven
`NODE_EXTRA_CA_CERTS` door aan de orchestrator en zetten de map `certs/` van de bundel read-only op `/certs`
(`EXTRA_CA_CERTS_DIR` kiest een andere map). Vanaf de volgende release is het dus: het PEM-bestand in `certs/` en
`NODE_EXTRA_CA_CERTS=/certs/nexusfleet-ca.pem` in `.env`. De override blijft de weg voor 0.4.0 en 0.4.1.
De prijs van beide wegen: Node vertrouwt de CA voor elke naam, niet alleen voor de nodes. Daarom verlaat de sleutel de
gebruikersmap nooit (K43).

**Verworpen.**
- *`NODE_TLS_REJECT_UNAUTHORIZED=0`* in de orchestrator: zet de controle van **elk** certificaat uit, ook naar buiten.
- *Caddy's `tls internal`*: een eigen CA per node, die de orchestrator allemaal zou moeten kennen.
- *TLS in de agent zelf*: vraagt een wijziging in de agent van NexusInfra; de proxy doet het zonder.
- *De CA maken met openssl*: niet op elke Windows-pc, en een extern programma met de sleutel op de opdrachtregel of in
  een tijdelijk bestand. .NET heeft alles in PowerShell zelf.

**Gevolg.**
- Zonder de override weigert de orchestrator het certificaat: de stap AgentReachable faalt en de installatie wordt
  teruggedraaid. Daarom staat de override in de handleiding vóór het aanzetten.
- Het certificaat van een verwijderde node blijft geldig tot het verloopt (geen intrekkingslijst): daarom één jaar.

### K35 — Een eigen broker-gebruiker per node, en TLS naar de broker (#260, #261, voorstel van Claude Code, door Tom te bevestigen)

**Vraag.** Elke agent krijgt nu dezelfde broker-gebruiker (`RABBITMQ_USER` uit de `.env`). Wie één node overneemt, heeft
het wachtwoord van alle nodes, en het kan niet voor één node ingetrokken worden. En de verbinding naar de broker is
gewone `amqp://`.

**Een gebruiker per node — niet gebouwd.** De opdracht was: alleen bouwen als de RabbitMQ Management API bereikbaar is
in de opstellingen van `docs/deployment.md`. Dat is ze niet:
- de bundel publiceert `15672` niet (ook niet op `127.0.0.1`), en `docs/deployment.md` van NexusInfra zegt "the
  management UI never";
- NexusFleet op een Windows-pc bereikt dus alleen `5672`; NexusFleet op de NexusInfra-server zelf ook (de API zit alleen
  op het Docker-netwerk van de bundel).

**Voorstel voor later.**
- *Optie A (zonder NexusInfra-wijziging):* `rabbitmqctl` in de broker-container, via de ssh-verbinding naar de control
  plane die K23 al heeft (`ControlPlane.Host`): `docker exec -i nexusinfra-rabbitmq rabbitmqctl add_user node-<naam>`
  leest het wachtwoord van stdin als het niet op de opdrachtregel staat. NexusFleet maakt per node een willekeurig
  wachtwoord, stuurt het alleen over stdin (naar `rabbitmqctl` en naar het env-bestand van de agent), logt het nooit, en
  `Remove-NexusNode` doet `delete_user` (RabbitMQ sluit dan ook de open verbindingen van die gebruiker). Vraagt `sudo`
  of de groep `docker` op de control plane, meer dan het lezen van de `.env`.
- *Optie B:* NexusInfra publiceert de Management API op `127.0.0.1` en NexusFleet gebruikt ze over een ssh-tunnel.
  Vraagt een `fleet-support:`-wijziging, en een tunnel is meer bewegende delen dan A.
- In beide gevallen: welke rechten een agent nodig heeft (`configure`/`write`/`read` op welke exchanges en queues), moet
  eerst in de code van NexusInfra opgezocht worden. Met dezelfde rechten als nu is de winst "intrekbaar per node", niet
  "afgeschermd per node".

**TLS naar de broker — gebouwd, waar het werkt (#260).** `Broker.Tls = $true` laat NexusFleet de broker-URL met `amqps://`
bouwen (de `.env`-lezer, `Set-NexusAgentSecret`, de setup). Dat werkt met een broker die een TLS-listener heeft en een
certificaat dat Node vertrouwt (een publieke CA). De broker van de NexusInfra-bundel heeft er geen: daarvoor is een
`fleet-support:`-wijziging in NexusInfra nodig (een `rabbitmq.conf` met `listeners.ssl`, de certificaten, en `5671`
publiceren). Standaard blijft het `amqp://`.

**Verworpen.**
- *De Management API zelf publiceren* (door NexusFleet): de bundel is van NexusInfra; NexusFleet verandert niets aan de
  control plane buiten wat de beheerder vroeg.
- *Een gebruiker per node met de standaardgebruiker van RabbitMQ (`guest`)*: `guest` mag niet van buiten de broker
  verbinden, en mag nergens gebruikt worden.

**Gekozen (Tom, 2026-12-14): optie A.** Gebouwd achter de schakelaar `Broker.PerNodeUser`: zie K45 en K46.

### K36 — Een echte server in het node-lab, via de API van NexusInfra (#274, voorstel van Claude Code, door Tom te bevestigen)

- **Vraag:** de back-upcmdlets waren alleen getest tegen een nagebootst platform, omdat het node-lab geen servers
  draait. Hoe krijgt het lab één kleine, echte server, zonder iets aan NexusInfra te veranderen?
- **Gevonden** (NexusInfra 0.4.0, 0.4.1 en `dev`, 2026-12-14):
  - `POST /deployments` met `{ name, dockerImage, nodeId, persistPaths }` maakt een server en start hem meteen: de
    orchestrator stuurt de start naar de agent, die het image ophaalt. Status in `GET /deployments/:id`
    (`pending` → `running`, of `failed`/`crashed`), met `events` die zeggen waarom.
  - Een back-up kopieert de eerste blijvende map van de server (`persistPaths`), anders `/data`; een map die niet
    bestaat geeft `404`. De agent leest die map met Docker's archief-API, dus elk draaiend image werkt.
  - Er is geen veld voor een eigen startcommando: het image moet uit zichzelf blijven draaien.
- **Keuze:** een lab-hulpscript `lab/node-lab/New-NexusLabServer.ps1` (geen cmdlet) dat de server `backup-demo` maakt
  met `registry:3`, op digest vastgezet, hetzelfde image als de dienst `registry` van het lab. Het is ongeveer 10 MB,
  blijft draaien zonder instellingen, en bewaart zijn data in `/var/lib/registry`, dat als `persistPaths` meegaat.
  Het script wacht tot `running`, gebruikt een bestaande server met dezelfde naam opnieuw, en `-Remove` verwijdert hem.
  De integratietest verwijdert zijn server achteraf, want een node met een server kan niet verwijderd worden.
- **Verworpen:**
  - *Een cmdlet `New-NexusServer`*: servers maken is het werk van NexusInfra (het panel); NexusFleet start alleen
    acties op bestaande servers (K30). Het hulpscript is labgereedschap, niet de module.
  - *`busybox` of `alpine`*: hun standaardcommando stopt meteen, en NexusInfra kent geen eigen commando: de server
    crasht.
  - *Een egg (Minecraft en dergelijke)*: honderden MB en minuten om te starten, voor een test die alleen een map nodig
    heeft.
  - *De server aanmaken met `docker run` op de host*: NexusInfra kent hem dan niet, dus er is geen back-up mogelijk.
- **`autoRestart: true`** (gevonden in CI, 2026-12-16): een agent die net gestart is, meldt welke containers hij draait.
  Komt die melding na het aanmaken van de server, dan zet NexusInfra een server die nog `pending` is op `stopped`
  ("the node restarted before this server was confirmed started"), behalve als de server vraagt om in leven gehouden te
  worden: dan start NexusInfra hem opnieuw. Het hulpscript vraagt dat dus altijd.
- **Gevolg:** de node haalt `registry:3` de eerste keer van Docker Hub. Dependabot werkt de digest bij in
  `docker-compose.yml`, niet in het script: bij een nieuwe digest daar ook het script aanpassen.

### K37 — De back-ups als extra deel van de demo, naast "Klaar als" (#275, voorstel van Claude Code, door Tom te bevestigen)

- **Vraag:** hoe toont de demo de back-ups, zonder de drie criteria van het MVP te veranderen?
- **Keuze:** een eigen script `lab/demo/Invoke-NexusBackupDemo.ps1`, na `Invoke-NexusDemo.ps1`: drie back-ups
  (`-KeepLast` + 2), de lijst, de controle van het beleid, het beleid zetten, en een tweede run. Elke fase met zijn tijd,
  en vijf controles (gemaakt, opgelijst, afwijking gemeld, oude verwijderd, tweede run verandert niets). Het voegt de
  sectie "Backups (extra)" toe aan dezelfde `summary.md` en schrijft `backup.json`. `Invoke-NexusLabDemo.ps1` maakt
  eerst de server (K36); lukt dat niet, dan wordt dat een controle die niet klopt, met de reden, en blijven de criteria
  zoals ze waren. De CI-job `Demo` faalt ook als een back-upcontrole niet klopt.
- **Verworpen:**
  - *Een vierde criterium*: de criteria komen uit het goedgekeurde voorstel; back-ups zijn een extra.
  - *Het in `Invoke-NexusDemo.ps1` zelf*: dat script zou dan ook een server moeten maken of vinden, en op de lab-VM's
    maakt Tom de server in het panel. Twee scripts zijn elk korter en apart te tonen.
- **Gevolg:** de controles verwachten een server zonder beleid ("keep every backup"). Wie de back-updemo een tweede keer
  wil tonen, zet het beleid in het panel terug of maakt de server opnieuw.

### K43 — De sleutel van de NexusFleet-CA bewaren (#291, voorstel van Claude Code, door Tom te bevestigen)

**Vraag.** De CA van K34 tekent het certificaat van elke node. Wie haar privésleutel heeft, kan zich tegenover de
orchestrator voordoen als elke node. Waar en hoe bewaart NexusFleet die sleutel?

**Opties.** (1) Zoals de andere geheimen (K20): op Windows een DPAPI-bestand, op Linux en macOS SecretManagement met een
kluis · (2) op Windows DPAPI, op Linux en macOS een bestand met mode `600` in een map met mode `700` · (3) een met een
wachtwoord versleuteld PKCS#8-bestand · (4) de sleutel niet bewaren en bij elke run een nieuwe CA.

**Voorstel: optie 2.** De sleutel verlaat de gebruikersmap nooit (`tls/`), en alleen `Save-NexusCaKey` en
`Get-NexusCaKey` weten waar hij staat:
- **Windows:** `tls/nexusfleet-ca.key.clixml`, een `SecureString` met `Export-Clixml`, dus met DPAPI versleuteld: alleen
  hetzelfde Windows-account op dezelfde pc leest hem terug. Hetzelfde mechanisme als de geheimen van K20.
- **Linux en macOS:** `tls/nexusfleet-ca.key` als PEM, eerst leeg aangemaakt met mode `600` (en de map `700`), pas dan
  gevuld: geen moment leesbaar voor anderen. `Get-NexusCaKey` weigert een sleutel die de groep of anderen mogen lezen
  (`NexusFleet.CaKeyUnprotected`), zoals ssh een privésleutel weigert. Zo bewaart NexusFleet ook zijn eigen SSH-sleutel
  (K24), en die geeft al `sudo` op elke node: de CA-sleutel strenger bewaren dan die, wint weinig.

**Verworpen.**
- *Optie 1 op Linux en macOS:* SecretManagement vraagt een kluis en (met SecretStore) een kluiswachtwoord per sessie.
  De CA is nodig bij elke installatie en elke vernieuwing, ook onbewaakt (`Sync-NexusFleet` als geplande taak, de runner
  van K22 in een container). K20 weigerde een bestand voor geheimen die NexusFleet ook als parameter kan krijgen; een
  CA-sleutel kan dat niet, en een bestand met mode 600 is wat elke CA-tool en elke SSH-sleutel doet.
- *Optie 3:* het wachtwoord moet dan ergens bewaard worden: hetzelfde probleem een stap verder (zoals optie b van K20).
- *Optie 4:* elke nieuwe CA moet opnieuw aan de orchestrator gegeven worden; dat kan niet bij elke run.

**Gevolg.** Wie de map `tls/` verliest, maakt een nieuwe CA: een nieuw bestand voor de orchestrator en een nieuw
certificaat voor elke node (de volgende `Install-NexusNode` of `Sync-NexusFleet` doet dat vanzelf). Daarom zegt
`docs/security.md`: maak een back-up van die map, en bewaak hem zoals je SSH-sleutels.

### K44 — Sleuteltype, levensduur en vernieuwing van de certificaten (#292, voorstel van Claude Code, door Tom te bevestigen)

**Keuze.**
- **ECDSA P-256** voor de CA en voor elke node: kleine sleutels en handtekeningen, snel, en aanvaard door Node (de
  orchestrator), Caddy en .NET op elk platform. RSA 2048 kan ook, maar is groter en trager zonder voordeel hier.
- **De CA: 10 jaar**, `CA:true` met padlengte 0 (er kan geen CA onder) en alleen `keyCertSign`/`cRLSign`. De orchestrator
  krijgt de CA één keer; een korte CA zou die handmatige stap vaak terugbrengen.
- **Een nodecertificaat: 365 dagen** (`Agent.Proxy.Tls.ValidDays`), vernieuwd als het nog minder dan **30 dagen**
  (`RenewDays`) geldig is; nooit langer geldig dan de CA. Alleen `serverAuth`, geen CA, met SAN = de host van de
  agentUrl (IP-adres of DNS-naam: dat adres controleert Node). Een verwijderde node houdt zijn certificaat tot het
  verloopt, want er is geen intrekkingslijst: een jaar houdt dat venster kort genoeg zonder dat vernieuwen vaak nodig is.
- **Vernieuwen gebeurt door de gewone stap:** de Test van AgentProxy ziet een certificaat dat bijna verloopt als "niet in
  orde", dus `Sync-NexusFleet` meldt het als drift en herstelt het. Geen aparte cmdlet en geen planner in NexusFleet.
- **Elke Apply maakt een nieuw certificaat met een nieuwe sleutel**, ook als alleen de allowlist veranderde. Eenvoudiger
  uit te leggen dan "het oude hergebruiken als het nog goed is", en de sleutel verlaat de host zo nooit.

**Verworpen.**
- *Het certificaat voor het ssh-adres maken:* in het lab (ssh via `127.0.0.1`) en achter een jump host is dat niet het
  adres dat de orchestrator gebruikt. De agentUrl is dat wel.
- *Een certificaat van 10 jaar:* nooit vernieuwen, maar een gestolen sleutel blijft dan tien jaar bruikbaar.
- *De sleutel op de host laten maken (CSR):* vraagt openssl op de host en een extra rondgang; nu blijft het één stap
  met één ssh-opdracht, en de sleutel komt over stdin zoals de geheimen van de agent (K7).

## Keuzes voor het Portainer-lab (#270)

### K38 — Portainer roept de agent aan op de `agentUrl` van de inventaris (#276, voorstel van Claude Code, door Tom te bevestigen)

**Vraag.** De Portainer-connector registreerde elke environment als `tcp://<adres>:<PortainerAgent.Port>`, met het
adres waarop NexusFleet de host over ssh bereikt. Maar dat is niet altijd het adres waarop de Portainer-server de agent
bereikt: een host achter een port forward of NAT, een host achter een jump host (K25), of in het Portainer-lab een host
die NexusFleet over `127.0.0.1:2241` bereikt en Portainer op `172.29.60.21:9001`. Waar haalt de connector dat adres?

**Gekozen.**
- Het veld `agentUrl` van de inventaris, dat voor NexusInfra al precies dit betekent: "het adres waarop het platform de
  agent bereikt". De stap `RegisterEnvironment` neemt er de host en de poort uit: `tcp://<host>:<poort>`. Het schema
  (`http`/`https`) telt niet, want Portainer praat altijd TLS met een agent.
- `Get-NexusAgentPort` geeft de poort van de agent-sectie van het gekozen platform (`Get-NexusAgentConfig`): voor
  Portainer `PortainerAgent.Port`. Zo is de standaard-`agentUrl` van een host `http://<adres>:9001`, en verandert er voor
  wie geen `agentUrl` invult niets. Voor NexusInfra blijft alles zoals het was (ook de proxy-poort van K33).

**Verworpen.**
- *Een nieuw inventarisveld (`portainerUrl`)*: twee velden die hetzelfde betekenen, en de inventaris zou per platform
  verschillen.
- *Het lab over de adressen van het Docker-netwerk laten werken* (`172.29.60.21:22`): dat kan alleen op Linux, en lost het
  probleem van een echte host achter NAT niet op.

**Gevolg.** In `docs/inventory.md` staat bij `agentUrl` wat het voor Portainer betekent.

*Bijgewerkt 2026-12-23.* Eerst gaf een `agentUrl` zonder poort (`https://host`) poort 443, de poort van het schema. Dat
was een valkuil: het schema zegt voor Portainer niets, dus die 443 klopte nooit. Nu krijgt een `agentUrl` zonder poort
`PortainerAgent.Port` (9001). Een poort die er staat, telt altijd, ook `:443`. `[uri]` ziet het verschil tussen
`https://host` en `https://host:443` niet (beide 443), dus de stap leest de tekst zelf: staat er na de host een
dubbele punt met cijfers?

### K40 — Een zelfondertekend certificaat alleen met een uitdrukkelijke schakelaar (#278, voorstel van Claude Code, door Tom te bevestigen)

**Vraag.** Een nieuwe Portainer luistert op `https://...:9443` met een certificaat dat hij zelf maakt. `Invoke-NexusApi`
controleert certificaten, dus NexusFleet weigerde zo'n Portainer. Mag NexusFleet die controle overslaan, en hoe?

**Gekozen.**
- Een configsleutel `Api.SkipCertificateCheck`, standaard `$false`. Alleen als iemand hem zelf op `$true` zet, geeft
  `Invoke-NexusApi` `-SkipCertificateCheck` door aan `Invoke-RestMethod`.
- De sessie onthoudt de keuze (`Get-NexusApiParameter` geeft ze door), zodat elke cmdlet en elke stap hetzelfde doet.
- `Connect-NexusFleet` waarschuwt één keer per sessie, zoals bij `http://` (K5): zonder controle kan NexusFleet de
  server niet onderscheiden van een andere die zich voordoet als hem, en die zou de API-sleutel krijgen.
- Het lab bewijst het: de Portainer-test verbindt ook met Portainers eigen `https://127.0.0.1:29443/api`, eerst zonder
  de sleutel (geweigerd), dan met (verbonden).

**Verworpen.**
- *Een vastgepind certificaat (de vingerafdruk in de config)*: veiliger, maar `Invoke-RestMethod` heeft geen
  parameter om een certificaat zelf te controleren. Dan moet NexusFleet een eigen `HttpClient` met een callback bouwen,
  naast `Invoke-RestMethod`: veel meer code die Tom moet kunnen uitleggen, voor één geval.
- *Een eigen CA laten vertrouwen*: dat is een instelling van de computer (de certificaatopslag), niet van NexusFleet;
  dat kan nu al zonder enige wijziging, en `docs/security.md` raadt het aan.
- *Overslaan voor elk adres op het lokale netwerk*: dan beslist NexusFleet over de veiligheid in plaats van de
  gebruiker.

**Gevolg.** Een parameter `-SkipCertificateCheck` op `Connect-NexusFleet` is er bewust niet: een schakelaar in de
config is een keuze die je één keer maakt en ziet staan, geen vlag die je uit gewoonte meegeeft.

### K39 — `Update-NexusNode` voor Portainer: na elkaar, zonder onderhoudsmodus (#289, voorstel van Claude Code, door Tom te bevestigen)

**Vraag.** `Update-NexusNode` was alleen voor NexusInfra (K29: "Portainer heeft geen onderhoudsmodus"). Maar een
nieuwe versie van de Portainer-agent uitrollen is net zo goed werk voor een vloot: kan het rollend, host na host?

**Gekozen.**
- Ja. Het rollende deel (één host na de andere, stoppen bij de eerste fout, `-WhatIf`, `-Servers Stop`) hangt niet af
  van het platform. Alleen het "draineren" doet dat.
- Een nieuwe, optionele platform-operatie `SetMaintenance` (`Id`, `Maintenance`). NexusInfra's is de bekende
  `PATCH /nodes/<id>/maintenance`. `Invoke-NexusHostMaintenance` zoekt de node met `GetNodes` (zoals verwijderen al
  deed) en draineert alleen als de connector `SetMaintenance` heeft.
- Voor Portainer is een upgrade dus: (met `-Servers Stop` de containers stoppen,) `Install-NexusNode -Force` met
  `PortainerAgent.Image`, de environment moet weer "up" zijn, (de containers weer starten). De andere containers op de
  host blijven draaien terwijl de agent opnieuw gemaakt wordt: de agent beheert ze alleen.
- `NexusFleet.MaintenanceUnsupported` blijft voor een connector die zijn nodes niet kan opsommen (`GetNodes`).

**Verworpen.**
- *Een `if ($config.Platform -eq 'Portainer')` in `Update-NexusNode`*: precies wat K15 vermijdt.
- *Portainer laten weigeren, zoals eerst*: dan moet een Portainer-gebruiker zelf een lus rond
  `Install-NexusNode -Force -ThrottleLimit 1` schrijven, en mist hij het stoppen bij de eerste fout.

**Gevolg.** Voor NexusInfra verandert er niets (dezelfde verzoeken, dezelfde tests). De lijst met platform-operaties in
`docs/connectors.md` krijgt `SetMaintenance`.

### K45 — Een broker-gebruiker per node met `rabbitmqctl` over ssh (#261, optie A van K35, gekozen en bevestigd door Tom op 2026-12-14)

**Wat gebouwd is.** Met `Broker.PerNodeUser = $true` krijgt elke node een eigen RabbitMQ-gebruiker `nexusfleet-<node>`.
Standaard staat de schakelaar uit: dan verandert er niets (de demo en de bestaande tests blijven hetzelfde).
- *Waar:* NexusFleet logt met de instellingen van `ControlPlane` (Host, User, Port, KeyFile, dezelfde als voor de
  `.env` van K23) in op de control plane en draait `docker exec <Broker.ContainerName> rabbitmqctl ...`. Eerst als die
  gebruiker zelf (groep `docker`), anders met `sudo -n docker`. Alles loopt door één functie,
  `Invoke-NexusBrokerCommand`, met een `Fix:` per fout (ssh, docker, container, rabbitmqctl).
- *Het wachtwoord:* per node willekeurig (48 hex-tekens), alleen over stdin naar het env-bestand van de agent (mode
  600). De broker krijgt alleen de gezouten hash die RabbitMQ zelf bewaart (`rabbit_password_hashing_sha256`: 4 bytes
  zout + SHA-256(zout + wachtwoord), Base64), gemaakt door NexusFleet (`ConvertTo-NexusBrokerPasswordHash`, getest tegen
  het voorbeeld uit de RabbitMQ-documentatie) en gegeven met `rabbitmqctl import_definitions`. Het wachtwoord komt dus
  nooit op de control plane. *Eerst gebouwd en verworpen:* `rabbitmqctl add_user` met het wachtwoord op stdin. In de
  broker van het node-lab wachtte `add_user` tot de time-out (exit 124), ook met de regel in de container zelf
  doorgegeven. NexusFleet bewaart niets: de broker is de bron van waarheid.
- *De rechten:* zo smal als de agent toelaat (opgezocht in NexusInfra `shared/src/rabbitmq.ts` en
  `services/node-agent/src/index.ts`): configure en write op de eigen queue `nexusinfra.node-agent.<node>` en op de
  gedeelde `finvault.events`, `finvault.events.dlx` en `finvault.events.dlq`; read op de eigen queue en de twee
  exchanges. Elke naam is verankerd (`^...$`), zodat `node1` niet ook `node10` dekt (`Get-NexusBrokerPermission`).
- *Een eigen stap* `BrokerUser` (Order 26, net voor AgentContainer op 30; 25 is van Portainer). De Test vraagt de broker
  (`list_users`, `list_user_permissions`, als JSON) en leest op de host welke gebruiker in het env-bestand van de agent
  staat. In orde = de gebruiker bestaat, heeft precies de juiste rechten, en de agent gebruikt hem. Apply maakt de
  gebruiker (of geeft een bestaande gebruiker waar de agent geen wachtwoord voor heeft een nieuw wachtwoord) en zet de
  rechten; dan weet AgentContainer via `State.BrokerUrlChanging` dat de agent opnieuw moet starten met de nieuwe URL
  (`State.BrokerUrl`). Rollback verwijdert alleen een gebruiker die deze run maakte.
- *Intrekken:* `Remove-NexusNode` verwijdert de gebruiker na het afmelden van de node en vóór de agent (een nieuwe
  platform-operatie `RemoveNodeAccess`; ook met `-IgnoreUnreachableHost`). RabbitMQ sluit dan meteen de verbindingen
  van die gebruiker; het oude wachtwoord wordt geweigerd. Het resultaat heeft een kolom `BrokerUser`.
- *Preflight:* `Test-NexusHost` heeft dan een check `BrokerUsers` met een `Fix:` als de control plane niet bereikbaar
  is of de gebruiker daar geen docker mag gebruiken.

**Waarom een eigen stap en niet in AgentContainer.** AgentContainer is al de langste stap; een eigen stap heeft een eigen
Test, een eigen regel in het plan ("de broker heeft geen gebruiker ...") en een eigen rollback, en is uit te leggen zonder
de agent erbij. De prijs: twee stappen moeten via `State` samenwerken (`BrokerUrl`, `BrokerUrlChanging`).

**Waarom de agent niet opnieuw start als alleen de rechten verkeerd zijn.** Rechten gelden op de broker, niet in de
agent: `set_permissions` is genoeg. De agent herstart alleen als hij een nieuwe URL krijgt.

**Verworpen.**
- *Het wachtwoord lokaal bewaren* (SecretManagement): een tweede kopie die kan verlopen of uit de pas lopen; de broker en
  het env-bestand op de node zijn genoeg om idempotent te zijn.
- *`-Force` laat het wachtwoord draaien:* `Update-NexusNode` gebruikt `-Force` voor elk onderhoud; elke onderhoudsbeurt
  zou dan een nieuw wachtwoord geven, wat niemand vroeg. Een nieuw wachtwoord = `Remove-NexusNode` en opnieuw installeren.
- *Het wachtwoord van een bestaande gebruiker terugzetten bij een rollback:* niet nodig. Een nieuw wachtwoord komt er
  alleen als de agent vóór de run die gebruiker niet gebruikte, dus er werkt niets minder na de rollback.
- *De Management API (optie B):* vraagt een `fleet-support:`-wijziging en een tunnel.

**Wat het niet oplost (eerlijk).**
- De agent declareert de gedeelde exchanges zelf, dus houdt configure-rechten daarop: een overgenomen node zou
  `finvault.events` kunnen verwijderen (NexusInfra #603). Wel: hij is alleen in te trekken, en hij kan de queue van een
  andere node niet lezen of verwijderen. Dezelfde regels staan in NexusInfra `docs/security.md` (#605).
- *Opdrachten worden naar alle nodes gestuurd:* elke queue is gebonden aan `infra.server.*`, en de agent gooit de
  opdrachten voor andere nodes weg op `nodeId` (NexusInfra #604). Een node *ziet* dus nog elke opdracht.
- De routing keys zijn niet beperkt (RabbitMQ topic permissions): een node kan nog een heartbeat sturen in naam van een
  andere node. NexusInfra #605 beschrijft de topic-regels, maar ze zijn nog niet op een echte broker getest: een
  volgende stap (#298).
- **Het gedeelde `INTERNAL_API_TOKEN` blijft.** Wie één node overneemt, kan met dat token nog elke andere agent
  aanroepen; `Remove-NexusNode` trekt het niet in. NexusInfra #602 (op 2026-12-17 in NexusInfra `dev`, nog niet
  uitgebracht) geeft een token per node (`POST /nodes/:id/agent-token`, `AGENT_TOKEN`); NexusFleet gebruikt het nog niet
  (#299).
- De gebruiker op de control plane moet docker mogen gebruiken: dat is in de praktijk root daar, meer dan K23 (alleen de
  `.env` lezen) vroeg.
- Elke host vraagt de broker apart (preflight en Test, parallel): bij veel hosts tegelijk kan `MaxStartups` van sshd op
  de control plane verbindingen weigeren (standaard vanaf 10 tegelijk). `-ThrottleLimit` lager zetten helpt.

### K46 — Een stap met een schakelaar, en een control plane in het node-lab (#261, voorstel van Claude Code, door Tom te bevestigen)

**Vraag.** De stap `BrokerUser` hoort alleen te draaien als `Broker.PerNodeUser` aan staat, zonder dat het plan of het
resultaat van een gewone installatie verandert. En CI moet het echt bewijzen, met een broker die NexusFleet over ssh
bereikt.

**Voorstel.**
- `Register-NexusStep -Switch 'Broker.PerNodeUser'`: een stap met een schakelaar. `Get-NexusStep -Config` laat hem weg
  als die waarde niet `$true` is; zonder `-Config` (een lijst van alle stappen) staat hij er wel in. Zo is een run met de
  schakelaar uit precies de run zonder die stap: dezelfde stappen, dezelfde uitkomsten, dezelfde vraag bij `-WhatIf`.
  Verworpen: de Test laten zeggen "in orde" als de schakelaar uit staat; dan staat `BrokerUser AlreadyDone` in elk
  resultaat en veranderen alle bestaande verwachtingen, voor een stap die niets doet.
- Het node-lab krijgt een container `control-plane` (172.29.50.20, ssh `127.0.0.1:2230`, gebruiker `fleet`) met sshd, de
  Docker-client en de Docker-socket van de machine. `sudo -n docker exec nexusfleet-node-lab-rabbitmq rabbitmqctl ...`
  daar bereikt de broker van het lab zoals op een NexusInfra-server. De broker krijgt daarvoor een vaste naam
  (`container_name`). Een socket in een container is root op de machine: alleen in het lab. De lab-config zet
  `ControlPlane` en `Broker.ContainerName`; `PerNodeUser` blijft uit, de integratietest zet hem aan.

### K47 — Een menu in de terminal zonder bibliotheek (#312, gevraagd en bevestigd door Tom op 2026-12-25)

**Vraag.** Tom wil NexusFleet als TUI. Het verbeterplan koos op 2026-12-05 nog voor "geen volledig scherm en geen externe
bibliotheek" bij de begeleide setup. Met wat teken je dan een menu, en wat kan het?

**Voorstel.**
- `Show-NexusFleet`, bovenop de bestaande cmdlets en zonder eigen logica. De cmdlets blijven het pad voor scripts.
- Eigen tekenwerk in `src/tui/`: negen kleine functies, waarvan vier de terminal zelf aanraken. Het eerste deel van de keuze
  van 2026-12-05 (geen volledig scherm) vervalt dus; het tweede (geen bibliotheek) blijft.
- Elke wijziging toont eerst haar plan, met "no" als standaard, en elke actie toont het commando dat hetzelfde doet.
- `Read-NexusAnswer -Choice` gebruikt hetzelfde menu, dus de wizard ook. Zonder terminal blijft de vraag gewone tekst.
- Niets ververst vanzelf: monitoring hoort bij NexusWatch.

**Verworpen.**
- *Terminal.Gui of PwshSpectreConsole*: mooier (vensters, muis), maar een extra module of DLL om te installeren, terwijl Tom
  één alles-in-één module wil, en code die hij niet zelf kan uitleggen.
- *`Out-ConsoleGridView`*: een extra module, en het kan alleen kiezen, geen acties tonen.
- *`$Host.UI.PromptForChoice`*: geen pijltjes, geen lijst met status.

**Live voortgang (#314, zelfde dag).** Elke machine noteert in de run-context met welke stap ze bezig is
(`Write-NexusProgress`, een `ConcurrentDictionary`); alleen de hoofdrunspace tekent. Daarvoor draait
`ForEach-Object -Parallel` in een terminal als job (`-AsJob`), want anders wacht de hoofdrunspace zelf op de machines.
Zonder terminal blijft de oude weg. De balk telt afgewerkte stappen en schat niets. Verworpen: `Write-Progress` per
machine vanuit de runspaces (komt niet betrouwbaar in de hoofdsessie, zie `docs/uitleg/logging.md`), en een balk die op tijd
gokt (dat is geen echte voortgang).

**Gevolg.** "Add machines" is de begeleide setup en die is voor NexusInfra gemaakt; "Add from a file" werkt op elk platform.
Geen muis en geen zoekveld; typen springt wel naar een naam.

### K48 — Een label zegt van wie een container is (#322, voorstel van Claude Code, door Tom te bevestigen)

**Vraag.** Hoe weet een rollback welke container hij mag verwijderen? De naam zegt het niet: faalt een installatie vóór
`docker rename`, dan heeft de oude, werkende agent nog de gewone naam.

**Keuze.** Elke installatie krijgt per host een eigen nummer (`State.InstallId`). Elke container die ze start, krijgt dat als
label `nexusfleet.install`. De rollback verwijdert alleen een container met dat nummer. De drie stappen die een container
vervangen, delen dit stuk (`Get-NexusContainerUndoScript`).

**Verworpen.**
- *Onthouden of er vooraf een container was.* Dan weet je nog niet of hij al hernoemd was toen het misging.
- *In het script zelf opruimen met `trap`.* Dat werkt niet als een latere stap faalt, en een rollback moet daar ook werken.

**Gevolg.** Containers van vóór deze versie hebben geen label. Dat is goed: de rollback raakt ze dan niet aan. `Test` kijkt
niet naar het label, dus een bestaande installatie blijft "in orde".

### K49 — Servers verplaatsen tijdens rolling onderhoud (#188, bouwen gevraagd door Tom op 2026-12-30; de details zijn een voorstel van Claude Code, door Tom te bevestigen)

**Vraag.** Het voorstel noemt "servers verplaatsen" bij rolling onderhoud. NexusInfra verplaatst alleen een gestopte server,
en kopieert op de achtergrond. In welke volgorde doe je dat, naar welke node, en wat als het niet lukt?

**Keuze.**
- `Update-NexusNode -Servers Move`. Eén server tegelijk: stoppen, verplaatsen, meteen starten op de nieuwe node. Zo ligt een
  server alleen plat terwijl zijn eigen data gekopieerd wordt.
- De gezonde node met de minste servers eerst. Weigert die (een bezette poort bijvoorbeeld), dan de volgende.
- Lukt het nergens, dan start de server weer op zijn eigen node en stopt de run. NexusInfra kopieert eerst en verandert dan
  pas waar de server woont, dus op de oude node is er dan niets veranderd.
- Na een time-out start NexusFleet niets en probeert het geen andere node: NexusInfra kan nog bezig zijn.

**Verworpen.**
- *De servers achteraf terugzetten.* Dat kopieert alle data twee keer en legt elke server twee keer plat.
- *Eerst alles stoppen, dan alles verplaatsen.* Dan ligt de eerste server plat tot de laatste klaar is.
- *Een server die niet kan verplaatsen gewoon stoppen.* Wie `Move` kiest, wil net niet dat een server plat ligt.

**Gevolg.** Bij een run over de hele vloot kan een server meer dan één keer verhuizen. "Zonder downtime" klopt niet helemaal:
er is een korte onderbreking per server. Met `Keep` (de standaard) is er geen.

### K50 — Een eigen token per node (#299, bouwen gevraagd door Tom op 2026-12-30; de details zijn een voorstel van Claude Code, door Tom te bevestigen)

**Vraag.** Alle agents aanvaardden hetzelfde `INTERNAL_API_TOKEN`. NexusInfra kan op `dev` een token per node maken (#602).
Hoe gebruikt NexusFleet dat, en wat met een NexusInfra die het nog niet kan?

**Keuze.**
- Een eigen stap `AgentToken` (27), vlak vóór `AgentContainer`. `GET /nodes` zegt of NexusInfra het kent; zo niet, dan is de
  stap "al in orde" en blijft alles zoals het was.
- Standaard aan (`Agent.PerNodeToken`), want het kost de gebruiker niets.
- Het eigen token komt op de plaats van het gedeelde, onder beide namen. Het gedeelde token komt dus niet meer op de node, en
  een ouder agent-image werkt ook.
- Een token dat werkt blijft, ook met `-Force`. Een token waarmee NexusInfra de agent niet kan aanroepen, wordt met `-Force` vervangen.

**Verworpen.**
- *Zonder `SECRETS_KEY` stil terugvallen op het gedeelde token.* Dan denkt de gebruiker dat hij veiliger is dan hij is.
- *Het gedeelde token ernaast laten staan.* De agent gebruikt het niet meer, maar wie de node overneemt, kan het lezen.
- *Een schakelaar op de stap (`-Switch`), zoals K46.* Uitzetten moet ook iets doen: het token bij NexusInfra laten vergeten.

**Gevolg.** Tussen het nieuwe token en de herstarte agent kan NexusInfra die ene node heel even niet aansturen. De servers erop
draaien door. In elk installatieresultaat staat één stap meer.

### K51 — Een node mag op de broker alleen zijn eigen queue en adressen gebruiken (#298, bouwen gevraagd door Tom op 2026-12-30; de details zijn een voorstel van Claude Code, door Tom te bevestigen)

**Vraag.** Met K45 kreeg elke node een eigen broker-gebruiker, maar met te brede rechten: hij zag alle opdrachten, kon in
naam van een andere node sturen, en kon de gedeelde exchange verwijderen. Hoe maken we dat dicht?

**Keuze.**
- NexusInfra zet de naam van de node in elke routing key (#603, #604, op `dev`). NexusFleet geeft daarna per node alleen
  rechten op zijn eigen queue en op keys die op zijn naam eindigen (topic permissions).
- NexusFleet vraagt aan `GET /config` of NexusInfra het kan (`node-routing`). Zo niet, dan blijven de rechten van K45.
- Bij een mislukte installatie krijgt een bestaande gebruiker zijn oude rechten terug, anders kan de vorige agent niet meer verbinden.
- De oude queue verdwijnt pas als de hele installatie gelukt is.

**Verworpen.**
- *Een aparte virtual host per node.* Dan moet NexusInfra met elke vhost apart verbinden: veel meer werk aan zijn kant.
- *Naar het versienummer kijken.* Een eigen build of een tussenversie heeft een ander nummer, maar zegt wel wat hij kan.
- *Een schakelaar ervoor.* Wie `Broker.PerNodeUser` aanzet, wil net dat een node zo weinig mogelijk mag.

**Gevolg.** Na een upgrade van NexusInfra moet `Install-NexusNode` één keer opnieuw lopen; de agent herstart dan. De servers
draaien door. Met NexusInfra 0.4 blijven de drie gaten open.

### K52 — Waarschuwen en aanbieden in plaats van stil laten (#338, goedgekeurd door Tom op 2026-12-30; de details zijn een voorstel van Claude Code, door Tom te bevestigen)

**Vraag.** Caddy en TLS stonden uit, en alleen wie `docs/security.md` las, wist dat. Waarom niet gewoon altijd aan?

**Waarom het niet vanzelf kan.** Caddy moet weten vanaf welk adres NexusInfra komt; met een fout adres is de node
onbereikbaar. Voor TLS moet er een bestand op de NexusInfra-server staan en moet de orchestrator herstarten.

**Keuze.**
- `Install-NexusNode` waarschuwt als de poort open staat of het verkeer leesbaar is, één keer per run, met een `Fix:`.
- De begeleide setup biedt Caddy en TLS aan met "yes" als standaard. Ze stelt het adres voor, schrijft de bestanden en
  toont de opdrachten. De stap AgentReachable bewijst daarna of het klopt.
- De setup stelt `outbound` voor als het panel op `https` staat: geen open poort, en al versleuteld.

**Verworpen.**
- *De installatie weigeren zonder bescherming.* Dan werkt een lab of een eerste test niet meer zonder extra werk.
- *Zelf de bestanden op de server zetten en de orchestrator herstarten.* NexusFleet zou dan een draaiend panel veranderen
  zonder dat de beheerder het ziet. Dat past niet bij "vraag het eerst".
- *De waarschuwing bij elke host apart.* Bij 100 machines lees je ze dan niet meer.

**Gevolg.** Een keuze in de setup geldt voor alle directe nodes. Bestaande nodes volgen met `Sync-NexusFleet`.

### K53 — TLS naar de broker met de eigen CA, zonder NexusInfra te wijzigen (#340, bouwen gevraagd door Tom op 2026-12-30; de details zijn een voorstel van Claude Code, door Tom te bevestigen)

**Vraag.** `Broker.Tls` bestond (K35), maar niemand kon het gebruiken: de broker van NexusInfra heeft geen TLS, en de agent
vertrouwt alleen publieke certificaten. Hoe krijgen we die verbinding echt versleuteld?

**Keuze.**
- NexusFleet maakt met zijn eigen CA een certificaat voor de broker en schrijft de bestanden voor de server
  (`Export-NexusFleetCertificate -ServerFolder`): een `docker-compose.override.yml`, de instellingen en het certificaat.
- De agent krijgt het publieke certificaat van de CA mee en vertrouwt daardoor de broker. Een bestaande agent verhuist bij
  de volgende installatie vanzelf.
- De gewone poort blijft open tot alle nodes verhuisd zijn. Daarna sluit de beheerder ze met `BROKER_BIND=127.0.0.1`.

**Verworpen.**
- *Een wijziging in NexusInfra.* Was goedgekeurd, maar niet nodig: Compose leest een override vanzelf. Zo werkt het ook met
  de versies die al uit zijn (0.4.0 en 0.4.1).
- *Een certificaat van Let's Encrypt.* Dat vraagt een publieke naam en poort 80; veel servers staan op een thuisnetwerk.
- *Certificaten voor de agents zelf (mTLS).* Elke node heeft al een eigen gebruiker en wachtwoord (K45).
- *Het certificaat automatisch vernieuwen.* NexusFleet beheert de NexusInfra-server niet. Daarom is het vijf jaar geldig.

**Gevolg.** De sleutel van de broker staat leesbaar (`644`) in een map die alleen de beheerder kan openen (`700`), omdat de
broker in de container een andere gebruiker is. Na vijf jaar, of bij een nieuw adres, moeten de bestanden opnieuw gemaakt worden.

### K54 — Elke node is beschermd zonder instelling (#342, beslist door Tom op 2026-12-30: "Security is een must"; de details zijn een voorstel van Claude Code, door Tom te bevestigen)

**Vraag.** K52 waarschuwde en bood het aan. Tom wil meer: een token mag niet onversleuteld rondgaan, en Caddy moet gewoon juist
ingesteld worden. Hoe kan dat vanzelf?

**Keuze.**
- Caddy staat standaard aan. NexusFleet leidt het adres af van wat het al weet (`ControlPlane.Host`, `Broker.Host`), en de stap
  AgentReachable bewijst dat het klopt. Zo niet, dan draait alles terug en noemt de fout het adres dat geweigerd werd.
- TLS staat op `'Auto'`: aan zodra NexusInfra het CA-certificaat van een node via zijn API aanneemt (NexusInfra #608, op `dev`).
- NexusInfra vertrouwt die CA alleen voor die ene node.
- Een inventaris met poort 9100 blijft werken; bestaande nodes verhuizen bij de volgende installatie of `Sync-NexusFleet`.

**Verworpen.**
- *Een installatie weigeren als TLS niet kan.* Dan werkt NexusFleet niet meer met de versies van NexusInfra die al uit zijn.
  Daar blijft het een waarschuwing, en biedt de setup de stap op de server aan.
- *Het geweigerde adres zelf toelaten.* Dat kan een aanvaller zijn.
- *Een lijst van vertrouwde CA's voor heel NexusInfra.* Per node is strenger, en twee computers met NexusFleet zitten elkaar niet in de weg.

**Gevolg.** Een firewall moet poort 9101 doorlaten in plaats van 9100. Met NexusInfra 0.4 is het verkeer naar de agent pas
versleuteld na de stap op de server. De broker heeft altijd die stap nodig (K53).

### K55 — NexusFleet doet de stap op de NexusInfra-server zelf (#344, beslist door Tom op 2026-12-31; de details zijn een voorstel van Claude Code, door Tom te bevestigen)

**Vraag.** TLS naar de broker vroeg twee opdrachten op de server. NexusFleet bereikt die server vaak al via ssh. Kan het dat
zelf doen, zonder iets van de beheerder kapot te maken?

**Keuze.**
- Alleen in de setup, alleen na een "yes", en alleen als `ControlPlane` ingevuld is. Anders blijven de twee opdrachten.
- Eerst controleren, dan pas veranderen. Een override van iemand anders of een onverwachte map is een reden om te stoppen.
- Lukt het niet, dan zet hetzelfde script de oude bestanden terug en start het de twee services zoals ze waren.

**Verworpen.**
- *Het vanzelf doen bij `Install-NexusNode`.* Het paneel is even weg; dat mag geen verrassing zijn.
- *Een bestaande override aanvullen.* YAML van iemand anders bewerken kan fout gaan.
- *Een eigen cmdlet.* De setup is de enige plek waar dit nodig is; `Export-NexusFleetCertificate -ServerFolder` bestaat al.

**Gevolg.** De gebruiker op de server moet docker mogen gebruiken, of sudo zonder wachtwoord. De firewall blijft voor de beheerder.
