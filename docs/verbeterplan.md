# NexusFleet — Verbeterplan na de eerste demo op de lab-VM's

> Opgesteld met Claude Code op vraag van Tom, na de eerste run op echte VM's (4 december 2026). De beslissingen en
> de volgorde zijn van Tom. De taken zelf staan in [TODO.md](../TODO.md), fase 4f; dit document legt uit waarom.

## Wat er gebeurde

Op 4 december 2026 draaide NexusFleet voor het eerst op echte VM's: drie Ubuntu-VM's (VirtualBox, linked clones van
één template) en een bestaande NexusInfra-installatie (0.5.1-community) als control plane, alles op het thuisnetwerk.

**Het resultaat klopte.** De drie "Klaar als"-criteria hielden stand:

1. één commando maakte de drie VM's tot *healthy* nodes;
2. een tweede run veranderde niets (`Changed = False`);
3. een host die niet bereikbaar was (`node-broken`) faalde zonder de rest te stoppen.

**De weg ernaartoe was te lang.** Tom: *"Er zijn te veel kleine stappen. Ik had dit makkelijker verwacht. De VM's
opzetten hoort er gewoon bij, maar al de rest zou vlot moeten gaan."*

## De gebruiker voor wie NexusFleet makkelijker moet worden

> Iemand huurt een VM op Azure en installeert daar NexusInfra. Hij huurt een tweede VM, met een ander IP, op een
> andere locatie, en wil die als node toevoegen met NexusFleet. Hij kent bijna niets van PowerShell of Linux. Het moet
> vlot en simpel gaan.

De VM zelf aanmaken hoort niet bij NexusFleet. Alles daarna wel.

### De toets

Op een schone Windows-pc met PowerShell 7, een NexusInfra die met de officiële installer is opgezet, en een verse
Ubuntu-VM met een SSH-key:

```powershell
Install-Module NexusFleet
Connect-NexusInfra -BaseUrl https://panel.voorbeeld.be      # vraagt het API-token, onthoudt alles
Add-NexusNode -Address 20.31.4.5 -User azureuser -KeyFile ~/.ssh/azure.pem
```

- hoogstens drie commando's;
- geen enkel bestand met de hand schrijven of aanpassen (geen `.psd1`, geen `inventory.json`);
- geen `.env` openen op de control plane, geen secrets opzoeken, geen URL zelf samenstellen;
- geen extra modules of kluis registreren;
- een fout zegt wat er mis is **en wat je moet doen**.

De bestaande werkwijze (inventory, pipeline, `-WhatIf`) blijft bestaan voor wie veel hosts heeft; het eenvoudige pad
komt erbovenop.

## De frictie, punt per punt

