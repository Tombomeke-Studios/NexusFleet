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

1. **De config.** `Agent.Proxy.Enabled` staat standaard op `$true` (K54). `AllowFrom` mag leeg blijven: dan leidt
   NexusFleet het adres van de NexusInfra-server zelf af (deel 5). Vul je het zelf in, dan geldt jouw lijst.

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
   `BROKER_PORT` uit de `.env`, want dat is de gewone poort. De broker van de NexusInfra-bundel heeft geen TLS; deel 4
   legt uit hoe hij die krijgt.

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

# De proxy staat al aan. Zelf bepalen wie erdoor mag (gebruikersmap of config/nexusinfra.local.psd1):
#   @{ Agent = @{ Proxy = @{ AllowFrom = @('<adres van de NexusInfra-server>') } } }
Import-NexusInventory | Install-NexusNode -WhatIf      # het plan: AgentContainer en AgentProxy "WouldApply"

# Zien falen: een naam in plaats van een adres in AllowFrom. Get-NexusConfig weigert de config.
#   @{ Agent = @{ Proxy = @{ AllowFrom = @('mijn-server') } } }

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
erin) is nog leesbaar op het netwerk. Met `Agent.Proxy.Tls.Enabled` spreekt de proxy alleen nog `https`. Die
staat op `'Auto'`: aan zodra NexusInfra het kan (deel 5). NexusFleet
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
#   @{ Agent = @{ Proxy = @{ Enabled = $false; Tls = @{ Enabled = $true } } } }  ->  "Agent.Proxy.Tls.Enabled needs Agent.Proxy.Enabled"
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

---

