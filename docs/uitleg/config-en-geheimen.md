# Gebruikersmap, geheimen en de broker-URL

> Uitleg gegenereerd met Claude Code als studiemateriaal. Niet mijn leerlogboek.

_Stand: `feature/config-and-secrets` (#189, #190, #191, #192), na de eerste demo op de lab-VM's._

## 1. Wat het doet

NexusFleet bewaart je eigen instellingen, geheimen en logs nu in een map van je gebruikersaccount, en niet meer in
de clone van de repository. Op Windows kunnen geheimen in die map versleuteld worden met je Windows-account, zodat je
geen kluis en geen kluiswachtwoord nodig hebt; sinds 2026-12-10 is dat de standaard (`Auto`, K20). `Set-NexusAgentSecret` vraagt de broker-gebruiker, het wachtwoord en
het `INTERNAL_API_TOKEN` apart en bouwt de broker-URL zelf; een fout in die URL wordt gemeld vóór er iets op een
server gebeurt.

## 2. Waar het staat

| Pad | Inhoud |
|---|---|
| `src/utils/Get-NexusUserFolder.ps1` | De gebruikersmap per besturingssysteem, of `NEXUSFLEET_HOME` |
| `src/utils/Get-NexusConfig.ps1` | Leest nu drie lagen: standaard → `config.psd1` in de gebruikersmap → lokaal bestand |
| `src/utils/Initialize-NexusRunContext.ps1` | `Log.Directory = ''` betekent nu `logs/` in de gebruikersmap |
| `src/utils/Get-NexusSecretStore.ps1` | Kiest `File` of `SecretManagement` (config `Secrets.Store`) |
| `src/utils/Get-NexusStoredToken.ps1`, `Save-NexusStoredToken.ps1` | De enige twee functies die weten waar een geheim staat |
| `src/utils/Assert-NexusBrokerUrl.ps1` | Controleert de broker-URL zonder hem ooit te tonen |
| `src/utils/Read-NexusAnswer.ps1` | De enige plek die `Read-Host` aanroept |
| `src/public/Set-NexusAgentSecret.ps1` | De nieuwe cmdlet |
| `src/public/Install-NexusNode.ps1` | Roept `Assert-NexusBrokerUrl` aan vóór de lus over de hosts |
| `config/nexusinfra.psd1` | Sectie `Secrets` met `Store = 'Auto'` (K20) |
| `tests/utils/*.Tests.ps1`, `tests/public/Set-NexusAgentSecret.Tests.ps1` | De tests van alles hierboven |
| `docs/ontwerpkeuzes.md` | K19 (waar alles staat) en K20 (geheimen zonder kluis) |

## 3. Hoe het werkt

**De gebruikersmap.** `Get-NexusUserFolder` kijkt eerst naar de omgevingsvariabele `NEXUSFLEET_HOME`; de tests zetten
die op een map in `TestDrive`, zodat ze nooit aan jouw bestanden komen. Anders:

```powershell
if ($IsWindows) {
    return Join-Path -Path $env:APPDATA -ChildPath 'NexusFleet'
}
$base = if ($env:XDG_CONFIG_HOME) { $env:XDG_CONFIG_HOME } else { Join-Path -Path $HOME -ChildPath '.config' }
```

**De config in drie lagen.** `Get-NexusConfig` leest nu drie bestanden na elkaar, elk over het vorige heen:

```powershell
foreach ($file in $Path, $UserPath, $LocalPath) {
```

Een bestand dat niet bestaat, wordt overgeslagen. Het lokale bestand komt als laatste en wint dus: het meest
specifieke wint, zoals bij `git config`.

**Welke opslag voor geheimen?** `Get-NexusSecretStore` vertaalt `Secrets.Store`:

```powershell
if ($Store -eq 'Auto') {
    if ($OnWindows) {
        return 'File'
    }
    return 'SecretManagement'
}
```

`-OnWindows` is een parameter met `$IsWindows` als standaard. Zo kan de test beide antwoorden controleren, op elk
besturingssysteem.

**Een geheim bewaren** (`Save-NexusStoredToken`). Bij `File`:

```powershell
$Token | Export-Clixml -LiteralPath $file -Force -ErrorAction Stop
```

`Export-Clixml` schrijft een `SecureString` op Windows versleuteld met DPAPI weg. Bij `SecretManagement` gebeurt
hetzelfde als vroeger: `Set-Secret`.

**Een geheim lezen** (`Get-NexusStoredToken`) gaat in deze volgorde: het bestand (alleen bij `File`), anders
SecretManagement als dat geïnstalleerd is (zo vindt Windows nog een geheim dat je vroeger in de kluis zette), anders
een duidelijke fout met hoe je het bewaart. Bij een probleem wordt eerst de boodschap in `$problem` gezet; de fout
wordt maar op één plek gegooid.

**De broker-URL controleren** (`Assert-NexusBrokerUrl`). De functie zet de `SecureString` om naar tekst en verzamelt
alle problemen in een lijst:

```powershell
if ([uri]::UnescapeDataString($plain) -match '[<>]') {
```

`UnescapeDataString` maakt van `%3C` weer `<`, zodat ook een `<` gevonden wordt die `Set-NexusAgentSecret` al
gecodeerd had. Daarna `[uri]::TryCreate` (is het een URL?), het schema (`amqp` of `amqps`) en `UserInfo`
(`gebruiker:wachtwoord`, gesplitst op de eerste `:`). In de foutmelding staat nooit de URL zelf, de gebruiker of het
wachtwoord. Een andere host dan `Broker.Host` geeft alleen een waarschuwing.

**`Set-NexusAgentSecret`.** Elk ontbrekend gegeven wordt gevraagd via `Read-NexusAnswer`; wat als parameter
meegegeven is, wordt niet gevraagd. Daarna de URL:

```powershell
$url = 'amqp://{0}:{1}@{2}:{3}' -f [uri]::EscapeDataString($BrokerUser), [uri]::EscapeDataString($password), $hostPart, $brokerPort
$secureUrl = [System.Net.NetworkCredential]::new('', $url).SecurePassword
```

`EscapeDataString` codeert tekens als `@` en `:` in het wachtwoord, anders zou de URL in twee breken.
`NetworkCredential` maakt van de tekst een `SecureString` (het omgekeerde van `.Password`). Dan
`Assert-NexusBrokerUrl`, en pas bij `ShouldProcess` worden de twee geheimen bewaard.

**`Install-NexusNode`** roept `Assert-NexusBrokerUrl` op, net nadat de geheimen gelezen zijn en vóór de lus over de
hosts. Een fout stopt de run dus voordat er een host aangeraakt wordt.

## 4. Waarom zo

- **Een gebruikersmap, geen modulemap.** Een module uit de Gallery wordt bij een update vervangen; de map waar je het
  commando start, verschilt elke keer. Tools als `git` en `gh` doen het ook zo (K19).
- **Het lokale bestand wint van de gebruikersmap.** Anders zou een adres dat NexusFleet onthoudt stil een bestand
  overschrijven dat je zelf schreef.
- **DPAPI op Windows, geen bestand op Linux/macOS.** Op Linux en macOS versleutelt `Export-Clixml` een `SecureString`
  niet. Een "beveiligd" bestand met rechten `600` is nog altijd een leesbaar geheim op schijf (ook in back-ups).
  Daarom weigert NexusFleet daar en gebruikt het SecretManagement (K20). Op Windows is het bestand de standaard
  (`Auto`); een geheim dat vroeger in een kluis bewaard werd, wordt nog altijd gevonden. Zo'n oude kluis kan om zijn
  wachtwoord vragen, en die vraag kun je niet overslaan. Daarom waarschuwt NexusFleet eerst, en met
  `Secrets.Store = 'File'` opent het de kluis nooit (#352).
- **Twee functies die weten waar een geheim staat.** De rest van de module vraagt een geheim op naam. Een andere
  opslag kiezen is daardoor één wijziging op één plek.
- **De URL zelf bouwen.** Tom typte bij de demo de `<` en `>` van een voorbeeld mee in de URL (F6). Wie de delen
  apart ingeeft, kan die fout niet maken, en de controle vangt de rest.
- **`Read-Host` achter `Read-NexusAnswer`.** Zoals `ssh` achter `Invoke-NexusSshClient`: de tests vervangen die ene
  functie en beantwoorden de vragen zelf. Verworpen: `Read-Host` overal rechtstreeks, dan moet elke test `Read-Host`
  mocken en is niet te zien welke vraag gesteld werd.

## 5. PowerShell-concepten

- **`$IsWindows`, `$HOME`** (automatische variabelen):
  https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_automatic_variables
- **`Export-Clixml` / `Import-Clixml`** (en de DPAPI-versleuteling van een `SecureString` op Windows):
  https://learn.microsoft.com/powershell/module/microsoft.powershell.utility/export-clixml
- **`SecureString` en `NetworkCredential`:** https://learn.microsoft.com/dotnet/api/system.net.networkcredential
- **`[uri]::TryCreate`, `EscapeDataString`, `UnescapeDataString`:** https://learn.microsoft.com/dotnet/api/system.uri
- **`Read-Host -Prompt -AsSecureString`:** https://learn.microsoft.com/powershell/module/microsoft.powershell.utility/read-host
- **`$PSCmdlet.ThrowTerminatingError` met een eigen foutcode:**
  https://learn.microsoft.com/powershell/scripting/learn/deep-dives/everything-about-exceptions
- **Pester `Mock` met `-ParameterFilter`** (één vraag van `Read-NexusAnswer` beantwoorden):
  https://pester.dev/docs/usage/mocking

## 6. Zelf proberen

```powershell
Import-Module ./NexusFleet.psd1 -Force

# Waar staat mijn map?
& (Get-Module NexusFleet) { Get-NexusUserFolder }

# Geheimen bewaren (vraagt drie dingen); -WhatIf controleert alleen
Set-NexusAgentSecret -WhatIf
Set-NexusAgentSecret
Get-ChildItem (Join-Path (& (Get-Module NexusFleet) { Get-NexusUserFolder }) 'secrets')   # Windows met Secrets.Store 'File': twee .clixml-bestanden
Get-Content <een van die bestanden>                                                       # geen leesbaar geheim

# Een fout laten zien: de < > van een voorbeeld
Set-NexusAgentSecret -BrokerUser nexusinfra -BrokerPassword (Read-Host -AsSecureString -Prompt 'wachtwoord') -InternalApiToken (Read-Host -AsSecureString -Prompt 'token')
#   typ als wachtwoord: <RABBITMQ_PASS>    → NexusFleet.BrokerUrlInvalid, zonder je invoer te tonen

# Tests
Import-Module Pester -MinimumVersion 5.0 -MaximumVersion 5.99
Invoke-Pester -Path ./tests/utils, ./tests/public/Set-NexusAgentSecret.Tests.ps1 -Output Detailed
```

## 7. Controlevragen

1. In welke volgorde leest `Get-NexusConfig` zijn bestanden, en waarom wint het lokale bestand van de gebruikersmap?
2. Waarom bewaart NexusFleet op Linux geen geheim in een bestand, ook niet met rechten `600`?
3. Waarom zoekt `Get-NexusStoredToken` op Windows nog in SecretManagement als er geen bestand is?
4. Waarom gebruikt `Assert-NexusBrokerUrl` `UnescapeDataString` vóór de controle op `<` en `>`?
5. Hoe zorgen de tests ervoor dat `Set-NexusAgentSecret` met alle parameters nooit iets vraagt?
