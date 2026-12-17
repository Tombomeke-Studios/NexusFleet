# De runner: NexusFleet achter de knop "Nieuwe node"

> Uitleg gegenereerd met Claude Code als studiemateriaal. Niet mijn leerlogboek.

> Prototype op de branch `feature/panel-add-node` (K22), nog niet gemerged.

## 1. Wat het doet

De runner is een kleine webservice in een eigen container naast NexusInfra. Als je in het panel op "Nieuwe node"
drukt, vraagt het panel de runner om een machine toe te voegen. De runner voert dan `Add-NexusNode` uit, net zoals jij
dat in een terminal zou doen, en geeft het resultaat terug aan het panel.

## 2. Waar het staat

- `runner/NexusFleetRunner.ps1`: alle functies (instellingen, map voorbereiden, routes, wachtrij, de installatie).
- `runner/Start-NexusFleetRunner.ps1`: het startpunt van de container, met de `HttpListener`-lus.
- `runner/Dockerfile`: de container. `tests/runner/NexusFleetRunner.Tests.ps1`: de tests.
- Het contract (routes, velden, omgeving): `docs/panel-integration.md`.

## 3. Hoe het werkt

1. **Opstarten.** `Get-NexusRunnerSetting` leest de omgevingsvariabelen (het interne token, het brokeradres zoals een
   node het bereikt, de brokergebruiker) en maakt van de geheimen meteen een `SecureString`.
   `Initialize-NexusRunnerFolder` maakt één keer een eigen SSH-sleutel in het volume en schrijft een configbestand
   waarmee NexusFleet het panel binnen het netwerk vindt.
2. **Een verzoek.** De lus in het startscript wacht op een verzoek en geeft het aan `Invoke-NexusRunnerRequest`. Die
   kijkt naar methode en pad en geeft een statuscode en een antwoord terug. Behalve `/health` moet elk verzoek het
   interne token meesturen:

   ```powershell
   if (-not (Test-NexusRunnerAuthorization -Header $Authorization -Token $State.Token)) {
       return @{ Status = 401; Body = @{ error = 'missing or wrong token' } }
   }
   ```

3. **Een job.** `POST /jobs` zet een job in de wachtrij. Het API-token van de job wordt niet in de job zelf bewaard,
   maar ernaast, zodat `GET /jobs/<id>` het nooit kan tonen. Hetzelfde geldt voor `password` en `sudoPassword`, de
   wachtwoorden van een vers geïnstalleerde machine (K24): `ConvertTo-NexusRunnerJob` maakt er meteen SecureStrings
   van, in `HostSecret` naast de job.
4. **De wachtrij.** Terwijl de lus op een verzoek wacht, roept ze elke seconde `Invoke-NexusRunnerQueue` aan. Draait er
   niets en wacht er een job, dan start die in een eigen thread (`Start-ThreadJob`); het token gaat mee de thread in en
   wordt uit de wachtrij gewist. Is de thread klaar, dan haalt de functie het resultaat op en zet de job op
   `succeeded` of `failed`. Terwijl een job loopt, leest dezelfde functie het hostlog van die run
   (`Get-NexusRunnerLog`) en haalt de stap uit de laatste regel (`ConvertFrom-NexusRunnerLogLine`), zodat het panel
   al tijdens de installatie toont waar NexusFleet mee bezig is. Een job die langer dan 15 minuten loopt, wordt
   gestopt en mislukt met een `Fix:`-zin; zo blokkeert één hangende host de wachtrij niet.
5. **Het werk.** In de thread doet `Invoke-NexusRunnerInstall` twee dingen: `Connect-NexusInfra` met het token van de
   job, en `Add-NexusNode` met de sleutel van de runner en de agentgeheimen. Gaf het panel een wachtwoord mee, dan
   krijgt `Add-NexusNode` het als `-Password` (en `-SudoPassword`): het zet de machine dan eerst klaar met de sleutel
   van de runner (zie [host-klaarzetten.md](host-klaarzetten.md)). Zonder wachtwoord vraagt het niets, want in de
   runner kan niemand antwoorden. Daarna leest het de logregels van die host.
   Het gooit nooit een fout: een fout komt terug als `Error`.