# Deel 3: een broker-gebruiker per node (K45, K46)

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
| De rechten van een agent, en ze zetten | `src/connectors/NexusInfra/Get-NexusBrokerPermission.ps1`, `Set-NexusBrokerPermission.ps1` |
| De hash van het wachtwoord | `src/connectors/NexusInfra/ConvertTo-NexusBrokerPasswordHash.ps1` |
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
   rmq() { timeout 60 $d exec "$c" rabbitmqctl -q "$@"; }
   rmq_import() { ... rabbitmqctl -q import_definitions "$f" ... }
   ```

   `rmq` draait één `rabbitmqctl`-opdracht; `rmq_import` schrijft één JSON-tekst in een bestand (mode 600) in de
   container (`mktemp`: elke host een eigen bestand, want hosts worden parallel geïnstalleerd, #319), laat `rabbitmqctl import_definitions` het lezen en verwijdert het meteen. `timeout 60`: een broker die
   niet antwoordt geeft een fout (exit 124) in plaats van een run die nooit eindigt. PowerShell maakt van exit 255 / 90 / 91 / iets anders een fout met een eigen id en een `Fix:`-zin.

3. **De Test.** Hij vraagt de broker `list_users`, `list_user_permissions` en `list_user_topic_permissions` (als JSON, gescheiden door een regel
   `--nexusfleet--`) en leest op de host met `sudo -n sed` welke broker-URL in het env-bestand van de agent staat. In
   orde als de gebruiker bestaat, precies de juiste rechten heeft, en de agent hem gebruikt. Gebruikt de agent hem al,
   dan bewaart de Test die URL in `State.BrokerUrl`, zodat AgentContainer hem later hergebruikt.

4. **Apply.** Heeft de agent nog geen wachtwoord voor deze gebruiker, dan maakt Apply er een:

   ```powershell
   $password = [Convert]::ToHexString([System.Security.Cryptography.RandomNumberGenerator]::GetBytes(24)).ToLower()
   ```

   Dat wachtwoord gaat **niet** naar de broker. `ConvertTo-NexusBrokerPasswordHash` maakt de hash die RabbitMQ zelf
   bewaart (4 willekeurige bytes "zout", dan SHA-256 van zout + wachtwoord, samen in Base64), en `rmq_import` geeft de
   broker een gebruiker met alleen die hash (`password_hash`, `rabbit_password_hashing_sha256`). Bestaat de gebruiker al,
   dan krijgt hij zo de nieuwe hash. Het wachtwoord zelf komt alleen in de URL van de agent. Daarna altijd de rechten van `Get-NexusBrokerPermission` (zie 8). De nieuwe URL (dezelfde
   broker als de gedeelde URL, een andere gebruiker) komt in `State.BrokerUrl`, en `State.BrokerUrlChanging` zegt
   AgentContainer dat de agent opnieuw moet starten.

5. **AgentContainer** schrijft `State.BrokerUrl` (als die er is) in plaats van de gedeelde URL in het env-bestand,
   over stdin, zoals altijd.

6. **Rollback** verwijdert de gebruiker alleen als deze run hem maakte (`State.BrokerUserCreated`). Bestond hij al, dan
   krijgt hij zijn oude rechten terug: de vorige agent kan met de nieuwe, smallere rechten niet werken.

7. **Intrekken.** `Invoke-NexusHostRemoval` roept na het afmelden van de node de platform-operatie `RemoveNodeAccess`
   aan, vóór de agent weg gaat. NexusInfra's versie doet `rmq delete_user` en verwijdert de queues van de node. Het
   resultaat zegt `BrokerUser Removed`.

8. **De rechten (K51).** RabbitMQ kent twee soorten. *Gewone* rechten zeggen welke queues en exchanges je mag maken
   (configure), waar je naartoe mag schrijven (write) en waaruit je mag lezen (read). *Topic*-rechten zeggen daarbovenop
   welke routing keys je mag gebruiken: het adres op een bericht, zoals `infra.server.start.node1`.

   Zegt NexusInfra in `GET /config` dat het `node-routing` kan, dan eindigt elk adres op de naam van de node. Dan mag node1:

   | Recht | Alleen |
   |---|---|
   | queue maken | `nexusinfra.node-commands.node1` |
   | sturen | heartbeats, statistieken en meldingen die eindigen op `.node1` |
   | luisteren | opdrachten die eindigen op `.node1` |

   De agent moet dan ook zo sturen: AgentContainer zet `REPORT_KEYS=node` in zijn omgeving. Lukt alles, dan verwijdert
   `Complete` de oude queue `nexusinfra.node-agent.node1`; anders blijft die berichten verzamelen die niemand leest.
   Bij NexusInfra 0.4 bestaan die adressen niet, en blijven de rechten breder.

## Waarom zo

- **`rabbitmqctl` over ssh (optie A), niet de Management API (optie B).** De bundel van NexusInfra publiceert de API
  niet; B vroeg een wijziging in NexusInfra en een ssh-tunnel. A gebruikt de ssh-verbinding die K23 al had.
- **De broker is de bron van waarheid.** NexusFleet bewaart geen wachtwoorden: wat er is, vraagt de Test aan de broker
  en aan het env-bestand op de node. Verworpen: het wachtwoord ook lokaal bewaren (een kopie die uit de pas kan lopen).
- **Een eigen stap, niet in AgentContainer.** Een eigen Test, een eigen regel in het plan en een eigen rollback.
- **Een schakelaar op de stap (`-Switch`), niet "in orde als uit".** Anders zou elk resultaat een stap `BrokerUser`
  tonen die niets doet, en veranderden alle bestaande tests en de demo.
- **De rechten zo smal als NexusInfra toelaat.** Met `node-routing` alleen de eigen queue en de eigen adressen. Zonder
  (0.4) declareert de agent de gedeelde exchanges zelf en heeft hij daarop configure nodig.
- **NexusFleet vraagt wat NexusInfra kan** (`GET /config`), en kijkt niet naar het versienummer: een eigen build heeft
  misschien een ander nummer, maar zegt wel wat hij kan.
- **Eerlijk:** bij NexusInfra 0.4 ziet een node nog alle opdrachten en kan hij in naam van een andere node sturen. Het
  gedeelde `INTERNAL_API_TOKEN` is intussen vervangen door een token per node ([agent-token.md](agent-token.md), K50).

## PowerShell-concepten

- **`RandomNumberGenerator.GetBytes`**: cryptografisch willekeurige bytes, voor een wachtwoord (niet `Get-Random`).
  <https://learn.microsoft.com/dotnet/api/system.security.cryptography.randomnumbergenerator.getbytes>
- **`ConvertFrom-Json`** op een JSON-lijst geeft elk element apart door de pipeline; met `@(...)` blijft het een lijst.
  <https://learn.microsoft.com/powershell/module/microsoft.powershell.utility/convertfrom-json>
- **`-split` met een maximum** (`-split '--nexusfleet--', 3`): in hoogstens drie delen knippen.
  <https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_split>
- **`$PSCmdlet.ThrowTerminatingError` met een `ErrorRecord`**: een fout met een eigen id (`NexusFleet.ControlPlaneUnreachable`)
  die een test met `Should -Throw -ErrorId` kan nakijken.
  <https://learn.microsoft.com/dotnet/api/system.management.automation.cmdlet.throwterminatingerror>
- **`"$($userName):*"`**: in een string moet een variabele vóór een `:` tussen `$( )`, anders leest PowerShell
  `$userName:` als een schijf-variabele. <https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_quoting_rules>
- **`[System.Security.Cryptography.SHA256]::HashData`** en **`[Convert]::ToBase64String`**: een SHA-256-hash van
  bytes, en bytes als tekst. `$salt + $passwordBytes` plakt twee byte-lijsten aan elkaar.
  <https://learn.microsoft.com/dotnet/api/system.security.cryptography.sha256.hashdata>
- **`ConvertTo-Json -Compress`**: de definities als één regel JSON. <https://learn.microsoft.com/powershell/module/microsoft.powershell.utility/convertto-json>
- **Pester `Mock` met `$PesterBoundParameters`**: de nep-fleet krijgt de stdin-regels (`-Secret`) alleen als ze
  meegegeven werden. <https://pester.dev/docs/usage/mocking>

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

1. Waarom krijgt de broker alleen een hash van het wachtwoord, en waarom is die hash geen geheim dat op de control plane
   verborgen moet blijven?
2. Wat is het verschil tussen gewone rechten en topic-rechten in RabbitMQ, en wat kon een overgenomen node bij NexusInfra
   0.4 nog doen dat met `node-routing` niet meer kan?
3. Hoe weet de stap AgentContainer dat hij de agent opnieuw moet starten, terwijl zijn eigen Test de geheimen nooit ziet?
4. Waarom verwijdert de Rollback van BrokerUser alleen een gebruiker die deze run maakte, en geen nieuw wachtwoord
   terugzet?
5. Waarom verwijdert `Remove-NexusNode` de broker-gebruiker vóór de agent, en wat blijft er na het verwijderen nog
   gedeeld tussen de nodes?
6. Wat ging er mis toe elke host hetzelfde tijdelijke bestand in de broker gebruikte, en waarom vond een test met één node dat niet?
7. Waarom moet de rollback de oude rechten teruggeven, en waarom wordt de oude queue pas in `Complete` verwijderd?

# Deel 4: TLS naar de broker (K53)

## Wat het doet

Elke agent houdt een verbinding open met de broker. Daarover gaan zijn wachtwoord, de opdrachten en de heartbeats. Met
`Broker.Tls` is die verbinding versleuteld, en controleert de agent of hij met de echte broker praat.

## Waar het staat

| Wat | Bestand |
|---|---|
| De bestanden voor de NexusInfra-server | `src/connectors/NexusInfra/Export-NexusServerFile.ps1`, via `Export-NexusFleetCertificate -ServerFolder` |
| `amqp://` wordt `amqps://` | `src/connectors/NexusInfra/ConvertTo-NexusTlsBrokerUrl.ps1` |
| De agent krijgt het CA-certificaat | `src/connectors/NexusInfra/AgentContainer.ps1`, `Get-NexusAuthorityFile.ps1` |
| Het aanbod in de setup | `src/utils/Set-NexusSetupProtection.ps1` |
| Tests | `tests/public/Install-NexusNode.Tests.ps1` (context K53) en `Install-NexusNode.BrokerTls.Integration.Tests.ps1` (echt, in CI) |

