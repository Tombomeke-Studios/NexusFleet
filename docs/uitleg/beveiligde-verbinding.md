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

# Deel 2: TLS naar de agent-proxy (K34)

## Wat het doet

Met de proxy van deel 1 komt alleen de orchestrator bij de agent, maar wat hij stuurt (met het `INTERNAL_API_TOKEN`
erin) is nog leesbaar op het netwerk. Met `Agent.Proxy.Tls.Enabled` spreekt de proxy alleen nog `https`. NexusFleet
heeft daarvoor één eigen certificaatautoriteit (CA) die voor elke node een certificaat tekent; de orchestrator krijgt
één keer het certificaat van die CA, zodat hij de nodes gelooft.

## Waar het staat

| Wat | Bestand |
|---|---|
| De keuzes en wat verworpen werd | `docs/ontwerpkeuzes.md`, K34 (TLS), K43 (de sleutel van de CA), K44 (sleuteltype en levensduur) |
| De instellingen | `config/nexusinfra.psd1`: `Agent.Proxy.Tls` (`Enabled`, `ValidDays`, `RenewDays`, `CertificateFile`, `KeyFile`); regels in `src/utils/Get-NexusConfig.ps1` |
| De CA maken en lezen | `src/utils/Get-NexusCertificateAuthority.ps1` |
| De sleutel van de CA bewaren en lezen | `src/utils/Save-NexusCaKey.ps1`, `src/utils/Get-NexusCaKey.ps1` |
| Een certificaat per node, en het controleren | `src/utils/New-NexusNodeCertificate.ps1`, `src/utils/Test-NexusNodeCertificate.ps1` |
| `https` in de agent-URL | `src/utils/Get-NexusAgentScheme.ps1`, `src/utils/ConvertTo-NexusHostList.ps1` (`-AgentScheme`) |
| De stap op de host | `src/connectors/NexusInfra/AgentProxy.ps1` (Test, Apply, Rollback, Complete) |
| De CA maken vóór de parallelle lus, en een `http://`-agentUrl weigeren | `src/public/Install-NexusNode.ps1` |
| Het CA-certificaat voor de orchestrator | `src/public/Export-NexusFleetCertificate.ps1`; de handleiding met `docker-compose.override.yml` in `docs/security.md` |
| Het lab en de test | `lab/node-lab/docker-compose.yml` (`NODE_EXTRA_CA_CERTS`), `tests/public/Install-NexusNode.Tls.Integration.Tests.ps1` |

## Hoe het werkt

1. **De CA, één keer.** `Install-NexusNode` roept vóór de parallelle lus `Get-NexusCertificateAuthority -Create` op. Is er
   nog geen CA, dan maakt die een sleutel en een certificaat met .NET:

   ```powershell
   $key = [System.Security.Cryptography.ECDsa]::Create([System.Security.Cryptography.ECCurve+NamedCurves]::nistP256)
   $request = [System.Security.Cryptography.X509Certificates.CertificateRequest]::new($nameBuilder.Build(), $key, [System.Security.Cryptography.HashAlgorithmName]::SHA256)
   $request.CertificateExtensions.Add([System.Security.Cryptography.X509Certificates.X509BasicConstraintsExtension]::new($true, $true, 0, $true))
   $certificate = $request.CreateSelfSigned($now.AddHours(-1), $now.AddYears($Years))
   ```

   Vóór de lus, omdat twee hosts tegelijk anders elk hun eigen CA zouden maken. Eerst wordt de sleutel bewaard
   (`Save-NexusCaKey`), dan pas het certificaat: zo blijft er nooit een certificaat zonder sleutel achter.
2. **De sleutel bewaren (K43).** Op Windows een `SecureString` met `Export-Clixml` (DPAPI). Op Linux en macOS eerst een
   leeg bestand, dan de rechten, dan pas de inhoud:

   ```powershell
   $null = New-Item -Path $file -ItemType File
   [System.IO.File]::SetUnixFileMode($file, [System.IO.UnixFileMode]'UserRead, UserWrite')
   Set-Content -LiteralPath $file -Value (...) -NoNewline
   ```

   `Get-NexusCaKey` weigert de sleutel als de groep of anderen hem mogen lezen (`-band` met hun bits).
3. **De Test van AgentProxy** laat de host het certificaat als één base64-regel afdrukken (het is publiek) en zeggen of
   de sleutel er is. Lokaal wordt het teruggelezen en gecontroleerd door `Test-NexusNodeCertificate`: een `X509Chain`
   met alleen onze CA als vertrouwde wortel, `MatchesHostname` voor het adres van de agentUrl, en het aantal dagen dat
   het nog geldig is. Daarnaast moet het label `nexusfleet.certificate` op de container de vingerafdruk (SHA-256) van
   dat certificaat zijn: dan serveert Caddy precies dat certificaat.
