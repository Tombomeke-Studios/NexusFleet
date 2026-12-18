> Uitleg gegenereerd met Claude Code als studiemateriaal. Niet mijn leerlogboek.

# Beveiligde verbinding: de agent-proxy

## Wat het doet

De agent op een node luistert op poort 9100 met gewone HTTP. Docker zet die poort open voor iedereen op het netwerk,
en een firewall op de host (`ufw`) houdt dat niet tegen. Met de agent-proxy aan luistert de agent alleen nog op de host
zelf (`127.0.0.1`), en staat er een kleine webserver (Caddy) voor die alleen het adres van de orchestrator doorlaat.
Elke andere verbinding wordt meteen dichtgedaan.

## Waar het staat

| Wat | Bestand |
|---|---|
| De keuze en wat verworpen werd | `docs/ontwerpkeuzes.md`, K33 (en K34/K35 voor TLS en de broker) |
| De instellingen | `config/nexusinfra.psd1`: `Agent.Proxy` (`Enabled`, `Image`, `ContainerName`, `Port`, `AllowFrom`, `ConfigFile`) |
| De controle van de instellingen | `src/utils/Get-NexusConfig.ps1` (regels) en `src/utils/Test-NexusAddressRange.ps1` |
| De Caddyfile en zijn hash | `src/utils/ConvertTo-NexusCaddyfile.ps1`, `src/utils/Get-NexusAgentProxyHash.ps1` |
| De poort in de agent-URL | `src/utils/Get-NexusAgentPort.ps1`, gebruikt door `Import-NexusInventory`, `Add-NexusNode` en de setup |
| De agent alleen op `127.0.0.1` | `src/connectors/NexusInfra/AgentContainer.ps1` |
| De stap zelf (Order 35) | `src/connectors/NexusInfra/AgentProxy.ps1` |
| Opruimen bij uitschrijven | `src/core/Invoke-NexusHostRemoval.ps1` |
| Tests | `tests/connectors/NexusInfra/AgentProxy.Tests.ps1`, de context "the agent proxy (K33)" in `tests/core/Invoke-NexusHostInstall.Tests.ps1`, `tests/core/FakeFleet.ps1` |

## Hoe het werkt

1. **De config.** `Agent.Proxy.Enabled` staat standaard op `$false`. Wie hem aanzet, moet in `AllowFrom` minstens één
   adres zetten; anders weigert `Get-NexusConfig` de config:

   ```powershell
   if ($proxy.Enabled -eq $true -and @($proxy.AllowFrom).Count -eq 0) {
       $problems.Add("Agent.Proxy.AllowFrom must name at least one address ...")
   }
   ```

   Elk adres gaat later in een bestand op de host, dus `Test-NexusAddressRange` laat alleen één IP-adres of één
   CIDR-bereik door (geen namen, geen spaties).

   Een detail: de lus die de regels controleert, haalde een waarde vroeger op met `$value = if (...) { $value[$part] }`.
   De uitvoer van een `if` maakt van een lege lijst `@()` niets (`$null`), en dan leek `AllowFrom = @()` "ontbrekend".
   Nu is het een gewone toekenning, en `ContainsKey` zegt of de sleutel er is.

2. **De agent-URL.** De orchestrator moet nu de proxy bellen, niet de agent. `Get-NexusAgentPort` geeft daarom
   `Agent.Proxy.Port` (9101) als de proxy aan staat, anders `Agent.Port` (9100). De inventaris maakt daarmee de
   standaard-`agentUrl` `http://<adres>:9101`.