## Hoe het werkt

1. **Het certificaat.** De CA van NexusFleet (deel 2) ondertekent een certificaat voor het adres van de broker. Alleen wie de
   sleutel heeft die erbij hoort, kan zich als die broker voordoen.
2. **De server.** `docker-compose.override.yml` ligt naast het gewone compose-bestand. Docker Compose leest het vanzelf en
   voegt het toe: de broker luistert dan ook op poort 5671, met TLS.
3. **De agent.** AgentContainer schrijft het publieke CA-certificaat op de host, koppelt het in de container en zet
   `NODE_EXTRA_CA_CERTS`. Node leest die variabele bij het starten en vertrouwt dan ook onze CA.
4. **De Test** vergelijkt de hash van dat bestand op de host met de CA op deze computer. Is de CA nieuw, dan start de agent
   opnieuw met de nieuwe.
5. **De URL.** `GetSecrets` maakt van `amqp://...:5672` zelf `amqps://...:5671`. Zo hoef je een bewaarde URL niet opnieuw
   in te geven.

## Waarom zo

- **Een override, geen wijziging in NexusInfra.** Zo werkt het ook met de versies die al uit zijn.
- **Beide poorten blijven eerst open.** Anders vallen alle nodes weg op het moment dat je TLS aanzet.
- **Het CA-certificaat is geen geheim**, dus het mag in het script staan. De sleutel van de CA verlaat je computer nooit.

