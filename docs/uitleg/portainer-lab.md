> Uitleg gegenereerd met Claude Code als studiemateriaal. Niet mijn leerlogboek.

# Het Portainer-lab: de tweede connector tegen een echte Portainer

## 1. Wat het doet

Het Portainer-lab start op je eigen computer (of in CI) een echte Portainer CE-server en twee verse Ubuntu-hosts, allemaal
in Docker. Een integratietest en de demo draaien daarop met `Platform = 'Portainer'`: installeren, een tweede keer
installeren (verandert niets), een kapotte host (stopt de rest niet), status, drift, containers stoppen en starten, en
verwijderen. Zo is de Portainer-connector niet alleen tegen een nagemaakte Portainer getest, maar tegen de echte.

## 2. Waar het staat

| Wat | Waar |
|---|---|
| Het lab | `lab/portainer-lab/docker-compose.yml`, `lab/portainer-lab/Start-PortainerLab.ps1`, `lab/portainer-lab/README.md` |
| De integratietest | `tests/connectors/Portainer/Portainer.Integration.Tests.ps1` (tags `Integration` en `Portainer`) |
| De testsuite | `tools/Invoke-NexusTests.ps1 -Suite Portainer` |
| De demo | `lab/demo/Invoke-NexusLabDemo.ps1 -Platform Portainer`, `lab/demo/Invoke-NexusDemo.ps1 -AgentSecret` |
| CI | de jobs `portainer` en `portainer-demo` in `.github/workflows/integration.yml` |
| K38: het adres van de agent | `src/connectors/Portainer/RegisterEnvironment.ps1`, `src/utils/Get-NexusAgentPort.ps1` |
| Wachten op een agent die nog start | `src/connectors/Portainer/RegisterEnvironment.ps1` (de lus rond `POST /endpoints`) |
| K39: rollend upgraden zonder onderhoudsmodus | `src/core/Invoke-NexusHostMaintenance.ps1`, `src/public/Update-NexusNode.ps1`, de operatie `SetMaintenance` in `src/connectors/NexusInfra/Connector.ps1` |
| K40: een zelfondertekend certificaat | `src/api/Invoke-NexusApi.ps1` (`-SkipCertificateCheck`, `NexusApi.CertificateNotTrusted`), `src/utils/Get-NexusApiParameter.ps1`, `src/public/Connect-NexusFleet.ps1`, `config/nexusinfra.psd1` (`Api.SkipCertificateCheck`) |
| `-AgentSecret` doorgeven | `src/public/Add-NexusNode.ps1`, `src/public/Sync-NexusFleet.ps1` |

## 3. Hoe het werkt

**Het lab starten.** `Start-PortainerLab.ps1` maakt eerst de map `.keys/` (staat in `.gitignore`): een SSH-sleutel, een
leeg `known_hosts`, en `.env` met twee willekeurige geheimen, het `AGENT_SECRET` en het wachtwoord van de beheerder.
Dan `docker compose up`, via `Invoke-NexusLabRetry.ps1` van het node-lab: faalt het downloaden van een image even (een
502 van Docker Hub), dan probeert het script het tot drie keer opnieuw. Portainer start met:

```yaml
command: ['--http-enabled', '--admin-password-file', '/run/secrets/portainer-admin-password']
```

Portainer maakt zo bij zijn eerste start zelf de beheerder. Het script logt in (`POST /api/auth`) en maakt een
API-sleutel (`POST /api/users/<id>/tokens`). Die komt in `.keys/api-key`, nooit in een log.

**Twee adressen per host (K38).** NexusFleet bereikt een lab-host over ssh op `127.0.0.1:2241`, maar Portainer bereikt
de agent op het lab-netwerk, `172.29.60.21:9001`. Dat tweede adres staat in de inventaris als `agentUrl`. De stap
`RegisterEnvironment` haalt er host en poort uit:

```powershell
$agentUri = [uri]$hostInfo.AgentUrl
$port = if ($hostInfo.AgentUrl -match '^[a-z][a-z0-9+.-]*://(\[[^\]]*\]|[^/:?#]*):\d+') { $agentUri.Port } else { $Context.Config.PortainerAgent.Port }
"tcp://$($agentUri.Host):$port"
```

