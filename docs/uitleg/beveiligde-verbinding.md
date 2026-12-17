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