## PowerShell-concepten

- **`-match` met benoemde groepen** (`(?<host>...)`, daarna `$Matches.host`): stukken uit een tekst halen.
  <https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_regular_expressions>
- **Parametersets**: `Export-NexusFleetCertificate` heeft `-Path` of `-ServerFolder`, nooit allebei.
  <https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_parameter_sets>

## Zelf proberen

```powershell
Export-NexusFleetCertificate -ServerFolder ./for-nexusinfra -BrokerHost 192.168.1.10
Get-ChildItem ./for-nexusinfra -Recurse

# In het node-lab: de echte test. De broker zegt zelf of de verbinding versleuteld is.
Invoke-Pester ./tests/public/Install-NexusNode.BrokerTls.Integration.Tests.ps1 -TagFilter Integration -Output Detailed
```

Zien falen: maak de bestanden met een ander adres (`-BrokerHost 10.9.9.9`). De agent weigert dan de broker, de node wordt niet
gezond en de installatie draait zichzelf terug.

## Controlevragen

1. Wat controleert de agent precies aan het certificaat van de broker, en wat gebeurt er als het adres niet klopt?
2. Waarom mag het CA-certificaat leesbaar in een script staan, en de sleutel van de broker niet?
3. Waarom blijft poort 5672 eerst nog open, en wanneer sluit je die?

# Deel 5: beschermd zonder iets in te stellen (K54)

## Wat het doet

Een `direct` node krijgt Caddy vanzelf, en TLS ook als NexusInfra dat kan. Je hoeft niets aan te zetten.

## Waar het staat

| Wat | Bestand |
|---|---|
| Wie mag door Caddy, en welk adres heeft de agent? | `src/connectors/NexusInfra/Resolve-NexusAgentRoute.ps1` |
| NexusInfra vertrouwt het certificaat | `src/connectors/NexusInfra/AgentAuthority.ps1` (stap 28) |
| TLS op `'Auto'` | `src/utils/Get-NexusConfig.ps1` |
| Welk adres werd geweigerd? | `src/connectors/NexusInfra/AgentReachable.ps1` |
| Tests | `tests/public/ProtectedByDefault.Tests.ps1` |

## Hoe het werkt

1. **Wie mag erdoor?** NexusFleet kent de NexusInfra-server al van twee kanten: het adres voor ssh (`ControlPlane.Host`) en
   het adres van de broker (`Broker.Host`). Van beide zoekt `Resolve-NexusAddress` de IP-adressen op. Die mogen door Caddy.
2. **Een oude inventaris** noemt nog `http://...:9100`. Daar luistert de agent niet meer voor de buitenwereld, dus wordt het
   `https://...:9101`. Een adres op een andere poort is van jou en blijft staan.
3. **TLS op `'Auto'`.** Zegt NexusInfra in `GET /config` dat het `agent-ca` kent, dan staat TLS aan.
4. **Het certificaat vertrouwen.** De stap AgentAuthority stuurt het publieke CA-certificaat met `PUT /nodes/<naam>/agent-ca`.
   NexusInfra gelooft die CA daarna alleen voor deze ene node.
5. **Controleren.** AgentReachable laat NexusInfra de agent echt aanroepen. Lukt dat niet, dan leest de stap in het logboek van
   Caddy welk adres geweigerd werd, zet dat in de foutmelding, en alles wordt teruggedraaid.

## Waarom zo

- **Gokken mag, als je het daarna bewijst.** Het adres is een goede gok; AgentReachable is het bewijs. Een foute gok laat niets
  kapot achter.
- **Het geweigerde adres niet zelf toelaten.** Het kan ook een aanvaller zijn. Een mens moet zeggen: ja, dat is mijn server.
- **De CA per node, niet voor alles.** Met `NODE_EXTRA_CA_CERTS` gelooft NexusInfra de CA voor elk adres dat het aanroept.
- **Geen tokens in het logboek.** Caddy logt normaal ook de headers, en daar zit het token van de agent in. Die worden gewist.