3. **AgentContainer (30).** Met de proxy aan publiceert de agent zijn poort alleen op de host zelf:

   ```powershell
   $publish = "-p $($agent.Port):$($agent.Port)"
   if ($agent.Proxy.Enabled) {
       $publish = "-p 127.0.0.1:$($agent.Port):$($agent.Port)"
   }
   ```

   De Test vraagt Docker nu ook op welk adres de poort gepubliceerd is, met `docker port` (regels als
   `9100/tcp -> 127.0.0.1:9100`). Met de proxy aan moeten alle regels `127.0.0.1` noemen; met de proxy uit mag dat
   juist niet. Klopt `AGENT_URL` of de poort niet meer, dan maakt de stap de agent opnieuw.

   Eerst stond dit in de `docker inspect --format`-template als `{{.HostIp}}`. In het lab faalde daardoor de hele
   template (in Docker's eigen types heet het veld `HostIP`, alleen in de JSON `HostIp`), en zag de Test geen enkele
   instelling meer: elke tweede run maakte de agent opnieuw. `docker port` hangt niet af van zo'n veldnaam.

4. **AgentProxy (35).** De Test vraagt de host in één ssh-oproep: bestaat de container, draait hij, welk image, welk
   herstartbeleid, welk netwerk, met welke Caddyfile werd hij gestart (een label), en wat is de SHA-256 van de
   Caddyfile op de host (`sha256sum`). NexusFleet rekent dezelfde hash zelf uit (`Get-NexusAgentProxyHash`) en
   vergelijkt. Een andere allowlist geeft een andere Caddyfile, dus een andere hash, dus een nieuwe proxy.

   De Apply schrijft de Caddyfile met een "heredoc" met een aanhalingsteken rond het eindwoord, zodat bash er niets aan
   verandert, en start Caddy op het netwerk van de host:

   ```bash
   sudo -n tee '/etc/nexusinfra/agent-proxy/Caddyfile' >/dev/null <<'NEXUSFLEET_CADDYFILE'
   ...
   NEXUSFLEET_CADDYFILE
   sudo -n docker run -d --name 'nexusfleet-agent-proxy' --restart 'unless-stopped' --network host --label 'nexusfleet.caddyfile=<hash>' ...
   ```

   De Caddyfile zelf is kort:

   ```
   http://:9101 {
       @denied not remote_ip 10.0.0.2
       abort @denied
       reverse_proxy 127.0.0.1:9100
   }
   ```

   Een verbinding van een adres dat niet in de lijst staat, wordt afgebroken (`abort`); de rest gaat naar de agent.

5. **Terugdraaien (K26).** Draait er al een proxy, dan stopt Apply hem en hernoemt hem naar
   `nexusfleet-agent-proxy-previous`; zijn Caddyfile wordt `Caddyfile.previous`. Faalt een latere stap (bijvoorbeeld
   AgentReachable, omdat de orchestrator niet in de allowlist staat), dan zet Rollback beide terug en start de oude
   proxy. Lukt alles, dan ruimt Complete ze op. De foutmelding van AgentReachable noemt dan de poort van de proxy
   (`Get-NexusAgentPort`: 9101, niet 9100) en vraagt of het adres van de orchestrator in `Agent.Proxy.AllowFrom`
   staat (#281).

6. **Uitzetten.** Staat de proxy uit (of is de host `outbound`) en draait er nog een, dan is de Test niet in orde en
   haalt Apply hem weg. `Remove-NexusNode` verwijdert de proxy en zijn Caddyfile samen met de agent.

7. **TLS naar de broker (K35).** Met `Broker.Tls = $true` bouwt `ConvertTo-NexusBrokerUrl` de URL met `amqps://`
   in plaats van `amqp://` (de schakelaar `-Tls`). De `.env`-lezer gebruikt dan `Broker.Port` uit de config en niet
   `BROKER_PORT` uit de `.env`, want dat is de gewone poort. De broker van de NexusInfra-bundel heeft geen TLS, dus dit
   staat standaard uit.

## Waarom zo

- **Caddy op een eigen poort (9101), niet op 9100.** Bij aan- en uitzetten zouden de oude agent en de nieuwe proxy (of
  omgekeerd) even dezelfde poort willen, en dan mislukt een stap. Met een eigen poort kan het in beide richtingen; de
  `agentUrl` verandert, en de bestaande stappen passen die al aan.
- **Op het netwerk van de host (`--network host`).** Dan publiceert Docker de poort van Caddy niet, dus geldt `ufw` er
  wel voor, en ziet Caddy het echte adres van wie verbindt.
- **Verworpen: iptables-regels in `DOCKER-USER`.** Ze blijven niet bewaard na een herstart zonder extra pakket, botsen
  met regels die al op de host staan, en zijn moeilijk te testen en terug te draaien.
- **Verworpen: de poort alleen op het LAN-adres publiceren.** Dat beperkt het netwerk, niet de afzender.
- **Geen TLS (nog).** De orchestrator controleert certificaten tegen de publieke CA's van Node; een eigen certificaat
  vraagt dat de orchestrator onze CA vertrouwt (K34). Dat is een keuze voor Tom.

## PowerShell-concepten

- **Hashtable `ContainsKey`**: of een sleutel bestaat, los van zijn waarde.
  <https://learn.microsoft.com/dotnet/api/system.collections.hashtable.containskey>
- **Uitvoer van een `if` toekennen**: de uitvoer gaat door de pipeline, die een lege lijst "uitrolt" tot niets.
  <https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_pipelines>
- **SHA-256 in .NET**: `[System.Security.Cryptography.SHA256]::HashData($bytes)` en `[Convert]::ToHexString()`.
  <https://learn.microsoft.com/dotnet/api/system.security.cryptography.sha256.hashdata>
- **Here-strings** (`@" ... "@`): tekst over meerdere regels, met `$variabelen` erin; een `` ` `` voor `$` laat bash
  de `$` zien. <https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_quoting_rules>
- **Pester `Mock` en `Should -Invoke -ParameterFilter`**: de ssh-oproep vervangen en nakijken welk commando er zou
  gaan. <https://pester.dev/docs/usage/mocking>
- **De nep-fleet**: een hashtable die doet alsof hij hosts en NexusInfra is, zodat de echte stappen twee keer kunnen
  draaien en kunnen falen (`tests/core/FakeFleet.ps1`).

## Zelf proberen

```powershell
Import-Module ./NexusFleet.psd1 -Force
# De Caddyfile die een host zou krijgen:
& (Get-Module NexusFleet) { ConvertTo-NexusCaddyfile -Port 9101 -TargetPort 9100 -AllowFrom '10.0.0.2', '192.168.1.0/24' }

# Aanzetten in je eigen config (gebruikersmap of config/nexusinfra.local.psd1):
#   @{ Agent = @{ Proxy = @{ Enabled = $true; AllowFrom = @('<adres van de orchestrator>') } } }
Import-NexusInventory | Install-NexusNode -WhatIf      # het plan: AgentContainer en AgentProxy "WouldApply"

# Zien falen: aan zonder allowlist
#   @{ Agent = @{ Proxy = @{ Enabled = $true } } }  ->  "Agent.Proxy.AllowFrom must name at least one address"

# De tests
Invoke-Pester ./tests/connectors/NexusInfra/AgentProxy.Tests.ps1, ./tests/core/Invoke-NexusHostInstall.Tests.ps1 -Output Detailed
```

Op een node, na de installatie: `curl http://<node>:9100/health` vanaf een andere machine wordt geweigerd, en
`curl http://<node>:9101/health` vanaf een adres buiten de allowlist krijgt geen antwoord.

## Controlevragen

1. Waarom houdt `ufw` op de host een poort die Docker publiceert niet tegen, en waarom geldt `ufw` wel voor de poort
   van Caddy?
2. Waarom luistert de proxy op 9101 en niet op 9100, en welk gevolg heeft dat voor de `agentUrl` van een node?
3. Hoe weet de Test van AgentProxy dat de allowlist in de config veranderd is, zonder de Caddyfile terug te lezen?
4. Wat gebeurt er met een proxy die al draaide, als AgentReachable na de proxy-stap faalt?
5. Waarom gebruikt de `.env`-lezer met `Broker.Tls` de poort uit de config, en niet `BROKER_PORT`?
6. Waarom werd `AllowFrom = @()` als "ontbrekend" gemeld voor de lus in `Get-NexusConfig` aangepast werd?

---

# Een broker-gebruiker per node (K45, K46)

## Wat het doet

Zonder deze schakelaar gebruikt elke agent dezelfde RabbitMQ-gebruiker uit de `.env` van NexusInfra. Met
`Broker.PerNodeUser = $true` krijgt elke node een eigen gebruiker, `nexusfleet-<node>`, met een eigen willekeurig
wachtwoord en alleen de rechten die een agent nodig heeft. `Remove-NexusNode` verwijdert die gebruiker weer, zodat de
toegang van één node meteen ingetrokken is.

## Waar het staat

| Wat | Bestand |
|---|---|
| De keuze, wat verworpen werd, en wat het niet oplost | `docs/ontwerpkeuzes.md`, K45 en K46 (en K35 voor de opties) |
| De instellingen | `config/nexusinfra.psd1`: `Broker.PerNodeUser`, `Broker.ContainerName`, en `ControlPlane` (Host, User, Port, KeyFile) |
| De controle: aan zonder control plane wordt geweigerd | `src/utils/Get-NexusConfig.ps1` |
| `rabbitmqctl` over ssh, met een `Fix:` per fout | `src/connectors/NexusInfra/Invoke-NexusBrokerCommand.ps1` |
| Bestaat de gebruiker, en met welke rechten? | `src/connectors/NexusInfra/Get-NexusBrokerUser.ps1` (`Get-NexusBrokerUser`, `Get-NexusBrokerUserName`) |
| De rechten van een agent | `src/connectors/NexusInfra/Get-NexusBrokerPermission.ps1` |
| De stap (Order 26) | `src/connectors/NexusInfra/BrokerUser.ps1` |
| De agent krijgt de nieuwe URL | `src/connectors/NexusInfra/AgentContainer.ps1` (`State.BrokerUrl`, `State.BrokerUrlChanging`) |
| Een stap met een schakelaar | `src/core/Register-NexusStep.ps1` (`-Switch`), `src/core/Get-NexusStep.ps1` (`-Config`) |
| Preflight-check `BrokerUsers` en intrekken (`RemoveNodeAccess`) | `src/connectors/NexusInfra/Connector.ps1`, `src/core/Invoke-NexusHostRemoval.ps1` |
| De control plane in het lab | `lab/node-lab/control-plane/Dockerfile`, `lab/node-lab/docker-compose.yml` |
| Tests | `tests/connectors/NexusInfra/Invoke-NexusBrokerCommand.Tests.ps1`, `Get-NexusBrokerUser.Tests.ps1`, de context "a broker user per node (K45)" in `tests/core/Invoke-NexusHostInstall.Tests.ps1` en `Invoke-NexusHostRemoval.Tests.ps1`, de nep-broker in `tests/core/FakeFleet.ps1`, en `tests/public/Install-NexusNode.BrokerUser.Integration.Tests.ps1` (echt, in CI) |

## Hoe het werkt

1. **De stap draait alleen met de schakelaar.** `BrokerUser.ps1` registreert zich met `-Switch 'Broker.PerNodeUser'`.
   `Get-NexusStep -Config $config` laat hem weg als die waarde niet `$true` is:

   ```powershell
   $section, $key = $_.Switch -split '\.', 2
   $Config[$section] -and $Config[$section][$key] -eq $true
   ```

2. **De broker bereiken.** `Invoke-NexusBrokerCommand` logt in op de control plane (`ControlPlane`) en zet voor je
   eigen regels een stukje shell: kan deze gebruiker `docker` gebruiken, anders `sudo -n docker`, anders exit 90;
   bestaat de broker-container, anders exit 91. Daarna twee shell-functies:

   ```bash
   rmq() { $d exec "$c" rabbitmqctl -q "$@"; }
   rmq_in() { $d exec -i "$c" rabbitmqctl -q "$@"; }
   ```

   PowerShell maakt van exit 255 / 90 / 91 / iets anders een fout met een eigen id en een `Fix:`-zin.

3. **De Test.** Hij vraagt de broker `list_users` en `list_user_permissions` (als JSON, gescheiden door een regel
   `--nexusfleet--`) en leest op de host met `sudo -n sed` welke broker-URL in het env-bestand van de agent staat. In
   orde als de gebruiker bestaat, precies de juiste rechten heeft, en de agent hem gebruikt. Gebruikt de agent hem al,
   dan bewaart de Test die URL in `State.BrokerUrl`, zodat AgentContainer hem later hergebruikt.

4. **Apply.** Heeft de agent nog geen wachtwoord voor deze gebruiker, dan maakt Apply er een:

   ```powershell
   $password = [Convert]::ToHexString([System.Security.Cryptography.RandomNumberGenerator]::GetBytes(24)).ToLower()
   ```

   Dat gaat op stdin naar de control plane; het script leest het in `$password` en geeft het met `printf` (ingebouwd in
   bash, dus niet in de proceslijst) aan `rmq_in add_user` (of `change_password` als de gebruiker al bestond). Daarna
   altijd `set_permissions` met de drie reguliere expressies van `Get-NexusBrokerPermission`. De nieuwe URL (dezelfde
   broker als de gedeelde URL, een andere gebruiker) komt in `State.BrokerUrl`, en `State.BrokerUrlChanging` zegt
   AgentContainer dat de agent opnieuw moet starten.

5. **AgentContainer** schrijft `State.BrokerUrl` (als die er is) in plaats van de gedeelde URL in het env-bestand,
   over stdin, zoals altijd.

6. **Rollback** verwijdert de gebruiker alleen als deze run hem maakte (`State.BrokerUserCreated`).

7. **Intrekken.** `Invoke-NexusHostRemoval` roept na het afmelden van de node de platform-operatie `RemoveNodeAccess`
   aan, vóór de agent weg gaat. NexusInfra's versie doet `rmq delete_user`. Het resultaat zegt `BrokerUser Removed`.

## Waarom zo

- **`rabbitmqctl` over ssh (optie A), niet de Management API (optie B).** De bundel van NexusInfra publiceert de API
  niet; B vroeg een wijziging in NexusInfra en een ssh-tunnel. A gebruikt de ssh-verbinding die K23 al had.
- **De broker is de bron van waarheid.** NexusFleet bewaart geen wachtwoorden: wat er is, vraagt de Test aan de broker
  en aan het env-bestand op de node. Verworpen: het wachtwoord ook lokaal bewaren (een kopie die uit de pas kan lopen).
- **Een eigen stap, niet in AgentContainer.** Een eigen Test, een eigen regel in het plan en een eigen rollback.
- **Een schakelaar op de stap (`-Switch`), niet "in orde als uit".** Anders zou elk resultaat een stap `BrokerUser`
  tonen die niets doet, en veranderden alle bestaande tests en de demo.
- **De rechten zo smal als de agent toelaat.** De agent declareert de gedeelde exchanges zelf, dus heeft hij daarop
  configure nodig; maar andermans queue matcht geen enkele regex, dus hij kan die niet lezen of verwijderen.
- **Eerlijk:** opdrachten gaan naar elke node (NexusInfra #604), dus een node ziet ze nog in zijn eigen queue; en het
  gedeelde `INTERNAL_API_TOKEN` blijft tot NexusFleet het token per node van NexusInfra #602 gebruikt (#299).

## PowerShell-concepten

- **`RandomNumberGenerator.GetBytes`**: cryptografisch willekeurige bytes, voor een wachtwoord (niet `Get-Random`).
  <https://learn.microsoft.com/dotnet/api/system.security.cryptography.randomnumbergenerator.getbytes>
- **`ConvertFrom-Json`** op een JSON-lijst geeft elk element apart door de pipeline; met `@(...)` blijft het een lijst.
  <https://learn.microsoft.com/powershell/module/microsoft.powershell.utility/convertfrom-json>
- **`-split` met een maximum** (`-split '--nexusfleet--', 2`): in precies twee delen knippen.
  <https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_split>
- **`$PSCmdlet.ThrowTerminatingError` met een `ErrorRecord`**: een fout met een eigen id (`NexusFleet.ControlPlaneUnreachable`)
  die een test met `Should -Throw -ErrorId` kan nakijken.
  <https://learn.microsoft.com/dotnet/api/system.management.automation.cmdlet.throwterminatingerror>
- **`"$($userName):*"`**: in een string moet een variabele vóór een `:` tussen `$( )`, anders leest PowerShell
  `$userName:` als een schijf-variabele. <https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_quoting_rules>
- **Pester `Mock` met `$PesterBoundParameters`**: de nep-broker krijgt het wachtwoord (`-Secret`) alleen als het
  meegegeven werd. <https://pester.dev/docs/usage/mocking>

## Zelf proberen

```powershell
Import-Module ./NexusFleet.psd1 -Force
# De rechten die een agent krijgt:
& (Get-Module NexusFleet) { Get-NexusBrokerPermission -NodeName 'node-web01' }

# In het node-lab (./lab/node-lab/Start-NodeLab.ps1): de echte test, met de schakelaar aan
Invoke-Pester ./tests/public/Install-NexusNode.BrokerUser.Integration.Tests.ps1 -TagFilter Integration -Output Detailed

# Aanzetten in je eigen config:
#   @{ Broker = @{ PerNodeUser = $true }; ControlPlane = @{ Host = '<control plane>'; User = '<gebruiker>' } }
Import-NexusInventory | Install-NexusNode -WhatIf    # het plan: BrokerUser en AgentContainer "WouldApply"

# Zien falen: aan zonder ControlPlane.Host
#   -> "Broker.PerNodeUser needs ControlPlane.Host and ControlPlane.User"

# De unit-tests
Invoke-Pester ./tests/connectors/NexusInfra, ./tests/core/Invoke-NexusHostInstall.Tests.ps1 -Output Detailed
```

## Controlevragen

1. Hoe komt het wachtwoord van een nieuwe broker-gebruiker in `rabbitmqctl` terecht zonder ooit op een opdrachtregel te
   staan, op deze computer of op de control plane?
2. Waarom kan een node met deze rechten de queue van een andere node niet lezen, waarom ziet hij toch elke opdracht,
   en waarom heeft hij configure-rechten op `finvault.events`?
3. Hoe weet de stap AgentContainer dat hij de agent opnieuw moet starten, terwijl zijn eigen Test de geheimen nooit ziet?
4. Waarom verwijdert de Rollback van BrokerUser alleen een gebruiker die deze run maakte, en geen nieuw wachtwoord
   terugzet?
5. Waarom verwijdert `Remove-NexusNode` de broker-gebruiker vóór de agent, en wat blijft er na het verwijderen nog
   gedeeld tussen de nodes?