4. **Apply** maakt een nieuw certificaat en een nieuwe sleutel (`New-NexusNodeCertificate`), zet de sleutel bij de
   geheimen van de run (`Add-NexusLogSecret`), en stuurt beide als base64-regels over stdin. Het script leest ze eerst:

   ```bash
   IFS= read -r certificate
   IFS= read -r key
   ...
   sudo -n install -m 600 /dev/null '/etc/nexusinfra/agent-proxy/agent.key'
   printf '%s' "$key" | base64 -d | sudo -n tee '/etc/nexusinfra/agent-proxy/agent.key' >/dev/null
   ```

   `install -m 600 /dev/null` maakt een leeg bestand met mode 600, dus de sleutel is nooit leesbaar voor anderen.
   `printf` is een ingebouwd commando van bash: de sleutel staat nergens op een opdrachtregel. De Caddyfile krijgt
   `https://:9101` en `tls /etc/caddy/agent.crt /etc/caddy/agent.key`; beide bestanden worden read-only in de container
   gezet.
5. **Rollback en Complete** behandelen certificaat en sleutel zoals de Caddyfile: Apply zet ze opzij als `.previous`,
   Rollback zet ze terug, Complete ruimt ze op (K26).
6. **De orchestrator** gebruikt de gewone `fetch` van Node. Node gelooft een extra CA alleen via
   `NODE_EXTRA_CA_CERTS`. Dat zet de beheerder in een `docker-compose.override.yml`, met het bestand van
   `Export-NexusFleetCertificate` als volume. Het node-lab doet hetzelfde.

## Waarom zo

- **Een eigen CA, geen zelfondertekend certificaat per node:** dan zou de orchestrator elk certificaat apart moeten
  kennen. Nu kent hij er één, en elke nieuwe node werkt meteen. `NODE_TLS_REJECT_UNAUTHORIZED=0` werd verworpen: dat
  zet de controle van elk certificaat uit.
- **.NET in plaats van openssl:** werkt op elke pc met PowerShell 7, en de sleutel komt nooit op een opdrachtregel.
- **Een bestand met mode 600 op Linux en macOS** (K43) en niet SecretManagement: de CA is nodig bij elke installatie,
  ook onbewaakt, en een kluis vraagt een wachtwoord per sessie. NexusFleet bewaart zijn SSH-sleutel al zo.
- **Het adres van de agentUrl als SAN**, niet het ssh-adres: in het lab en achter een jump host verschillen die, en Node
  controleert het adres waarnaar hij verbindt.
- **Elke Apply een nieuw certificaat** (K44): eenvoudiger dan "het oude hergebruiken als het nog goed is".

## PowerShell-concepten

- **`CertificateRequest`**: maakt certificaten in .NET, ook zelf ondertekend.
  https://learn.microsoft.com/dotnet/api/system.security.cryptography.x509certificates.certificaterequest
- **`X509Chain` met `CustomRootTrust`**: controleert een certificaat tegen alleen de CA's die je zelf opgeeft.
  https://learn.microsoft.com/dotnet/api/system.security.cryptography.x509certificates.x509chainpolicy.customtruststore
- **`File.SetUnixFileMode`**: zet de rechten van een bestand zonder `chmod` aan te roepen.
  https://learn.microsoft.com/dotnet/api/system.io.file.setunixfilemode
- **`Export-Clixml` met een `SecureString`**: op Windows met DPAPI versleuteld.
  https://learn.microsoft.com/powershell/module/microsoft.powershell.utility/export-clixml
- **`-band`**: bitsgewijs "en", hier om te zien of een rechtenbit van de groep of anderen aan staat.
  https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_arithmetic_operators
- **`Mock` met `$Secret`** in de nep-fleet: de test leest de stdin-regels die naar de host zouden gaan.
  https://pester.dev/docs/usage/mocking

## Zelf proberen

```powershell
Import-Module ./NexusFleet.psd1 -Force
# Het certificaat van de CA (de CA wordt de eerste keer gemaakt in je gebruikersmap, map tls):
Export-NexusFleetCertificate -Path ./nexusfleet-ca.pem
# Een nodecertificaat bekijken zoals NexusFleet het maakt:
& (Get-Module NexusFleet) { (New-NexusNodeCertificate -Address '10.0.0.5' -ValidDays 365).CertificatePem }

# Zien falen: TLS aan zonder de proxy
#   @{ Agent = @{ Proxy = @{ Tls = @{ Enabled = $true } } } }  ->  "Agent.Proxy.Tls.Enabled needs Agent.Proxy.Enabled"
# Zien falen (Linux/macOS): de sleutel leesbaar maken voor anderen
#   chmod 644 ~/.config/nexusfleet/tls/nexusfleet-ca.key  ->  NexusFleet.CaKeyUnprotected

# De tests
Invoke-Pester -Path ./tests/utils/NexusCertificate.Tests.ps1, ./tests/connectors/NexusInfra/AgentProxy.Tests.ps1 -Output Detailed
```

## Controlevragen

1. Waarom maakt `Install-NexusNode` de CA vóór de parallelle lus, en niet de stap AgentProxy op elke host?
2. Waarom komt de sleutel van een node over stdin naar de host, en waarom eerst `install -m 600 /dev/null` en dan pas de
   inhoud?
3. Welke drie dingen controleert `Test-NexusNodeCertificate`, en waarom is "van deze CA" niet genoeg?
4. Waarom is het adres in het certificaat dat van de agentUrl, en niet het ssh-adres van de host?
5. Wat moet de beheerder op de NexusInfra-server doen voor de eerste installatie met TLS, en wat gebeurt er als hij het
   vergeet?