Waarom die regex? `[uri]'https://host'` en `[uri]'https://host:443'` geven allebei `Port` 443: `[uri]` vult de poort
van het schema in als er geen staat. Voor Portainer betekent het schema niets (het praat altijd TLS met de agent), dus
443 zou bijna altijd fout zijn. Daarom kijkt de stap naar de tekst zelf: staat er na de host een dubbele punt met
cijfers? Ja → die poort. Nee → `PortainerAgent.Port` (9001). Een IPv6-host staat tussen haakjes (`[2001:db8::7]`), en
het stuk `\[[^\]]*\]` slaat die haakjes in één keer over, zodat de dubbele punten in het adres niet als poort tellen.

Zonder `agentUrl` in de inventaris maakt `Get-NexusAgentPort` er `http://<adres>:9001` van, want voor Portainer leest
die functie de poort uit de agent-sectie van het platform (`PortainerAgent.Port`).

**Wachten op de agent.** Het lab toonde een fout die de nagemaakte Portainer niet had: vlak na `docker run` antwoordt de
nieuwe agent nog niet, en Portainer weigert dan de environment met een 500 ("Unable to get environment type"). Daarom
probeert `RegisterEnvironment` een 500 opnieuw, elke `Portainer.PollIntervalSeconds`, hoogstens
`Portainer.VerifyTimeoutSeconds` lang. Een andere fout (bijvoorbeeld 409, de naam bestaat al) stopt meteen:

```powershell
if ($attempt -eq $attempts -or $caught.FullyQualifiedErrorId -notlike 'NexusApi.HttpError*') {
    throw $caught
}
```

**De test.** In `BeforeAll` gebeurt alles één keer, zoals een gebruiker het zou doen; de `It`-blokken controleren daarna
elk één ding. Eerst maakt de test de hosts weer vers (agent weg, Docker weg, environments weg), zodat hij twee keer na
elkaar kan draaien. Een derde host op poort 2249 (daar luistert niets) is de kapotte host van criterium 3.

**Een zelfondertekend certificaat (K40).** Een tweede `Describe` verbindt met Portainers eigen HTTPS-poort. Zonder
schakelaar weigert `Invoke-NexusApi` met `NexusApi.CertificateNotTrusted` (die fout herkent ze aan een
`AuthenticationException` binnenin de `HttpRequestException`). Met `Api.SkipCertificateCheck = $true` gaat het, en
`Connect-NexusFleet` waarschuwt één keer.

**Rollend upgraden (K39).** `Invoke-NexusHostMaintenance` zoekt de node nu met de operatie `GetNodes`, en draineert
alleen als de connector `SetMaintenance` heeft:

```powershell
$canDrain = (Get-NexusConnector -Name $Config.Platform).Operation.ContainsKey('SetMaintenance')
```

NexusInfra heeft ze (`PATCH /nodes/<id>/maintenance`), Portainer niet: daar is een upgrade gewoon
`Install-NexusNode -Force`, host na host.

## 4. Waarom zo

- **Een eigen lab, geen extra dienst in het node-lab.** Portainer hangt niet af van de NexusInfra-versie; in het node-lab
  zou elke test drie keer draaien (één keer per control plane). Een eigen netwerk (`172.29.60.0/24`) laat beide labs
  naast elkaar draaien.
- **Een eigen testsuite (`-Suite Portainer`).** De job van het node-lab faalt als een test wordt overgeslagen. Zonder
  eigen suite zou de Portainer-test daar altijd overgeslagen worden.
- **`--admin-password-file` in plaats van `POST /users/admin/init`.** Dat laatste was het plan, maar Portainer 2.45
  weigert het zonder een "setup token" dat hij alleen in zijn eigen log zet. Dat token uit een log knippen is broos.
- **Opnieuw proberen in `RegisterEnvironment`, niet wachten in `PortainerAgent`.** Op de host zelf zien of de agent al
  antwoordt, vraagt `curl` op de host (niet op elke verse Ubuntu). Portainer zelf vragen is precies wat moet lukken.
