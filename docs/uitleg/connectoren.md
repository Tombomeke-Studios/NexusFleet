> Uitleg gegenereerd met Claude Code als studiemateriaal. Niet mijn leerlogboek.

# Connectoren: NexusFleet voor meer dan één platform

Dit bestand gaat over de hele extra "connectoren" (K15, `docs/connectors.md`): het register van connectoren, de
stappen per platform, de **platform-operaties** (K17, K18), de preflight-controles van het platform (`GetHostChecks`),
de geheimen van een platform (`GetSecrets`, K28), en de tweede connector: **Portainer** (K27, K29). Daarnaast de test
dat geen enkele cmdlet iets vraagt als alle parameters gegeven zijn (#181).

## 1. Wat het doet

NexusFleet maakt van Linux-servers nodes van een platform. Tot nu toe was dat platform altijd NexusInfra. Een
**connector** bundelt alles wat bij één platform hoort: zijn naam, zijn configuratie en zijn eigen
installatiestappen. De sleutel `Platform` in de config kiest welke connector een run gebruikt. De rest van NexusFleet
(inventaris, ssh, preflight, de stap-runner, de parallelle lus, logging) blijft hetzelfde voor elk platform.

Wat de motor aan het platform moet vragen ("welke nodes ken je?", "verwijder deze node"), vraagt hij via een
**operatie** van de connector. Elk platform geeft zijn nodes terug in dezelfde vorm (`NexusFleet.PlatformNode`), zodat
status, drift en verwijderen niets van NexusInfra hoeven te weten.

## 2. Waar het staat

| Bestand | Wat |
|---|---|
| `src/core/Register-NexusConnector.ps1` | Het register: een connector aanmelden met zijn naam en zijn config-secties |
| `src/core/Get-NexusConnector.ps1` | De connectoren opvragen; een onbekende naam geeft `NexusFleet.UnknownPlatform` |
| `src/core/Register-NexusStep.ps1` | Nieuw: `-Connector`, een stap die bij één platform hoort |
| `src/core/Get-NexusStep.ps1` | Nieuw: `-Connector`, de gedeelde stappen plus die van één platform |
| `src/connectors/NexusInfra/Connector.ps1` | Meldt de connector `NexusInfra` aan |
| `src/connectors/NexusInfra/*.ps1` | De vier stappen van NexusInfra (verhuisd uit `src/steps/`) |
| `src/steps/Docker.ps1` | De gedeelde stap: elk platform met een agent-container heeft Docker nodig |
| `NexusFleet.psm1` | De loader laadt nu ook `src/connectors`, met de submappen |
| `config/nexusinfra.psd1` | De nieuwe sleutel `Platform = 'NexusInfra'` |
| `src/core/Invoke-NexusPlatformOperation.ps1` | Voert één operatie uit van de connector die de config kiest |
| `src/connectors/NexusInfra/Connector.ps1` | Ook de operaties `GetNodes` (`GET /nodes`) en `RemoveNode` (`DELETE /nodes/<id>`) |
| `src/core/ConvertTo-NexusNodeStatus.ps1` | Leest nu een `PlatformNode` in plaats van een record van NexusInfra |
| `src/public/Get-NexusFleetStatus.ps1`, `src/public/Sync-NexusFleet.ps1`, `src/core/Invoke-NexusHostRemoval.ps1` | Vragen de nodes op en verwijderen ze via de operaties |
| `src/public/Connect-NexusFleet.ps1` | Verbinden met het platform van de config; de controle van het token is de operatie `Connect` |
| `src/public/Connect-NexusInfra.ps1` | De verkorte vorm: `Connect-NexusFleet -Platform 'NexusInfra' @PSBoundParameters` |
| `src/core/Invoke-NexusHostPreflight.ps1` | Voert de controles van het platform (`GetHostChecks`) mee uit in hetzelfde ssh-script |
| `src/public/Get-NexusServer.ps1`, `src/public/Invoke-NexusFleetAction.ps1` | Vragen servers op en sturen een actie via `GetServers` en `InvokeServerAction` |
| `src/core/Get-NexusAgentConfig.ps1` | Geeft de config-sectie van de agent van het gekozen platform (`Agent` of `PortainerAgent`) |
| `src/core/Get-NexusHostStatus.ps1`, `src/core/Invoke-NexusHostRemoval.ps1` | Lezen de naam van de agent-container via `Get-NexusAgentConfig` |
| `src/public/Install-NexusNode.ps1`, `src/public/Add-NexusNode.ps1` | Vragen de geheimen van de agent aan de connector (`GetSecrets`); nieuw: `-AgentSecret` |
| `src/public/Set-NexusAgentSecret.ps1` | Tweede parameterset: alleen `-AgentSecret` (Portainer) |
| `src/api/Invoke-NexusApi.ps1` | Nieuw: `-TokenHeader`, `-Form`, `-Platform`, en een `304` als `NexusApi.NotModified` |
| `src/connectors/Portainer/Connector.ps1` | De Portainer-connector met zijn zeven operaties |
| `src/connectors/Portainer/Invoke-NexusPortainerApi.ps1` | De enige functie die Portainer aanroept: de sleutel in `X-API-Key` |
| `src/connectors/Portainer/PortainerAgent.ps1`, `RegisterEnvironment.ps1`, `VerifyEnvironmentUp.ps1` | De drie stappen van Portainer (20, 25, 45) |
| `config/nexusinfra.psd1` | De secties `Portainer` en `PortainerAgent` |
| `tests/connectors/Portainer/` | De tests, met een nep-Portainer (`FakePortainer.ps1`) |
| `tests/NoPrompt.Tests.ps1` | De test dat geen cmdlet iets vraagt als alle parameters gegeven zijn |

## 3. Hoe het werkt

1. **Laden.** De loader laadt de mappen in een vaste volgorde: `core` → `utils` → `transports` → `api` → `steps` →
   `connectors` → `public`. Voor `connectors` zoekt hij ook in de submappen (`Get-ChildItem -Recurse`), want daar
   staat elke connector in een eigen map.
2. **Aanmelden.** `Connector.ps1` roept één keer `Register-NexusConnector` aan:

   ```powershell
   Register-NexusConnector -Name 'NexusInfra' -Description '...' -ConfigSection 'Api', 'Agent', 'Broker', 'Health', 'Servers'
   ```

   Elke stap van dat platform meldt zich aan met zijn platform erbij:

   ```powershell
   Register-NexusStep -Connector 'NexusInfra' -Name 'RegisterNode' -Order 20 ...
   ```

3. **Wat samen loopt, moet uniek zijn.** Een stap van een platform loopt samen met de gedeelde stappen en met de
   stappen van hetzelfde platform, nooit met die van een ander platform. Daarom kijkt `Register-NexusStep` alleen
   naar die groep (`$together`) als hij controleert of de naam en de `Order` uniek zijn. Twee platformen mogen dus
   elk een stap `AgentContainer` hebben.
4. **Kiezen.** `Invoke-NexusHostInstall` vraagt de stappen van de run op met
   `Get-NexusStep -Connector $Config.Platform`: de gedeelde stappen plus die van het gekozen platform, gesorteerd op
   `Order`. Een naam die geen connector heeft, stopt meteen met een fout die de bestaande platformen noemt.

5. **Een operatie aanmelden.** `Register-NexusConnector` krijgt ook `-Operation`: een hashtable met scriptblokken.
   Een naam die geen operatie is (een tikfout zoals `GetNode`) wordt geweigerd.

   ```powershell
   Register-NexusConnector -Name 'NexusInfra' ... -Operation @{
       GetNodes   = { param([hashtable]$Context) ... }
       RemoveNode = { param([hashtable]$Context) ... }
   }
   ```

6. **Een operatie uitvoeren.** De motor roept nooit zelf `GET /nodes` aan, maar:

   ```powershell
   $nodes = @(Invoke-NexusPlatformOperation -Name 'GetNodes' -Config $config -Context @{ Session = $session })
   ```

   `Invoke-NexusPlatformOperation` zoekt de connector op met `$Config.Platform`, haalt het scriptblok uit
   `$connector.Operation[$Name]`, maakt een kopie van de context met `Config` erbij, en voert het blok uit met `&`.
   Heeft het platform die operatie niet, dan stopt het met `NexusFleet.OperationNotSupported`.
7. **Een record wordt een `PlatformNode`.** De `GetNodes` van NexusInfra zet elk record om. Alleen daar staan nog de
   veldnamen van NexusInfra:

   ```powershell
   if ($parsed.Year -gt 1970) { $lastSeen = $parsed }        # 1970 = nooit een hartslag
   $connection = if ($record.connection) { $record.connection } else { 'direct' }
   if ($connection -eq 'outbound' -and -not $record.linked) { $problems += 'its agent link is down: ...' }
   ```

8. **De status.** `ConvertTo-NexusNodeStatus` leest `Health`, `LastSeen`, `Connection`, ... van de `PlatformNode`,
   neemt de `Problem`-lijst van de connector over, en voegt zijn eigen algemene problemen toe. De naam van het
   platform komt uit `-Platform`, zodat de zin "not registered in NexusInfra" voor NexusInfra niet verandert.
9. **Verwijderen.** `Invoke-NexusHostRemoval` zoekt de node met `GetNodes` (op `Name`) en verwijdert hem met
   `RemoveNode` en zijn `Id`. Weigert NexusInfra (`409`), dan gooit de connector een fout met id
   `NexusFleet.NodeInUse`:

   ```powershell
   throw [System.Management.Automation.ErrorRecord]::new($refused, 'NexusFleet.NodeInUse', 'ResourceBusy', $Context.Id)
   ```

   `Invoke-NexusHostRemoval` herkent die id (`$caught.FullyQualifiedErrorId -like 'NexusFleet.NodeInUse*'`) en laat
   de host met rust.

10. **Verbinden.** `Connect-NexusFleet` neemt het platform uit `-Platform` of uit de config, en stopt met
    `NexusFleet.PlatformMismatch` als die twee verschillen. Daarna doet het wat voor elk platform hetzelfde is (de
    standaardwaarden, de waarschuwing bij `http://`, de log) en laat het de controle van het token aan de connector:

    ```powershell
    $account = Invoke-NexusPlatformOperation -Name 'Connect' -Config $config -Platform $Platform -Context @{ Api = $api }
    ```

    De `Connect` van NexusInfra doet wat `Connect-NexusInfra` vroeger zelf deed (`GET /me`, `GET /users`,
    `GET /config`) en geeft `User`, `Role` en `Features` terug. `Connect-NexusInfra` is nu één regel:

    ```powershell
    Connect-NexusFleet -Platform 'NexusInfra' @PSBoundParameters
    ```

    `$PSBoundParameters` bevat de parameters die de gebruiker echt gaf (ook `-WhatIf`), en `@` geeft ze door.
11. **Servers.** `Get-NexusServer` roept alleen nog `GetServers` aan met de filters; het bladeren door de pagina's van
    `GET /deployments` zit in de connector. `Invoke-NexusFleetAction` vraagt nog zelf `ShouldProcess` en maakt de
    resultaten; `InvokeServerAction` stuurt de batches en geeft per server `Id`, `Name`, `Success`, `Status`, `Error`.
    Een platform zonder servers stopt met `NexusFleet.OperationNotSupported`.
12. **De preflight.** De zes controles die elke host nodig heeft (Reachable, SshAuth, OS, Sudo, DiskSpace, Docker)
    blijven in `Invoke-NexusHostPreflight`. De controles van NexusInfra (Broker, en AgentLink voor een outbound host)
    geeft de connector als lijst: per controle een `Name`, een `Test` (een shell-voorwaarde), de tekst bij slagen en
    falen, en de `Fix`-zin. De motor zet elke test op een eigen regel van het facts-script:

    ```powershell
    $script += "`nif $($check.Test) 2>/dev/null; then echo `"$key=yes`"; else echo `"$key=no`"; fi"
    ```

    en kijkt daarna of de host `yes` antwoordde. Een controle zonder `Test` (bv. "het control plane kent de agent
    link niet") faalt altijd. Een platform zonder `GetHostChecks` heeft gewoon geen extra controles.

13. **De agent van het platform.** Status en verwijderen kijken op de host naar de agent-container, zonder de stappen
    van het platform. Welke container dat is, staat in de sectie die de connector noemt:

    ```powershell
    Register-NexusConnector -Name 'Portainer' ... -AgentSection 'PortainerAgent' ...
    $agent = Get-NexusAgentConfig -Config $Config     # $Config['PortainerAgent'] bij Portainer
    ```

    Een config zonder `Platform` (in een paar oudere tests) gebruikt nog `Agent`; daarom staat er in
    `Get-NexusHostStatus` eerst `$agent = $Config.Agent` en pas daarna, als er een platform is, `Get-NexusAgentConfig`.
14. **De geheimen van het platform (K28).** `Install-NexusNode` weet niet meer welke geheimen een agent nodig heeft. Hij
    geeft door wat meegegeven is, en de connector zoekt de rest:

    ```powershell
    $given = @{}
    foreach ($key in 'RabbitMqUrl', 'InternalApiToken', 'AgentSecret') {
        if ($PSBoundParameters.ContainsKey($key)) { $given[$key] = $PSBoundParameters[$key] }
    }
    $secrets = Invoke-NexusPlatformOperation -Name 'GetSecrets' -Config $config -Context @{ Given = $given }
    ```

    NexusInfra's `GetSecrets` roept `Get-NexusAgentSecret` en `Assert-NexusBrokerUrl` aan, zoals de cmdlet vroeger zelf
    deed. Die van Portainer geeft `@{ AgentSecret = ... }`: meegegeven, of opgeslagen met
    `Set-NexusAgentSecret -AgentSecret`. Het logboek verbergt elk geheim dat terugkomt (`$secrets.Values`).
15. **Een andere API (K27).** Portainer wil de sleutel niet als bearer-token maar in de header `X-API-Key`.
    `Invoke-NexusApi` blijft de enige functie die een API aanroept; ze kreeg `-TokenHeader`:

    ```powershell
    if ($TokenHeader) {
        $request.Headers = @{ $TokenHeader = [System.Net.NetworkCredential]::new('', $Token).Password }
    }
    else {
        $request.Authentication = 'Bearer'
        $request.Token = $Token
    }
    ```

    De connector roept Portainer alleen aan via `Invoke-NexusPortainerApi`, die `-TokenHeader 'X-API-Key'` en
    `-Platform 'Portainer'` invult. `-Form` stuurt een multipart-formulier: zo wil Portainer een environment aanmaken.
16. **De stappen van Portainer.** Een host wordt een *agent-environment*:
    - `PortainerAgent` (20) start `portainer/agent` met poort 9001, de Docker-socket, de map met volumes, een
      herstartbeleid, en het `AGENT_SECRET` in een env-bestand (mode 600, over stdin). De `Test` leest van het geheim
      alleen óf het gezet is: `grep -q '^AGENT_SECRET='`. Net als bij NexusInfra blijft de oude agent bewaard tot alles
      gelukt is (K26).
    - `RegisterEnvironment` (25) maakt de environment aan met `POST /endpoints` (`EndpointCreationType = 2`,
      `URL = tcp://<adres>:9001`). Portainer belt de agent tijdens het aanmaken; daarom komt de agent eerst. Een
      environment met een ander adres krijgt `PUT`; de rollback zet het oude adres terug, of verwijdert wat deze run
      maakte.
    - `VerifyEnvironmentUp` (45) vraagt Portainer om nu te kijken (`POST /endpoints/<id>/snapshot`) en leest dan de
      status: 1 is up. Uit zichzelf kijkt Portainer maar om de paar minuten.
17. **Geen vragen als alles gegeven is (#181).** `tests/NoPrompt.Tests.ps1` zoekt in de syntaxboom van elk bestand in
    `src/` naar `Read-Host` (alleen `Read-NexusAnswer` mag het) en roept elke geëxporteerde cmdlet aan met al zijn
    parameters, met `Read-NexusAnswer` vervangen door een mock die de test laat falen. Komt er een cmdlet bij, dan
    faalt de test tot hij in de tabel staat.

## 4. Waarom zo

- **Hetzelfde patroon als de stappen.** De stappen melden zich al aan in een register (K6, `Register-NexusStep`).
  Een connector doet hetzelfde. Een platform toevoegen is dus een map toevoegen, zoals een stap toevoegen een bestand
  toevoegen is. Het alternatief, `if ($platform -eq ...)` in elke functie, zou bij elk nieuw platform alle bestanden
  raken.
- **Een map per platform in de module, geen aparte module per platform.** Dat laatste (zoals SecretManagement met
  zijn extensies) is meer publicatie- en versiewerk voor twee platformen; de map kan later nog een module worden.
- **Geen config-sleutel verhuist.** `Api`, `Agent`, `Broker` blijven waar ze staan, zodat geen enkel lokaal
  configbestand breekt. De connector zegt alleen welke secties van hem zijn.
- **Operaties als scriptblokken in een hashtable**, net zoals een stap zijn `Test`, `Apply` en `Rollback` meegeeft.
  Het alternatief, een functie per platform met een vaste naam (`Get-NexusInfraNode`, `Get-PortainerNode`) en die
  naam opbouwen uit de config, is moeilijker te volgen en te testen.
- **`PlatformNode` met algemene velden en een `Problem`-lijst (K17, door Tom bevestigd op 2026-12-13).** Zo leest de status nergens nog een
  veldnaam van NexusInfra. Verworpen: alles in `Raw` laten en daar de NexusInfra-namen lezen (dan blijft de motor
  NexusInfra kennen), of elke connector zijn eigen statusobject laten maken (dan schrijft elk platform dezelfde
  logica opnieuw).
- **`-Platform` moet gelijk zijn aan de config (K18, door Tom bevestigd op 2026-12-13).** Anders kiezen sessie en config elk een deel van
  het platform. Verworpen: het platform uit de sessie laten komen in elke cmdlet.
- **`ShouldProcess` blijft in de cmdlet.** Een operatie draait soms in een andere runspace en weet niets van
  `-WhatIf`; daarom beslist de cmdlet eerst, en roept hij de operatie alleen aan als er echt iets moet gebeuren.
- **Een `Test` als tekst, niet als scriptblok.** De test moet op de host draaien, in hetzelfde ssh-script als de andere
  feiten (één verbinding). Daarom geeft de connector een stukje shell, en controleert hij zelf dat er alleen
  gevalideerde waarden in staan (een hostnaam die aan een strikt patroon voldoet).
- **Een fout-id in plaats van een tekst.** `Remove-NexusNode` moet weten dat het platform weigerde, niet hoe het
  platform dat zegt. Een fout-id (`NexusFleet.NodeInUse`) is voor elk platform dezelfde.
- **Eén `Api`-sectie, de server van het gekozen platform (K27, voorstel).** Zo blijven `Connect-NexusFleet` en de sessie
  zoals ze zijn. Verworpen: een `PortainerApi`-sectie, want dan moet elke cmdlet weten welke sectie bij welk platform
  hoort.
- **De sleutel in een header via `Invoke-NexusApi`, niet in een tweede API-functie (K27).** Anders bestaan de
  time-outs, retries en foutcodes twee keer.
- **`GetSecrets` als operatie (K28, voorstel).** Verworpen: `if ($config.Platform -eq 'Portainer')` in
  `Install-NexusNode`; dan raakt elk nieuw platform de cmdlets.
- **Een container als server, met id `<environment>:<container>` (K29, voorstel).** Een actie moet weten naar welke
  environment ze moet. Verworpen: een Portainer-stack als server (een stack kan meerdere containers zijn).
- **Eerst verhuizen, gedrag niet veranderen.** In deze stap gebeurt voor NexusInfra precies hetzelfde als ervoor:
  dezelfde stappen, in dezelfde volgorde. De bestaande tests en de demo in CI moeten ongewijzigd groen blijven.

## 5. PowerShell-concepten

- **Dot-sourcing** (een script in de huidige scope laden): https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_scripts#script-scope-and-dot-sourcing
- **`$script:`-variabelen** (één register voor de hele module): https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_scopes
- **`Get-ChildItem -Recurse`**: https://learn.microsoft.com/powershell/module/microsoft.powershell.management/get-childitem
- **`ThrowTerminatingError` met een fout-id**: https://learn.microsoft.com/dotnet/api/system.management.automation.cmdlet.throwterminatingerror
- **`ValidatePattern`**: https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_functions_advanced_parameters#validatepattern-validation-attribute
- **Scriptblokken en de aanroepoperator `&`**: https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_script_blocks
- **`Hashtable.Clone()`** (een ondiepe kopie, zodat de hashtable van de aanroeper niet verandert): https://learn.microsoft.com/dotnet/api/system.collections.hashtable.clone
- **`throw` met een `ErrorRecord`** (de fout-id blijft behouden): https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_throw
- **`FullyQualifiedErrorId`**: https://learn.microsoft.com/dotnet/api/system.management.automation.errorrecord.fullyqualifiederrorid
- **`$PSBoundParameters` en splatting (`@`)**: https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_splatting
- **`SuppressMessageAttribute`** (een PSScriptAnalyzer-regel bewust uitzetten, met een reden): https://learn.microsoft.com/powershell/utility-modules/psscriptanalyzer/overview#suppressing-rules
- **Pester `Mock -ModuleName`** (een mock die ook geldt voor code in de module, zoals de scriptblokken van een connector): https://pester.dev/docs/usage/mocking

- **Parametersets** (`Set-NexusAgentSecret`: ofwel de drie NexusInfra-parameters, ofwel `-AgentSecret`): https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_parameter_sets
- **`Invoke-RestMethod -Headers` en `-Form`** (een eigen header, een multipart-formulier): https://learn.microsoft.com/powershell/module/microsoft.powershell.utility/invoke-restmethod
- **`BeforeDiscovery`** (de lijst van testgevallen bestaat al vóór Pester de tests uitvoert): https://pester.dev/docs/usage/data-driven-tests
- **De syntaxboom (`[System.Management.Automation.Language.Parser]::ParseFile`, `FindAll`)**: https://learn.microsoft.com/dotnet/api/system.management.automation.language.parser

## 6. Zelf proberen

```powershell
$m = Import-Module ./NexusFleet.psd1 -Force -PassThru
& $m { Get-NexusConnector }                                     # de platformen die NexusFleet kent
& $m { Get-NexusStep -Connector 'NexusInfra' } | Select-Object Order, Name, Connector
& $m { Get-NexusStep -Connector 'Bestaatniet' }                  # NexusFleet.UnknownPlatform, met de lijst
& $m { (Get-NexusConnector -Name 'NexusInfra').Operation.Keys }  # GetNodes, RemoveNode
Connect-NexusFleet -Platform NexusInfra -BaseUrl http://localhost:9400 -Token (Read-Host -AsSecureString)
Connect-NexusFleet -Platform Bestaatniet                          # NexusFleet.PlatformMismatch
& $m { Invoke-NexusPlatformOperation -Name GetNodes -Config (Get-NexusConfig) -Context @{ Session = (Get-NexusSession) } }
Get-NexusServer | Select-Object -First 3                         # via GetServers
Invoke-Pester -Path ./tests/core/Register-NexusConnector.Tests.ps1, ./tests/core/Invoke-NexusPlatformOperation.Tests.ps1, ./tests/connectors -Output Detailed

# Portainer: de stappen, de operaties, en de sectie van de agent
& $m { Get-NexusStep -Connector 'Portainer' } | Select-Object Order, Name
& $m { (Get-NexusConnector -Name 'Portainer').Operation.Keys }
& $m { $c = Get-NexusConfig; $c.Platform = 'Portainer'; (Get-NexusAgentConfig -Config $c).ContainerName }   # portainer_agent
Invoke-Pester -Path ./tests/connectors/Portainer, ./tests/NoPrompt.Tests.ps1 -Output Detailed

# Portainer echt: het Portainer-lab (uitleg in portainer-lab.md)
./lab/portainer-lab/Start-PortainerLab.ps1
./tools/Invoke-NexusTests.ps1 -Suite Portainer
./lab/demo/Invoke-NexusLabDemo.ps1 -Platform Portainer
./lab/portainer-lab/Start-PortainerLab.ps1 -Remove

# Zien falen: zonder -InternalApiToken vraagt Set-NexusAgentSecret het token (in de test faalt dat)
Set-NexusAgentSecret -BrokerUser nexusinfra -BrokerPassword (Read-Host -AsSecureString)
```

## 7. Controlevragen

1. Wat is een connector, en wat hoort er wél en niet in?
2. Hoe weet `Install-NexusNode` welke stappen hij moet draaien en welke geheimen de agent nodig heeft, en hoe weet
   `Get-NexusFleetStatus` aan welk platform hij de nodes vraagt?
3. Wat moest er allemaal bij om Portainer te ondersteunen, en welke cmdlets bleven daarbij ongewijzigd?
4. Waarom komt bij Portainer de agent vóór de registratie, en bij NexusInfra erna?
5. Hoe bewijst `tests/NoPrompt.Tests.ps1` dat een ander programma NexusFleet kan aanroepen zonder dat er iets gevraagd
   wordt, en waarom is `Start-NexusFleetSetup` de uitzondering?