## Controlevragen

1. Hoe weet NexusFleet welk adres door Caddy mag, en hoe merk je dat het fout zat?
2. Waarom laat NexusFleet een geweigerd adres niet zelf toe?
3. Wat is er veiliger aan een CA per node dan aan `NODE_EXTRA_CA_CERTS`?

# Deel 6: de stap op de NexusInfra-server (K55)

## Wat het doet

TLS naar de broker vraagt een paar bestanden op de NexusInfra-server. Bereikt NexusFleet die server al via ssh, dan zet de
setup ze daar na jouw "yes" zelf neer en herstart hij de broker en het paneel. Lukt dat niet, dan staat alles terug.

## Waar het staat

| Wat | Bestand |
|---|---|
| Het werk op de server | `src/connectors/NexusInfra/Install-NexusServerFile.ps1` |
| De vraag, en wat er bij een fout gebeurt | `src/utils/Install-NexusSetupServerFile.ps1` |
| Wachten tot het paneel antwoordt | `src/utils/Wait-NexusPanel.ps1` |
| Tests | `tests/shell/ServerFiles.Tests.ps1` (echte bash, nagemaakte docker), `tests/connectors/NexusInfra/Install-NexusServerFile.Integration.Tests.ps1` (echte docker compose, in CI) |

## Hoe het werkt

Alles gebeurt in één ssh-opdracht, in deze volgorde:

1. **Lezen.** De vijf bestanden komen als base64 binnen over stdin, één per regel.
2. **Controleren.** Staat hier een `docker-compose.yml`? Draait NexusInfra vanuit deze map? Is er al een override van iemand
   anders? Klopt er iets niet, dan stopt het script voor er iets veranderd is.
3. **Bewaren.** De oude bestanden gaan naar `.nexusfleet-previous`.
4. **Schrijven en starten.** `docker compose up -d --no-deps --pull never rabbitmq orchestrator` start alleen die twee opnieuw.
5. **Bewijzen.** Het script vraagt aan RabbitMQ zelf of poort 5671 luistert, hoogstens 90 seconden lang. Dat doet het als de
   gebruiker `rabbitmq` en niet als root. In de lab-test ging dat eerst mis: het hulpprogramma maakte als root een bestand
   (`.erlang.cookie`) dat de broker zelf niet kon lezen, en de broker startte niet. De test met een nagemaakte docker zag dat niet.
6. **Opruimen of terugzetten.** De regel `trap undo EXIT` zorgt ervoor dat elke fout tussen stap 3 en 5 eindigt in `undo`.

## Waarom zo

- **Eerst vragen.** Het paneel is even weg, en het is een server waar meer op draait dan NexusFleet.
- **Een override van iemand anders blijft staan.** NexusFleet herkent de zijne aan de eerste regel, "Made by NexusFleet".
- **`--pull never`.** Zonder die optie kan compose ook een nieuwere versie van NexusInfra ophalen, en dat vroeg je niet.
- **De sleutel gaat over stdin**, want de argumenten van een commando zijn zichtbaar in de proceslijst.

## PowerShell-concepten

- **`switch` als waarde** (`$fix = switch (...) { ... }`): elke exitcode krijgt zijn eigen `Fix:`-zin.
  <https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_switch>
- **Een here-string met enkele aanhalingstekens** (`@' ... '@`): PowerShell vult daarin niets in, dus `$` blijft van bash.
  <https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_quoting_rules>

## Zelf proberen

```powershell
# Op Linux: het echte script tegen een nagemaakte docker, ook elke manier waarop het misgaat.
Invoke-Pester ./tests/shell/ServerFiles.Tests.ps1 -Output Detailed
```

Zien falen: zet op de server zelf een `docker-compose.override.yml` met een andere inhoud. De setup weigert dan en toont de
opdrachten om het met de hand te doen.

## Controlevragen

1. Wat controleert het script voor het iets verandert, en waarom juist die punten?
2. Hoe zorgt `trap` ervoor dat de server na een fout weer is zoals voordien?
3. Waarom vraagt het script aan RabbitMQ of poort 5671 luistert, en is het niet genoeg dat `docker compose up` lukt?
4. Waarom wordt de map op je eigen computer nadien verwijderd?
5. Welke fout vond de test met de echte docker compose, en waarom kon de nagemaakte docker ze niet vinden?
