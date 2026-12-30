# Leerlogboek

> **Tijdelijk concept, geschreven door Claude Code op vraag van Tom (punten 1-9 op 2 november 2026, punten 10-26 op
> 30 december 2026).**
> Hieronder staan alleen de **feiten** van de bevindingen tot nu toe, als ruwe notities. Tom kiest het format,
> verwoordt alles zelf en verwijdert deze melding daarna. Wat Tom verwachtte, probeerde en leerde, vult hij
> zelf in: die kopjes staan bij elke bevinding klaar. Bij punten 24-26 staan ook letterlijke uitspraken van Tom
> uit de chats, als geheugensteun.

---

## 1. PSScriptAnalyzer faalt soms zelf (2 november 2026)

### Feiten

- **Wat er gebeurde:** bij het nakijken van unit 3 draaide Tom in één `pwsh`-sessie eerst
  `Import-Module Pester`, dan `Invoke-ScriptAnalyzer ... -Settings ./PSScriptAnalyzerSettings.psd1`, en dan
  `Invoke-Pester`. De analyzer gaf `Object reference not set to an instance of an object.`, terwijl de code in
  orde was. De tests slaagden gewoon.
- **Eerder gezien:** dezelfde dag gaf de analyzer ook één keer `The term 'Get-Command' is not recognized`.
- **Metingen ronde 1** (telkens een nieuw `pwsh`-proces per run, PSScriptAnalyzer op de hele repository):

  | Poging | Mislukte runs |
  |---|---|
  | 1.25.0, alle regels | ongeveer 1 op 10 |
  | 1.24.0 (de oplossing uit het upstream-issue) | 10 op 40 |
  | Bestand per bestand analyseren | 8 op 30 |
  | Tot drie keer opnieuw proberen | 1 op 40, ook na drie pogingen |
  | 1.25.0 zonder `PSUseCorrectCasing` | 0 op 105 |

- **Ronde 2:** na experiment E3 kwam de fout terug (3 op 30). De stack trace wees naar een andere regel,
  `PSReservedCmdletChar`, die `Export-ModuleMember` opzocht in de demomodule. De echte oorzaak is dus de gedeelde
  commando-opzoeking in PSScriptAnalyzer, niet één regel.