- **K38, K39, K40:** zie `docs/ontwerpkeuzes.md`.

## 5. PowerShell-concepten

| Concept | Wat het is | Meer |
|---|---|---|
| `[uri]` | Zet tekst om in een URI-object met `Host`, `Port`, `Scheme`; een IPv6-host blijft tussen haakjes | [System.Uri](https://learn.microsoft.com/dotnet/api/system.uri) |
| `-match` en een regex | Test of tekst op een patroon past; `^` = het begin, `\d+` = één of meer cijfers, `[^/]` = elk teken behalve `/` | [about_Regular_Expressions](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_regular_expressions) |
| `throw $caught` | Gooit hetzelfde `ErrorRecord` opnieuw, met zijn eigen foutcode (`FullyQualifiedErrorId`) | [about_Throw](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_throw) |
| `-SkipCertificateCheck` | Parameter van `Invoke-RestMethod` die de controle van het servercertificaat overslaat | [Invoke-RestMethod](https://learn.microsoft.com/powershell/module/microsoft.powershell.utility/invoke-restmethod) |
| `Exception.InnerException` | De fout die de eigenlijke oorzaak is, ingepakt in een algemenere fout | [Exception.InnerException](https://learn.microsoft.com/dotnet/api/system.exception.innerexception) |
| Pester-tags en `Filter.Tag`/`ExcludeTag` | Een test kan meerdere tags hebben; een suite kiest tests op tag | [Pester: tags](https://pester.dev/docs/usage/tags) |
| `Set-ItResult -Skipped` | Slaat een test over met een reden (hier: het lab draait niet) | [Set-ItResult](https://pester.dev/docs/commands/Set-ItResult) |

## 6. Zelf proberen

```powershell
./lab/portainer-lab/Start-PortainerLab.ps1                   # Portainer op http://127.0.0.1:29000, twee hosts
./tools/Invoke-NexusTests.ps1 -Suite Portainer               # de integratietest, rapport in TestResults/report-Portainer.md
./lab/demo/Invoke-NexusLabDemo.ps1 -Platform Portainer       # de demo: de drie "Klaar als"-criteria voor Portainer

# Met de hand, met de config van het lab
$env:NEXUSFLEET_CONFIG = (Resolve-Path ./lab/portainer-lab/.keys/portainer.lab.psd1).Path
Import-Module ./NexusFleet.psd1 -Force
Connect-NexusFleet -Platform Portainer -Token (ConvertTo-SecureString (Get-Content ./lab/portainer-lab/.keys/api-key -Raw) -AsPlainText -Force)
Import-NexusInventory ./lab/portainer-lab/.keys/inventory.lab.json | Get-NexusFleetStatus
Get-NexusServer

# Zien falen: Portainers eigen certificaat op 29443 wordt geweigerd (NexusApi.CertificateNotTrusted)
Connect-NexusFleet -Platform Portainer -BaseUrl https://127.0.0.1:29443/api -Token (Read-Host -AsSecureString)

./lab/portainer-lab/Start-PortainerLab.ps1 -ShowLogs         # het einde van de logs van Portainer en de agents
./lab/portainer-lab/Start-PortainerLab.ps1 -Remove
```

## 7. Controlevragen

1. Waarom heeft een host in het Portainer-lab twee adressen, en waar staat welk adres?
2. Welke poort krijgt Portainer voor de `agentUrl` `https://203.0.113.7`, en waarom niet die van `[uri]`?
3. Waarom probeert `RegisterEnvironment` een 500 opnieuw, maar een 409 niet?
4. Wat kan er misgaan met `Api.SkipCertificateCheck = $true`, en waarom is het geen parameter van `Connect-NexusFleet`?
5. Waarom draineert `Update-NexusNode` een NexusInfra-node wel en een Portainer-host niet, zonder dat er
   `if ($config.Platform -eq ...)` in de code staat?
6. Waarom heeft de Portainer-test een eigen suite, en wat zou er gebeuren zonder?
