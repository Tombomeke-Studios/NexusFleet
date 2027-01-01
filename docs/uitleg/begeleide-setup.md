# De begeleide setup: `Start-NexusFleetSetup`

> Uitleg gegenereerd met Claude Code als studiemateriaal. Niet mijn leerlogboek.

_Stand: `feature/guided-setup` (#93). Tom, 2026-12-05: deel van de bruikbaarheid van de MVP, geen extra._

## 1. Wat het doet

`Start-NexusFleetSetup` is één commando dat alles vraagt wat nodig is om machines als node toe te voegen, één vraag
tegelijk. Elk antwoord wordt meteen gecontroleerd, elk probleem komt met wat je eraan kunt doen, en er wordt pas iets
geïnstalleerd nadat je het plan zag en "yes" zei. De wizard heeft zelf geen installatielogica: hij roept alleen de
bestaande cmdlets aan.

## 2. Waar het staat

| Pad | Inhoud |
|---|---|
| `src/public/Start-NexusFleetSetup.ps1` | De wizard: zes stappen na elkaar |
| `src/utils/Connect-NexusSetupPanel.ps1` | Stap 2: adres en token vragen tot de verbinding werkt |
| `src/utils/Get-NexusSetupSecret.ps1` | Stap 3: de geheimen van de agent |
| `src/utils/Confirm-NexusSetupHost.ps1` | Deel van stap 4: één machine controleren, en een verse klaarzetten |
| `src/utils/Read-NexusAnswer.ps1` | De enige plek met `Read-Host`; nu ook `-Choice` (bv. `yes`/`no`, `retry`/`skip`) |
| `src/utils/Write-NexusSetupMessage.ps1` | De enige plek waar de wizard tekst toont (`Write-Information`) |
| `src/utils/Test-NexusSetupRequirement.ps1` | PowerShell 7.6+ en een ssh-client, met een `Fix:` per besturingssysteem |
| `src/utils/Test-NexusSecretStorage.ps1` | Kan deze computer nu al een geheim bewaren? |
| `src/utils/Read-NexusSetupField.ps1` | Eén veld van een host vragen tot het de regels van de inventaris haalt |
| `src/utils/Read-NexusSetupHost.ps1` | Alle vragen voor één host |
| `src/utils/ConvertTo-NexusBrokerUrl.ps1` | De broker-URL bouwen (verhuisd uit `Set-NexusAgentSecret`, een `refactor`-commit) |
| `src/utils/Set-NexusSetupProtection.ps1`, met `Install-NexusSetupServerFile`, `Wait-NexusPanel` en `Get-NexusServerFileCommand` | TLS aanbieden, en de stap op de server |
| `src/utils/Get-NexusNodeName.ps1` | `node-<adres>` (verhuisd uit `Add-NexusNode`, een `refactor`-commit) |
| `tests/public/Start-NexusFleetSetup.Tests.ps1` en de tests van elke helper in `tests/utils/` | De tests |

## 3. Hoe het werkt

**Eén functie per stap** (2026-12-25). De wizard was één functie van bijna 400 regels. Stap 2, stap 3 en de controle van
één machine staan nu elk in een eigen functie; `Start-NexusFleetSetup` roept ze na elkaar op. Het wachtwoord van verse
machines gaat mee in een hashtable (`-Login $login`): een functie kan een hashtable van haar oproeper aanvullen, zodat
het wachtwoord maar één keer gevraagd wordt. Ben je al verbonden, dan biedt stap 2 aan die verbinding te houden.

**Stap 1, de vereisten.** `Test-NexusSetupRequirement` geeft per vereiste een object met `Passed`, `Detail` en `Fix`.
Ontbreekt er iets, dan toont de wizard de `Fix:` en stopt hij met een fout:

```powershell
$PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
        [System.InvalidOperationException]::new($message), 'NexusFleet.SetupRequirementMissing', 'NotInstalled', $missing.Name))
```

Daarna kijkt `Test-NexusSecretStorage` of geheimen bewaard kunnen worden. Zo niet, dan vraagt de wizard dat later
ook niet.

**Stap 2, het panel.** Een `while`-lus die pas stopt als er een verbinding is. Het adres wordt nagekeken met dezelfde
regel als `-BaseUrl` (`^https?://\S+$`). Een `http://`-adres van een andere machine mag alleen als je zegt dat het een
lab op een vertrouwd netwerk is. Dan:

```powershell
try {
    $connection = Connect-NexusFleet @connect
}
catch {
    $caught = $_
    Write-NexusSetupMessage -Message "  Could not connect: $($caught.Exception.Message)"
    $next = Read-NexusAnswer -Prompt 'Try again or stop' -Choice 'retry', 'stop' -Default 'retry'
```

`@connect` is *splatting*: de hashtable `BaseUrl`, `Token` (en eventueel `AllowUnencryptedHttp`, `Save`) wordt als
parameters doorgegeven. Een fout token geeft de foutmelding van `Connect-NexusInfra` zelf, en je kiest opnieuw of
stoppen.

**Stap 3, de geheimen van de agent.** Gebruiker, wachtwoord en `INTERNAL_API_TOKEN` worden gevraagd (de twee
geheimen verborgen). `ConvertTo-NexusBrokerUrl` bouwt de URL en `Assert-NexusBrokerUrl` controleert hem; een fout
(bv. de `<` `>` van een voorbeeld) wordt getoond en de drie vragen komen opnieuw. De config wordt hier opnieuw gelezen,
omdat `Connect-NexusInfra` net het adres onthield: daaruit komt de standaard broker-host. Alleen als bewaren kan én je
"yes" zegt, roept de wizard `Set-NexusAgentSecret` aan.

**Stap 4, de machines.** `Read-NexusSetupHost` vraagt elk veld via `Read-NexusSetupField`. Die controleert één veld
met `ConvertTo-NexusHostList`, de controles van een inventaris, door de andere velden met geldige waarden in te vullen:

```powershell
$entry = @{ name = 'node-check'; address = 'check.example.com'; user = 'check'; location = 'default' }
$entry[$Field] = $value
$problems = @((ConvertTo-NexusHostList -Entry @($entry) -AgentPort $AgentPort).Problems)
```

Zo zegt elk probleem iets over dat ene veld, en heeft de wizard geen eigen regels. Daarna wordt de hele host nog eens
gecontroleerd samen met de hosts van daarvoor (dubbele naam of machine). Dan `Test-NexusHost -InputObject $hostInfo`:
voor elke gefaalde controle toont de wizard `Detail`, dat eindigt op de `Fix:`-zin van de preflight, en je kiest
`retry` (na het herstellen) of `skip`.

**De nodes beschermen (K52, K53).** Voor de controle van een machine roept de wizard `Set-NexusSetupProtection` op. Caddy
staat al vanzelf aan (K54); de wizard stelt nog één vraag, met "yes" als standaard:

- *Het verkeer versleutelen?* Dat zet TLS aan naar de broker, en bij NexusInfra 0.4 ook naar de agent. Daarvoor moeten er
   bestanden op de NexusInfra-server staan. `Export-NexusFleetCertificate -ServerFolder` schrijft ze eerst op je computer.
- *Zal NexusFleet dat nu doen?* Deze vraag komt alleen als NexusFleet die server al via ssh bereikt. Stap 3 bewaart waar
   die server staat, dus de wizard leest de config daarna opnieuw; anders kwam de vraag in de eerste run niet (#353). Na een "yes" zet
   `Install-NexusServerFile` de bestanden daar neer en herstart het de broker en het paneel (K55, zie
   [beveiligde-verbinding.md](beveiligde-verbinding.md), deel 6). Bij "no" of een fout toont de wizard twee opdrachten die
   je zelf uitvoert.

De keuze komt in `config.psd1` met `Save-NexusUserConfig`, die ook diepere namen kent (`Agent.Proxy.Tls.Enabled`). Daarna
leest de wizard de config opnieuw, want het adres van de agent hangt ervan af: `https://...:9101` in plaats van
`http://...:9100`. Vertrouwt NexusInfra het certificaat nog niet, dan faalt de stap AgentReachable en wordt alles teruggedraaid.

**Stap 5, het plan.** `Install-NexusNode @install -WhatIf`: per host en per stap "will be done" of "already done".
Pas bij "yes" gaat het verder.

**Stap 6, installeren.** `Install-NexusNode @install -Confirm:$false` (je bevestigde al), daarna
`Get-NexusFleetStatus`. Voor de gelukte hosts biedt de wizard aan ze te bewaren met `Save-NexusUserInventory`, na
`ShouldProcess`. De status komt als objecten terug, zodat PowerShell er een tabel van maakt.

**`-WhatIf` verandert niets (#280).** De wizard heeft `SupportsShouldProcess`, en zijn help belooft dat met `-WhatIf`
niets onthouden of bewaard wordt. Twee dingen deed hij toch: een verse machine klaarzetten (sleutel en sudoers-bestand
op de machine) en de plaats van de `.env` in `config.psd1` schrijven. Elk van die twee vraagt nu eerst
`ShouldProcess`; onder `-WhatIf` is het antwoord `$false`:

```powershell
if (-not $PSCmdlet.ShouldProcess($hostInfo.Name, "Prepare for NexusFleet: ...")) {
    Write-NexusSetupMessage -Message "  $($hostInfo.Name) is not prepared (-WhatIf), so it cannot pass the checks and is left out."
    break
}
```

`break` verlaat de lus van die ene machine; de wizard vraagt dan of je nog een machine wilt toevoegen. De cmdlets die
de wizard zelf aanroept (`Connect-NexusInfra`, `Set-NexusAgentSecret`, `Install-NexusNode`) erven `-WhatIf` vanzelf
(`$WhatIfPreference`); een interne functie zoals `Invoke-NexusHostBootstrap` of `Save-NexusUserConfig` heeft geen
`-WhatIf`, dus daar moet de wizard het zelf vragen.

## 4. Waarom zo

- **Alleen bestaande cmdlets.** Een eigen installatiepad zou uit elkaar groeien met `Install-NexusNode`. Wat de wizard
  wel nodig had (de broker-URL, de standaardnaam), verhuisde naar een gedeelde helper in een `refactor`-commit.
- **Eén vraagfunctie.** Alle vragen gaan via `Read-NexusAnswer`, zodat de tests de antwoorden kunnen geven. Een
  tweede vraagfunctie (bv. `$Host.UI.PromptForChoice`) zou niet te mocken zijn en geeft een ander uitzicht per
  terminal. Daarom kreeg `Read-NexusAnswer` een `-Choice`.
- **Antwoorden uit een pipe of bestand (#226).** Komt de invoer niet van een terminal
  (`Test-NexusInputRedirected`), dan zou `Read-Host -AsSecureString` PowerShell meteen afsluiten, en gewone
  `Read-Host` toont de regel die het las (een token zou in een CI-log belanden). Daarom leest `Read-NexusAnswer` een
  geheim dan met `Read-NexusInputLine` (`[Console]::In.ReadLine()`, niets op het scherm). Is de invoer op, dan geeft
  `Read-Host` `$null`: in plaats van eindeloos opnieuw te vragen stopt de vraag met `NexusFleet.InputEnded`. Zo kun
  je de wizard ook met antwoorden uit een bestand doorlopen, wat het testen van het hele pad makkelijk maakt.
- **Eén tekstfunctie.** `Write-NexusSetupMessage` schrijft naar de *information stream*: de tekst mengt nooit met de
  objecten die de wizard teruggeeft, en de tests kunnen controleren welke uitleg getoond werd. `Write-Host` zou
  PSScriptAnalyzer afkeuren.
- **Geen kluis aanmaken.** Of NexusFleet geheimen zonder kluis bewaart (K20), beslist Tom nog. De wizard bewaart
  daarom alleen als het nu al kan, en anders gelden de geheimen voor deze run.
- **`-InputObject` in plaats van de pipeline.** Hetzelfde resultaat, maar een mock van een cmdlet met pipeline-invoer
  wordt per object opgeroepen; met `-InputObject` is de test eenvoudiger en de code even duidelijk.
- **Geen dashboard.** Een scherm dat zichzelf ververst is monitoring, en dat hoort bij het Final Work (NexusWatch). Het
  menu `Show-NexusFleet` ([tui.md](tui.md)) ververst daarom ook niet vanzelf.

## 5. PowerShell-concepten

- **Splatting** (`Connect-NexusInfra @connect`):
  https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_splatting
- **`while`, `break` en `continue`:**
  https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_while en
  https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_continue
- **`try`/`catch` en `$_` bewaren** (`$caught = $_`):
  https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_try_catch_finally
- **`Write-Information` en de streams:**
  https://learn.microsoft.com/powershell/module/microsoft.powershell.utility/write-information
- **`Read-Host -AsSecureString`:** https://learn.microsoft.com/powershell/module/microsoft.powershell.utility/read-host
- **`ShouldProcess`, `-WhatIf`, `-Confirm:$false`:**
  https://learn.microsoft.com/powershell/scripting/learn/deep-dives/everything-about-shouldprocess
- **Pester `Mock` en `$PesterBoundParameters`:** https://pester.dev/docs/usage/mocking

## 6. Zelf proberen

```powershell
Import-Module ./NexusFleet.psd1 -Force

# Alles, met het plan maar zonder te installeren of iets te onthouden
Start-NexusFleetSetup -WhatIf

# Echt
Start-NexusFleetSetup

# Fouten zien
#   adres van het panel: panel.voorbeeld.be      → "That is not an address ..."
#   SSH-gebruiker: Azure User                    → "user 'Azure User' is not a Linux user name"
#   een VM die uit staat                         → FAILED Reachable ... Fix: ..., dan retry of skip

# Tests
Import-Module Pester -MinimumVersion 5.0 -MaximumVersion 5.99
Invoke-Pester -Path ./tests/public/Start-NexusFleetSetup.Tests.ps1, ./tests/utils/Read-NexusSetupHost.Tests.ps1 -Output Detailed
```

## 7. Controlevragen

1. Waarom heeft de wizard geen eigen regels voor een adres of een gebruikersnaam, en hoe controleert
   `Read-NexusSetupField` dan één veld?
2. Waarom gaat elke vraag via `Read-NexusAnswer`, en hoe gebruiken de tests dat?
3. Wat gebeurt er met de geheimen als er geen kluis is, en waarom maakt de wizard er geen aan?
4. Waarom wordt de config in stap 3 opnieuw gelezen?
5. Hoe zorgt de wizard ervoor dat er niets geïnstalleerd wordt vóór je het plan zag?
6. Waarom erft `Install-NexusNode` de `-WhatIf` van de wizard vanzelf, maar `Invoke-NexusHostBootstrap` niet?
7. Waarom vraagt de wizard nog iets over TLS, terwijl Caddy vanzelf aanstaat?