6. **Het antwoord.** `Send-NexusRunnerAnswer` schrijft het antwoord als JSON terug. Had het panel de verbinding al
   gesloten (zijn eigen time-out, een herstart), dan gooit het schrijven een fout. Het startscript draait met
   `$ErrorActionPreference = 'Stop'`, dus die fout stopte vroeger de hele lus: de runner sloot af, en alle jobs in de
   wachtrij waren weg (#288). Nu vangt de functie de fout op, schrijft een waarschuwing en breekt alleen die ene
   verbinding af (`Abort()`):

   ```powershell
   catch {
       Write-Warning "The answer could not be sent (the caller closed the connection?): $($_.Exception.Message)"
       try { $Response.Abort() } catch { ... }
       $false
   }
   ```

## 4. Waarom zo

- **Een aparte container, niet `pwsh` in de orchestrator.** Dan zouden PowerShell, ssh en de SSH-sleutel in het
  onderdeel met de meeste rechten zitten. Nu staan ze apart, en zet je ze aan of uit met het compose-profiel `fleet`.
- **Alleen `Add-NexusNode`.** De runner heeft geen eigen installatielogica. Er blijft één installatiepad, met dezelfde
  stappen, tests en logs.
- **Een token per job, op naam van de beheerder.** Een vast token voor de runner zou altijd geldig zijn en in de logs
  van NexusInfra naar niemand wijzen. Verworpen.
- **Eén job tegelijk.** Twee installaties tegelijk zouden in dezelfde logmap schrijven en zijn moeilijker te volgen.
  Een node toevoegen is geen massawerk; daarvoor blijft `Install-NexusNode` met een inventaris.
- **De routes zonder server testen.** `Invoke-NexusRunnerRequest` krijgt tekst binnen en geeft een hashtable terug,
  dus de tests hebben geen netwerk nodig. Alleen de dunne lus in het startscript raakt `HttpListener`.

## 5. PowerShell-concepten

- **`System.Net.HttpListener`**: een eenvoudige HTTP-server uit .NET; `GetContextAsync()` geeft een taak die klaar is
  zodra er een verzoek is. [HttpListener](https://learn.microsoft.com/dotnet/api/system.net.httplistener)
- **`Start-ThreadJob`**: voert een scriptblok uit in een andere thread van hetzelfde proces, zodat de lus vrij blijft.
  [Start-ThreadJob](https://learn.microsoft.com/powershell/module/threadjob/start-threadjob)
- **`$using:`**: geeft een waarde van buiten mee aan het scriptblok van de thread (het pad van de module, de sleutel,
  het token van de job). [about_Scopes](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_scopes)
- **`.GetNewClosure()`**: neemt de huidige waarden van de variabelen mee in een scriptblok, zodat het later nog weet
  welke module en sleutel het moet gebruiken. [about_Script_Blocks](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_script_blocks)
- **`CryptographicOperations.FixedTimeEquals`**: vergelijkt twee tokens altijd even snel, zodat de antwoordtijd niets
  over het token verraadt. [FixedTimeEquals](https://learn.microsoft.com/dotnet/api/system.security.cryptography.cryptographicoperations.fixedtimeequals)
- **`Mock` van een programma** (`ssh-keygen`) en van een cmdlet (`Add-NexusNode`) in Pester.
  [Mock](https://pester.dev/docs/commands/Mock)

## 6. Zelf proberen

```powershell
$env:INTERNAL_API_TOKEN = 'test'; $env:NEXUSFLEET_PANEL_URL = 'http://localhost:9400'
$env:NEXUSFLEET_BROKER_HOST = '192.168.0.10'; $env:RABBITMQ_USER = 'agents'; $env:RABBITMQ_PASS = 'geheim'
./runner/Start-NexusFleetRunner.ps1 -Port 9501 -DataFolder ./runner-data -ManifestPath ./NexusFleet.psd1

# In een tweede terminal:
Invoke-RestMethod http://localhost:9501/health
Invoke-RestMethod http://localhost:9501/ssh-key -Headers @{ Authorization = 'Bearer test' }
# Het hele pad, van knop tot node (Docker nodig; NexusInfra-checkout met de fleet-install ernaast)
./lab/node-lab/Start-NodeLab.ps1 -Version fleet-community -BuildFrom ../NexusInfra -WithRunner
./lab/node-lab/Test-NexusPanelInstall.ps1

# Zien falen: zonder token
Invoke-RestMethod http://localhost:9501/ssh-key
```

## 7. Controlevragen

1. Waarom heeft de runner een eigen container, en waarom draait hij niet als root?
2. Waarom wordt het API-token van een job naast de job bewaard en niet erin, en wanneer verdwijnt het? Geldt dat ook
   voor de wachtwoorden van een verse machine?
3. Waarom blijft de API bereikbaar terwijl een installatie minutenlang loopt?
4. Hoe zorgt de runner ervoor dat er geen tweede manier is om een node te installeren?
5. Wat test `tests/runner/NexusFleetRunner.Tests.ps1` zonder netwerk, en wat bewijst alleen de CI-stap "Runner image"?
6. Waarom leest de wachtrij het log al terwijl de job loopt, en waarom stopt ze een job na 15 minuten, en waarom precies 15?
7. Wat gebeurde er met de jobs in de wachtrij als het panel de verbinding sloot vóór het antwoord, en hoe voorkomt
   `Send-NexusRunnerAnswer` dat?