- **Oorzaak:** een bekende, nog open bug
  ([PowerShell/PSScriptAnalyzer#2205](https://github.com/PowerShell/PSScriptAnalyzer/issues/2205)): een *race
  condition* (twee dingen die tegelijk lopen en elkaar soms in de weg zitten).
- **Oplossing:** `PSUseCorrectCasing` uit; geen `Export-ModuleMember` in de repo; lint altijd via
  `tools/Invoke-NexusLint.ps1`, dat alleen de interne fouten van de analyzer (`RULE_ERROR`) opnieuw probeert.
- **Waar het vastligt:** issues #11 en #12, `docs/ontwerpkeuzes.md` (K2), `docs/uitleg/kwaliteitscontrole.md`.

### Verwachting
_In te vullen door Tom._

### Wat ik probeerde
_In te vullen door Tom._

### Wat ik leerde
_In te vullen door Tom._

---

## 2. Een commando voor bash werkt niet zomaar in PowerShell (2 november 2026)

### Feiten

- **Wat er gebeurde:** Tom plakte `pwsh -NoProfile -Command "... ForEach-Object { Get-Content $_.FullName ... }"`
  in zijn PowerShell-venster. Elke oproep faalde met `Cannot find path '...\.FullName'`.
- **Oorzaak:** het commando was geschreven voor bash. In PowerShell vult de *buitenste* shell `$_` tussen
  dubbele aanhalingstekens al in voordat de binnenste `pwsh` start. `$_` was daar leeg, dus er bleef `.FullName`
  over.
- **Oplossing:** in een PowerShell-prompt het commando rechtstreeks uitvoeren, zonder `pwsh -Command "..."`.

### Verwachting
_In te vullen door Tom._

### Wat ik probeerde
_In te vullen door Tom._

### Wat ik leerde
_In te vullen door Tom._

---

## 3. Drie Pester-versies op één machine (2 november 2026)

### Feiten

- Windows levert zelf Pester **3.4.0** mee.
- `Install-Module Pester -MinimumVersion 5.0` installeerde Pester **6.2.0**, de nieuwste versie, niet 5.
- Pester 5.7.1 is er apart naast gezet; laden met `Import-Module Pester -MinimumVersion 5.0 -MaximumVersion 5.99`.
- **Botsing:** als PSScriptAnalyzer de testbestanden analyseert, laadt hij de assembly (de DLL) van de nieuwste
  Pester (6). Daarna kan Pester 5 in hetzelfde proces niet meer laden ("Assembly with same name is already
  loaded"). Oplossing: eerst Pester 5 importeren, of lint en tests in aparte processen (de CI doet dat).
- **Waar het vastligt:** `docs/ontwerpkeuzes.md` (K1, K3), CLAUDE.md sectie 4.

### Verwachting
_In te vullen door Tom._

### Wat ik probeerde
_In te vullen door Tom._

### Wat ik leerde
_In te vullen door Tom._

---

## 4. Pester-mocks en scopes (2 november 2026)

### Feiten

- **Mocks en `-Parallel` (experiment E3):** een mock werkt als je de functie rechtstreeks aanroept (1 keer
  geteld) en in een gewone lus (2 keer), maar **niet** in `ForEach-Object -Parallel` (0 keer: daar draait de
  echte functie). Elke runspace is een nieuwe, lege omgeving die de module opnieuw inlaadt.
- **Mocks en `$script:`:** bij de tests van het lintscript faalden er drie. Een mock-body draait op het moment dat
  het *lintscript* het gemockte commando aanroept; dat scriptbestand heeft een eigen script scope. `$script:x` in
  de mock verwees dus naar het lintscript, niet naar de test. Een klein experiment toonde dat de mock wel gewone
  variabelen uit `BeforeAll`/`It` ziet. Een teller moet in een hashtable (`$state.Attempt++`).
- **Waar het vastligt:** `lab/E3-mocks-parallel/`, `docs/ontwerpkeuzes.md` (E3),
  `docs/uitleg/kwaliteitscontrole.md`, `docs/uitleg/parallel-uitvoering.md`.

### Verwachting
_In te vullen door Tom._

### Wat ik probeerde
_In te vullen door Tom._

### Wat ik leerde
_In te vullen door Tom._

---

## 5. Interne modulefuncties in een runspace (2 november 2026)

### Feiten

- `Write-NexusLog` is intern (niet geëxporteerd). Een `-Parallel`-runspace die de module importeert, kan de
  functie daarna **niet** aanroepen.
- Wel mogelijk: het werk uitvoeren *in de scope van de module*:
  `$m = Import-Module $using:manifest -PassThru; & $m { param(...) Write-NexusLog ... } $args`.
- Modulevariabelen (`$script:RunId`) bestaan niet in een runspace; daarom is er een run-context-object dat met
  `$using:` meegaat.
- **Waar het vastligt:** test in `tests/utils/Write-NexusLog.Tests.ps1`, `docs/uitleg/logging.md`, CLAUDE.md
  sectie 8.

### Verwachting
_In te vullen door Tom._

### Wat ik probeerde
_In te vullen door Tom._

### Wat ik leerde
_In te vullen door Tom._

---

## 6. `-WhatIf` erft door naar alles eronder (2 november 2026)

### Feiten

- Bij een cmdlet met `-WhatIf` staat `$WhatIfPreference` op `$true`, en dat geldt voor elk commando eronder, ook
  `New-Item` en `Add-Content`. Zonder maatregel zou een dry run dus geen logbestand schrijven.
- Oplossing: `-WhatIf:$false` op de commando's die altijd moeten gebeuren (de logging). Twee tests bewijzen het.
- **Waar het vastligt:** `src/utils/Initialize-NexusRunContext.ps1`, `src/utils/Write-NexusLog.ps1`,
  `docs/uitleg/logging.md`.

### Verwachting
_In te vullen door Tom._

### Wat ik probeerde
_In te vullen door Tom._

### Wat ik leerde
_In te vullen door Tom._

---

## 7. SSH vanuit PowerShell (experiment E1, 2 november 2026)

### Feiten

- Lab: twee Docker-containers als stand-in voor een verse Ubuntu-VM (sshd, gebruiker met alleen een sleutel en
  sudo zonder wachtwoord); één met PowerShell erop voor remoting.
- **`localhost` was traag:** 2,2 s per verbinding. Oorzaak: `localhost` probeert eerst IPv6 (`::1`), de poorten
  luisterden alleen op IPv4. Met `127.0.0.1`: 0,2 s.
- **Geheim via stdin kwam verkeerd aan:** een string die je in PowerShell naar `ssh` pijpt, krijgt op Windows
  `\r\n` erachter. `od -c` op de host toonde `g e h e i m \r \n`. Met een `byte[]` pijpen kwamen exact de bytes
  aan (kan vanaf PowerShell 7.4).
- Resultaten van de drie transporten en het voorstel: `docs/ontwerpkeuzes.md` (E1).

### Verwachting
_In te vullen door Tom._

### Wat ik probeerde
_In te vullen door Tom._

### Wat ik leerde
_In te vullen door Tom._

---

## 8. Parallel werken meten (experiment E2, 2 november 2026)

### Feiten

- Per host 0,5 s gesimuleerd werk, 10 tegelijk, mediaan van 3 rondes, elke meting in een nieuw proces.
- 50 hosts: na elkaar 26,0 s · `ForEach-Object -Parallel` 2,89 s / 124 MB · `Start-ThreadJob` 3,36 s / 173 MB ·
  `Start-Job` 9,57 s / 464 MB. Het minimum is 2,5 s (50 / 10 × 0,5 s).
- `Start-Job` start voor elke job een volledig nieuw `pwsh`-proces; dat opstarten kost de meeste tijd.
- **Waar het vastligt:** `lab/E2-concurrency/`, `docs/ontwerpkeuzes.md` (E2), `docs/uitleg/parallel-uitvoering.md`.

### Verwachting
_In te vullen door Tom._

### Wat ik probeerde
_In te vullen door Tom._

### Wat ik leerde
_In te vullen door Tom._

---

## 9. Minimale PowerShell-versie (2 november 2026)

### Feiten

- Levenscyclus volgens Microsoft: 7.2 niet meer ondersteund sinds 8 november 2024; 7.4 tot 10 november 2026;
  7.6 (LTS) tot 14 november 2028.
- De CI draaide al op PowerShell 7.6.9 (Ubuntu 26.04), zichtbaar in het CI-log.
- Keuze van Tom: **7.6**, voor de langdurige ondersteuning. Doorgevoerd in de manifest (test eerst) en de
  documentatie (#28, `docs/ontwerpkeuzes.md` K4).

### Verwachting
_In te vullen door Tom._

### Wat ik probeerde
_In te vullen door Tom._

### Wat ik leerde
_In te vullen door Tom._

---

## 10. Een lijst van de API kwam aan als één ding (4 november 2026)

### Feiten

- **Wat er gebeurde:** NexusFleet zocht met `Where-Object` een node in het antwoord van `GET /nodes`, en vond niets,
  terwijl de node er wel was. De tests met mocks slaagden; de fout kwam pas boven in het node-lab.
- **Oorzaak:** `Invoke-RestMethod` geeft een JSON-lijst door als één object. Met `return Invoke-RestMethod ...` krijgt
  de volgende stap in de pijplijn de hele lijst in één keer.
- **Oplossing:** eerst in een variabele, dan `return $response`. PowerShell geeft de items dan één voor één door.
- **Waar het vastligt:** #47, `src/api/Invoke-NexusApi.ps1`, `docs/uitleg/api-client.md`.

### Verwachting
_In te vullen door Tom._

### Wat ik probeerde
_In te vullen door Tom._

### Wat ik leerde
_In te vullen door Tom._

---

## 11. *Healthy* is niet hetzelfde als bestuurbaar (4 november 2026)

### Feiten

- **Twee richtingen:** een node is *healthy* als zijn heartbeats aankomen (agent → broker). Een server starten, bestanden
  en backups gaan de andere kant op (orchestrator → agent, poort 9100).
- **Gevolg:** met een dichte poort 9100 staat een node groen in het panel, en kan NexusInfra er toch niets op doen.
- **Oplossing:** een extra stap, `AgentReachable`, die `GET /nodes/<id>/disk` vraagt: de kleinste oproep waarbij
  NexusInfra zelf naar de agent belt.
- **Waar het vastligt:** #101, `docs/uitleg/installatie.md`.

### Verwachting
_In te vullen door Tom._

### Wat ik probeerde
_In te vullen door Tom._

### Wat ik leerde
_In te vullen door Tom._

---

## 12. De eerste demo op echte VM's: het werkte, maar het was te ingewikkeld (4 december 2026)

### Feiten

- **Resultaat:** de drie "Klaar als"-criteria hielden op de lab-VM's.
- **Wat moeizaam ging:** veertien punten, onder meer twee configbestanden met de hand schrijven, geheimen met `grep` uit
  de `.env` halen en zelf een broker-URL maken, een kluis opzetten, en zes minuten wachten zonder één logregel.
- **Een stille fout:** het configbestand heette `nexusinfra.local.psd` in plaats van `.psd1`. Het werd genegeerd zonder
  melding, en NexusFleet zocht de broker op `localhost`.
- **Wat eruit volgde:** `Start-NexusFleetSetup`, `Add-NexusNode`, geheimen zonder kluis, en een `Fix:`-zin bij elke fout.
- **Ook gezien:** VirtualBox bovenop Hyper-V geeft vastlopers als een VM meer dan één vCPU heeft.
- **Waar het vastligt:** `docs/verbeterplan.md` (F1 tot F14).

### Verwachting
_In te vullen door Tom._

### Wat ik probeerde
_In te vullen door Tom._

### Wat ik leerde
_In te vullen door Tom._

---

## 13. Een rollback kan zelf schade doen (10 en 14 december 2026)

### Feiten

- **Eerste fout:** `Install-NexusNode -Force` verwijderde de oude agent vóór de nieuwe werkte. Faalde er daarna iets, dan
  had de node geen agent meer. Oplossing: de oude container hernoemen naar `...-previous` en pas verwijderen als
  alles gelukt is (#243).
- **Tweede fout:** met een tikfout in de naam van het image mislukte `docker pull`, en de rollback verwijderde de agent
  die nog gewoon draaide. Oplossing: eerst het image ophalen, als apart commando (#279).
- **Derde fout, gevonden op 30 december:** weigerde Docker het stoppen of hernoemen, dan heette de oude agent nog zoals
  de nieuwe, en verwijderde de rollback de verkeerde. Oplossing: elke nieuwe container krijgt een label met het nummer
  van de installatie, en alleen een container met dat label mag weg (#322).
- **Waar het vastligt:** `docs/uitleg/stappen-en-rollback.md`.

### Verwachting
_In te vullen door Tom._

### Wat ik probeerde
_In te vullen door Tom._

### Wat ik leerde
_In te vullen door Tom._

---

## 14. Een poort van Docker gaat langs de firewall (13 december 2026)

### Feiten

- **Feit:** Docker schrijft zijn eigen iptables-regels. Een poort met `docker run -p` staat open, ook als `ufw` hem dicht
  zegt.
- **Oplossing:** de agent publiceert zijn poort alleen op `127.0.0.1`. Ervoor staat Caddy, die alleen de adressen uit
  `Agent.Proxy.AllowFrom` doorlaat. Caddy draait op het netwerk van de host zelf, dus daar werkt `ufw` wel.
- **Onderweg:** nakijken of dat klopt met `docker inspect --format` mislukte, want een veld heet in Docker intern
  `HostIP` en in de JSON `HostIp`. Eén fout in het sjabloon en je verliest álle gegevens. `docker port` geeft het wel goed.
- **Waar het vastligt:** K33, `docs/uitleg/beveiligde-verbinding.md`.

### Verwachting
_In te vullen door Tom._

### Wat ik probeerde
_In te vullen door Tom._

### Wat ik leerde
_In te vullen door Tom._

---

## 15. Een dry run die toch iets veranderde (14 december 2026)

### Feiten

- **Wat er gebeurde:** `Start-NexusFleetSetup -WhatIf` zette een machine toch klaar en bewaarde instellingen.
- **Oorzaak:** `-WhatIf` erft door naar cmdlets die `ShouldProcess` kennen, maar een eigen interne functie zonder
  `SupportsShouldProcess` doet er niets mee.
- **Oplossing:** de cmdlet vraagt `$PSCmdlet.ShouldProcess(...)` vóór hij zo'n functie oproept.
- **Verband:** dit is de keerzijde van punt 6 hierboven.
- **Waar het vastligt:** #280, `docs/uitleg/begeleide-setup.md`.

### Verwachting
_In te vullen door Tom._

### Wat ik probeerde
_In te vullen door Tom._

### Wat ik leerde
_In te vullen door Tom._

---

## 16. Een echt lab vindt wat een nagemaakt platform niet vindt (14 december 2026)

### Feiten

- **Portainer:** `POST /endpoints` gaf een fout 500 bij een agent die net gestart was. De nagemaakte Portainer in de tests
  antwoordde altijd meteen, dus daar slaagde alles.
- **Oplossing:** bij een 500 opnieuw proberen, met een maximum. Een 409 (de naam bestaat al) niet: opnieuw proberen helpt
  dan nooit.
- **Zelfde soort fout bij de backups (18 december):** de testserver draaide, maar NexusInfra verving zijn container kort
  daarna. Een backup op dat moment las een container die al weg was (#307).
- **Waar het vastligt:** #270, `docs/uitleg/portainer-lab.md`.

### Verwachting
_In te vullen door Tom._

### Wat ik probeerde
_In te vullen door Tom._

### Wat ik leerde
_In te vullen door Tom._

---

## 17. Een wachtwoord geven aan RabbitMQ (22 december 2026)

### Feiten

- **Wat er gebeurde:** `rabbitmqctl add_user` met het wachtwoord op stdin bleef in het lab hangen tot de time-out.
- **Oplossing:** `rabbitmqctl import_definitions` met een hash van het wachtwoord. De broker krijgt het wachtwoord zelf
  dus nooit te zien; het staat alleen in het env-bestand van de agent.
- **Vervolg op 30 december:** alle hosts schreven dat tijdelijke bestand onder dezelfde naam. Bij een parallelle
  installatie overschreef de ene host het bestand van de andere. Nu maakt `mktemp` per host een eigen bestand (#319).
- **Waar het vastligt:** K45, `docs/uitleg/beveiligde-verbinding.md`.

### Verwachting
_In te vullen door Tom._

### Wat ik probeerde
_In te vullen door Tom._

### Wat ik leerde
_In te vullen door Tom._

---

## 18. Een fout die maar soms optreedt (25 december 2026)

### Feiten

- **Wat er gebeurde:** één labjob in de CI faalde met `Cannot index into a null array`, terwijl dezelfde code in de andere jobs slaagde.
- **Oorzaak:** alle parallelle hosts lezen hetzelfde object. `$object.PSObject.Properties['X']` is daarbij niet veilig: nu
  en dan krijgt een runspace niets terug. Gewoon `$object.X` lezen is wel veilig.
- **Hoe het bewezen werd:** een stresstest die hetzelfde heel vaak tegelijk deed. Eerst faalde die, na de oplossing niet meer.
- **Nog een plek:** dezelfde fout zat ook in `Get-NexusPublicUrl`, waar niemand ze gezien had (#315).
- **Waar het vastligt:** #314, CLAUDE.md sectie 8.

### Verwachting
_In te vullen door Tom._

### Wat ik probeerde
_In te vullen door Tom._

### Wat ik leerde
_In te vullen door Tom._

---

## 19. Groen is niet altijd groen (25 december 2026)

### Feiten

- **Wat er gebeurde:** de workflow die pull requests een label geeft, startte nooit. Toch zag elke pull request er groen uit.
- **Oorzaak:** GitHub blokkeert `pull_request_target` in publieke repositories. Zo'n run eindigt als `startup_failure`, en
  die verschijnt niet bij de controles van de pull request.
- **Oplossing:** de gewone `pull_request` gebruiken, en ook naar de lijst met workflow-runs kijken.
- **Waar het vastligt:** `.github/workflows/pr-labels.yml`, `docs/uitleg/ci-cd.md`.

### Verwachting
_In te vullen door Tom._

### Wat ik probeerde
_In te vullen door Tom._

### Wat ik leerde
_In te vullen door Tom._

---

## 20. Een menu tekenen in de terminal (25 december 2026)

### Feiten

- **Tekenen** gebeurt met escape-codes: tekens die de terminal uitvoert in plaats van toont, bijvoorbeeld "vijf regels omhoog".
- **Ctrl+C:** `[Console]::ReadKey` houdt PowerShell vast, waardoor Ctrl+C niet meteen werkt. Daarom kijkt het menu eerst om
  de 20 milliseconden of er een toets klaarstaat.
- **Regels tellen:** het menu moet weten hoeveel regels er staan. Een foutmelding met een regeleinde erin schoof alles op
  (gevonden op 30 december, #327).
- **Waar het vastligt:** K47, `docs/uitleg/tui.md`.

### Verwachting
_In te vullen door Tom._

### Wat ik probeerde
_In te vullen door Tom._

### Wat ik leerde
_In te vullen door Tom._

---

## 21. Hoofdletters: soms telt het verschil, soms niet (30 december 2026)

### Feiten

- **PowerShell** maakt meestal geen verschil: `'Web1' -match '^[a-z0-9]+$'` is waar. Met een `c` ervoor (`-cmatch`,
  `-cnotmatch`) telt het wel.
- **Gevolg:** de naam `Web1` werd aanvaard, terwijl de regel "kleine letters" zegt.
- **Omgekeerd:** `ConvertFrom-Json -AsHashtable` maakt wél verschil. Met `"keyfile"` in de inventaris in plaats van
  `"keyFile"` werd de sleutel niet gebruikt, en er kwam geen waarschuwing.
- **Waar het vastligt:** #321, #326, `docs/uitleg/inventaris.md`.

### Verwachting
_In te vullen door Tom._

### Wat ik probeerde
_In te vullen door Tom._

### Wat ik leerde
_In te vullen door Tom._

---

## 22. Een test die alleen de tekst bekijkt, ziet niet of het werkt (30 december 2026)

### Feiten

- **Vaststelling:** de tests controleerden of een bash-script voor een host de juiste commando's *bevatte*. Of het script na
  een fout halverwege de juiste toestand achterliet, controleerde niets.
- **Nieuwe soort test:** dezelfde scripts draaien echt in bash, met een klein nagemaakt `docker` dat elke container als een
  bestand bijhoudt. Bij de eerste run faalden er 9 van de 23, door vier fouten.
- **Eén ervan:** een SSH-sleutel werd achter de laatste regel van `authorized_keys` geplakt als dat bestand niet op een
  regeleinde eindigde. Dan werken beide sleutels niet meer (#323).
- **Waar het vastligt:** `tests/shell/`, `docs/uitleg/kwaliteitscontrole.md`.

### Verwachting
_In te vullen door Tom._

### Wat ik probeerde
_In te vullen door Tom._

### Wat ik leerde
_In te vullen door Tom._

---

## 23. Ctrl+C slaat `catch` over (30 december 2026)

### Feiten

- **Wat er gebeurde:** wie `Update-NexusNode` met Ctrl+C stopte, liet de node in onderhoud achter. De volgende run sloeg hem
  dan over, want "hij stond al in onderhoud".
- **Oorzaak:** `catch` vangt fouten. Ctrl+C is geen fout maar een stopteken: PowerShell slaat `catch` over en voert alleen
  `finally` nog uit.
- **Hoe het getest is:** een tweede PowerShell starten en die halverwege stoppen met `.Stop()`, want dat doet Ctrl+C ook.
- **Waar het vastligt:** #328, `docs/uitleg/rolling-onderhoud.md`.

### Verwachting
_In te vullen door Tom._

### Wat ik probeerde
_In te vullen door Tom._

### Wat ik leerde
_In te vullen door Tom._

---

## 24. Het was moeilijker dan verwacht (oktober tot december 2026)

### Wat Tom zei

- Bij het maken van de lab-VM's: "ik dacht als ik template maak ik er gwn snel 4 a 10 kan maken".
- Na de eerste demo op echte VM's (4 december): "Er zijn te veel kleine stappen. Ik had dit makkelijker verwacht."
- Op 30 december: "het feit dat het moeilijker is dan ik dacht".

### Feiten

- **Het plan:** een MVP van vijf cmdlets, met een dry run en logging.
- **Klonen van een template** gaf meer werk dan gedacht: elke kloon heeft een eigen machine-id, SSH-hostkeys en hostname
  nodig, anders krijgen ze bijvoorbeeld hetzelfde IP-adres.
- **De installatie zelf** werkte bij de eerste demo. Het moeizame zat eromheen: configbestanden, geheimen en
  onduidelijke fouten (punt 12).
- **Wat pas later bleek:** wat er moet gebeuren als iets halverwege misgaat, vroeg meerdere rondes (punten 13, 22 en 23).

### Verwachting
_In te vullen door Tom._

### Wat ik probeerde
_In te vullen door Tom._

### Wat ik leerde
_In te vullen door Tom._

---

## 25. Security vroeg veel meer aandacht dan verwacht (oktober tot december 2026)

### Wat Tom zei

- Op 14 december: "beveiliging is belangrijk en zou heel mooi zijn", toen hij besliste om TLS te bouwen.
- Op 30 december: "dat security veel meer aandacht nodig heeft dan ik dacht".

### Feiten

- **In het voorstel** was de beveiligde verbinding een extra bovenop de MVP, omdat de MVP eerst moest werken.
- **Bij de analyse van NexusInfra:** de agent spreekt gewone HTTP, alle agents delen één token, en de broker had
  standaard `guest/guest`.
- **Wat er kwam:** Caddy met een lijst van toegelaten adressen (K33), TLS met een eigen CA (K34), en een
  broker-gebruiker per node (K45). Ook kleinere regels: geheimen alleen via stdin, nooit in een log, en geen token over
  `http://` naar een andere machine zonder dat je het toelaat (K5).
- **Eén maatregel bracht telkens nieuwe vragen mee:** met TLS moet er ook een CA-sleutel bewaard worden, moeten
  certificaten vernieuwd worden, en moet NexusInfra de CA vertrouwen.
- **Wat nog open staat:** de agents delen nog altijd één token (#299), en een node kan op de broker nog te veel (#298).

### Verwachting
_In te vullen door Tom._

### Wat ik probeerde
_In te vullen door Tom._

### Wat ik leerde
_In te vullen door Tom._

---

## 26. Een connector: het idee was er vroeg, het bewijs kwam met een tweede platform (oktober tot december 2026)

### Wat Tom zei

- Over het voorstel van de docent, eind oktober: "ik vondt dat wel een goed idee and had het sws al in gedachten".

### Feiten

- **Het idee:** alles wat eigen is aan NexusInfra zit achter een vast contract, zodat een ander platform een nieuwe
  connector is en geen herschreven module.
- **De tweede connector is Portainer.** Die paste niet zomaar: de gedeelde code moest eerst een ander soort
  aanmelding, een andere agent-sectie in de config en andere geheimen aankunnen (#180).
- **Verschil tussen platformen:** Portainer kent geen onderhoudsmodus en geen backups per server. Zulke onderdelen zijn
  daarom optioneel in het contract.
- **Waar het vastligt:** K15, `docs/connectors.md`, `docs/uitleg/connectoren.md`.

### Verwachting
_In te vullen door Tom._

### Wat ik probeerde
_In te vullen door Tom._

### Wat ik leerde
_In te vullen door Tom._