| # | Wat gebeurde | Ligt aan |
|---|---|---|
| F1 | `config/nexusinfra.local.psd1` met de hand maken; een bestand met de naam `nexusinfra.local.psd` werd **zonder melding** genegeerd, en NexusFleet zocht de broker op `localhost` | NexusFleet: geen waarschuwing |
| F2 | Het broker-adres apart invullen, terwijl het hetzelfde is als dat van het panel | NexusFleet: geen afleiding |
| F3 | `inventory.json` met de hand schrijven voor drie hosts | NexusFleet: geen pad zonder bestand |
| F4 | De control plane publiceerde poort 5672 niet en had geen eigen broker-gebruiker (een bestaande installatie, van vóór NexusInfra #409/#410/#414); pas gezien via de preflight van de **nodes** | NexusInfra: geen upgrade-pad; NexusFleet: controleert de control plane niet zelf |
| F5 | Twee modules installeren (SecretManagement, SecretStore), een kluis registreren en een kluiswachtwoord kiezen dat elke sessie terugkomt | NexusFleet: past niet bij "alles-in-één" |
| F6 | `RABBITMQ_PASS` en `INTERNAL_API_TOKEN` met `grep` uit `.env` op de server halen en zelf `amqp://user:pass@host:5672` samenstellen; tekens `<` en `>` uit een voorbeeld kwamen mee in de URL, zonder melding | NexusFleet + NexusInfra |
| F7 | Het API-token als prompttekst van `Read-Host` gebruikt, daardoor leesbaar in de terminal en de geschiedenis | het pad nodigt ertoe uit |
| F8 | `WARNING: Sending the API token unencrypted` tot tien keer per commando | NexusFleet: ruis |
| F9 | Telkens `Format-Table Host, Success, Changed, Step, Error -Wrap` typen | NexusFleet: geen standaardweergave |
| F10 | De installatie wachtte meer dan zes minuten op één host, zonder één logregel | NexusFleet: geen ssh-keepalive, geen log bij de start van een stap |
| F11 | De preflight zei dat de broker niet bereikbaar was, maar niet wat eraan te doen | NexusFleet: geen oplossing in de melding |
| F12 | `pwsh` in Git Bash (mintty) hing; gedownloade scripts vroegen `Unblock-File` | omgeving, documentatie |
| F13 | VirtualBox bovenop Hyper-V (Docker Desktop staat aan): soft lockups in de VM's en een onbereikbare control plane | omgeving (lab), documentatie |
| F14 | Het template-script voor de lab-VM's had fouten (netplan gebonden aan het MAC-adres, hostname te vroeg gezet, `\4` in `/etc/issue`) | lab-scripts, nog niet in de repo |

## De verbeteringen

In de volgorde waarin ze gebouwd worden. Elke groep is één branch; de regels staan in [TODO.md](../TODO.md).

### 1. Snelle winst — `feature/quick-wins`

Klein, meteen merkbaar, zonder nieuwe ontwerpkeuze.

- een standaard tabelweergave voor elk resultaattype (F9);
- de waarschuwing over `http://` één keer per sessie in plaats van bij elke oproep; de regel van K5 blijft (F8);
- bij elke gefaalde controle en stap een zin met wat je moet doen (F11);
- een waarschuwing voor een lokaal config-bestand dat niet gelezen wordt (F1);
- ssh-keepalive (`ServerAliveInterval`, `ServerAliveCountMax`), zodat een host die vastloopt faalt in plaats van de
  run te laten hangen (F10).

### 2. Config en secrets zonder kluis — `feature/config-and-secrets`

- **Waar alles staat** (nieuwe K-keuze): config, inventory, logs en secrets in een map van de gebruiker, niet in de
  clone van de repo. Nodig zodra de module uit de PowerShell Gallery komt (F1, F3).
- **Secrets zonder extra modules** (F5): op Windows met `Export-Clixml` (DPAPI: versleuteld met het Windows-account,
  geen extra wachtwoord). Op Linux en macOS versleutelt `Export-Clixml` een SecureString **niet**; daar moet een
  bewuste keuze komen (K-keuze). SecretManagement blijft een optie.
- **De broker-URL controleren** vóór er iets op een host gebeurt: schema, gebruiker, wachtwoord, geen `<` of `>`,
  host zoals `Broker.Host` (F6).
- **`Set-NexusAgentSecret`**: vraagt gebruiker, wachtwoord en `INTERNAL_API_TOKEN` apart en bouwt de URL zelf (F6),
  tot groep 4 dat overbodig maakt.

### 3. Het eenvoudige pad — `feature/simple-path`

- `Connect-NexusInfra -BaseUrl` onthoudt het adres van het panel (en `-AllowUnencryptedHttp` voor een lab) voor
  volgende sessies, en vraagt het token zelf (F1, F7).
- Het broker-adres is standaard de host van het panel (F2).
- `Add-NexusNode -Address` voor één of enkele hosts, zonder inventory-bestand. Geen tweede installatiepad: dezelfde
  preflight en dezelfde stappen, alleen een andere ingang (F3).

### 3b. De begeleide setup — `feature/guided-setup`

Tom, 2026-12-05: deel van de bruikbaarheid van de MVP, geen wijziging aan het voorstel.

- `Start-NexusFleetSetup` (#93): een wizard in de gewone terminal, geen volledig scherm en geen externe bibliotheek.
  Hij roept alleen de bestaande cmdlets aan: de vereisten nakijken (PowerShell, ssh) → het panel en het token
  (`Connect-NexusInfra`) → de hosts één voor één, met `Test-NexusHost` en bij elke gefaalde controle de zin met wat je
  moet doen → het plan (`-WhatIf`) → bevestigen → installeren → `Get-NexusFleetStatus`. Op het einde bewaart hij de
  hosts als inventaris, zodat een volgende run de gewone pipeline kan gebruiken.
- Hij bouwt op groep 2 en 3: geen tweede installatiepad, geen nieuwe logica. De andere cmdlets blijven het
  niet-interactieve pad.

### 4. De control plane geeft de agent-gegevens — `feature/enrollment`

De grootste winst: de gebruiker raakt `RABBITMQ_URL` en `INTERNAL_API_TOKEN` nooit meer aan (F4, F6).

- **Eerst het ontwerp** (`docs/agent-enrollment.md` en een K-keuze), zoals bij de agent link. Twee varianten om te
  vergelijken:
  1. per node eigen gegevens: NexusInfra maakt per node een broker-gebruiker en een agent-token en geeft ze één keer
     terug; intrekbaar per node. Dit valt samen met de extra "Beveiligde verbinding" uit het voorstel;
  2. eenvoudig: een admin-endpoint geeft de gedeelde gegevens terug. Sneller, maar het gedeelde geheim verlaat de
     server via de API.
- Tom kiest de variant en keurt de wijziging in NexusInfra goed (CLAUDE.md §2d). Die gebeurt in de NexusInfra-repo met
  `fleet-support:`-commits en krijgt een regel in [nexusinfra-wijzigingen.md](nexusinfra-wijzigingen.md).
- NexusFleet gebruikt het endpoint als `GET /config` de feature meldt, en valt anders terug op de huidige manier.
- **De control plane controleren vóór de nodes**: `Connect-NexusInfra` waarschuwt als de broker alleen op
  `127.0.0.1` gepubliceerd is of als er geen eigen broker-gebruiker is (F4, F11).

### 5. Documentatie en lab — `feature/getting-started`, `feature/lab-vms`

- `docs/getting-started.md`: het Azure-scenario, één pad. De README verwijst er eerst naar.
- Een checklist voor de control plane, met per punt hoe je het nakijkt en herstelt (belangrijk zolang groep 4 er niet
  is).
- Windows-valkuilen in de troubleshooting: PowerShell 7 in Windows Terminal en niet in Git Bash, `Unblock-File`,
  VirtualBox op een pc met Hyper-V, en dat het argument van `Read-Host` de prompt is (F7, F12, F13).
- De lab-scripts in `lab/vm-template/`: het template-script met de verbeteringen en het script dat linked clones
  maakt, start, hun IP zoekt en een snapshot `fresh` neemt (F14). Ze zijn geen deel van de module, maar worden wel
  gelint.

### 6. De extra "connectoren" (goedgekeurd)

Al in het voorstel als extra. De docent vroeg op 29 oktober 2026:

> "Ik begrijp uw idee zo: NexusFleet moet ook voor een ander platform dan NexusInfra kunnen werken, door alles wat
> specifiek is voor NexusInfra achter een connector te zetten. Dat de module ook door andere tools kan worden
> aangeroepen, volgt volgens mij al uit de opbouw (objecten als uitvoer, alles via parameters, publicatie als module).
> Sluit dat aan bij wat u bedoelde?"

Tom bevestigde, en de docent keurde goed.

Aanpak:

1. **Inventaris** (vroeg, want groep 3 en 4 moeten in het contract passen): welke API-oproepen, config-waarden, stappen
   en cmdlets zijn NexusInfra-specifiek, en wat is generiek (inventory, preflight, transport, step runner, rollback,
   parallelle loop, logging, `-WhatIf`).
2. **Het contract**: verbinden, de control plane controleren, een node registreren, nodes en status ophalen, een node
   verwijderen, de agent beschrijven (image, omgeving, poorten, volumes), de agent-gegevens geven (sluit aan op groep
   4), bulkacties, en platform-specifieke controles.
3. **NexusInfra wordt de eerste connector**, met exact hetzelfde gedrag: de bestaande tests en de CI-demo blijven groen
   zonder hun verwachtingen aan te passen.
4. **Een tweede connector als bewijs**, bijvoorbeeld een kleine demo-connector met tests. Zonder tweede connector is
   niet aangetoond dat het contract klopt.
5. **Documentatie**: `docs/connectors.md` (Engels) en een uitleg in `docs/uitleg/` (Nederlands).
6. **Namen**: met meerdere platformen past `Connect-NexusInfra` niet meer. De naam verandert maar één keer, samen met
   groep 3, met de oude naam als alias.

Het tweede punt van de docent (aanroepbaar door andere tools) volgt uit de opbouw, maar wordt bewaakt met een test:
geen cmdlet vraagt iets interactief als alle parameters gegeven zijn, en alle uitvoer zijn objecten.

### 7. Later, in overleg

Voortgang per stap per host, een time-out per host voor de hele installatie, een logregel tijdens het wachten op het
apt-slot, cmdlets om config en inventory te bekijken en aan te passen, publicatie op de PowerShell Gallery, en in NexusInfra een installer die een bestaande `.env` aanvult.
