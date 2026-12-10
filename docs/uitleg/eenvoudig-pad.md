# Het eenvoudige pad: verbinden, broker-adres, `Add-NexusNode`

> Uitleg gegenereerd met Claude Code als studiemateriaal. Niet mijn leerlogboek.

_Stand: `feature/simple-path` (#196, #197, #198), na de eerste demo op de lab-VM's._

## 1. Wat het doet

Een VM toevoegen als node kan nu zonder één bestand te schrijven. `Connect-NexusInfra -BaseUrl` vraagt zelf het
API-token en onthoudt het adres en het token. Het broker-adres is standaard dat van het panel. `Add-NexusNode
-Address` maakt van één of enkele machines een node, zonder inventarisbestand, en onthoudt ze voor later.

## 2. Waar het staat

| Pad | Inhoud |
|---|---|
| `src/public/Connect-NexusFleet.ps1` | Token vragen als er geen is, `-BaseUrl` en `-AllowUnencryptedHttp` onthouden. `Connect-NexusInfra` (de korte vorm) geeft zijn parameters gewoon door |
| `src/utils/Save-NexusUserConfig.ps1`, `ConvertTo-NexusPsd1.ps1` | Een instelling in `config.psd1` van de gebruikersmap schrijven |
| `src/utils/Get-NexusConfig.ps1` | Een lege `Broker.Host` wordt de host van `Api.BaseUrl` |
| `src/utils/ConvertTo-NexusHostList.ps1` | De controles van een host, gedeeld door `Import-NexusInventory` en `Add-NexusNode` |
| `src/public/Add-NexusNode.ps1` | De nieuwe cmdlet |
| `src/utils/Save-NexusUserInventory.ps1` | Schrijft de nieuwe nodes in `inventory.json` van de gebruikersmap (K21) |
| `src/public/Import-NexusInventory.ps1` | Zonder `-Path`: die `inventory.json` |
| `tests/public/Connect-NexusInfra.Tests.ps1`, `Add-NexusNode.Tests.ps1`, `tests/utils/Save-NexusUserConfig.Tests.ps1`, `ConvertTo-NexusHostList.Tests.ps1` | De tests |

## 3. Hoe het werkt

**Het token vragen** (`Connect-NexusFleet`, en dus ook `Connect-NexusInfra`). Zonder `-Token` probeert de cmdlet eerst het bewaarde token. Lukt dat
niet omdat er niets bewaard is, dan vraagt hij het zelf:

```powershell
catch {
    $caught = $_
    $nothingStored = $caught.FullyQualifiedErrorId -like 'NexusFleet.TokenNotStored*' -or ...
    if (-not $nothingStored) {
        $PSCmdlet.ThrowTerminatingError($caught)
    }
    $Token = Read-NexusAnswer -Prompt "API token for $BaseUrl" -AsSecureString
```

Alleen "niets bewaard" leidt tot de vraag; een andere fout (een kapotte config) wordt gewoon gemeld. Een leeg
antwoord geeft `NexusFleet.TokenEmpty`. Na een geslaagde verbinding wordt een gevraagd token bewaard. Lukt dat niet
(geen SecretManagement of geen kluis), dan blijft de verbinding werken en zegt een waarschuwing dat de volgende sessie
opnieuw vraagt.

**Onthouden.** Pas als de verbinding gelukt is (zo wordt een tikfout in het adres nooit onthouden):

```powershell
if ($PSBoundParameters.ContainsKey('BaseUrl')) {
    $remember['Api.BaseUrl'] = $BaseUrl
}
...
$settingsPath = Save-NexusUserConfig -Setting $remember
```

`Save-NexusUserConfig` leest `config.psd1` (als het bestaat), zet de nieuwe waarden erin en schrijft het hele bestand
opnieuw met `ConvertTo-NexusPsd1`. Die functie roept zichzelf aan voor een geneste tabel (*recursie*) en schrijft
tekst die `Import-PowerShellDataFile` weer kan lezen. Daarna leest `Connect-NexusFleet` de config opnieuw: wint een
lokaal bestand met een ander adres, dan volgt een waarschuwing.

**Het broker-adres** (`Get-NexusConfig`), na de controle van alle regels:

```powershell
if ($config.Broker.Host -eq '') {
    $config.Broker.Host = ([uri]$config.Api.BaseUrl).Host.Trim('[', ']')
}
```

`[uri]` haalt de host uit de URL; een IPv6-adres staat daar tussen haakjes, die `Trim` weghaalt.

**`Add-NexusNode`.** Per adres maakt de cmdlet een hashtable met dezelfde velden als een inventaris:

```powershell
$nodeName = 'node-' + ($item.ToLowerInvariant() -replace '[^a-z0-9]+', '-').Trim('-')
$entry = @{ name = $nodeName; address = $item; port = $Port; user = $User; location = $Location; reach = $Reach }
```

Dan dezelfde controles als bij een inventarisbestand (`ConvertTo-NexusHostList`). Een probleem stopt alles met
`NexusFleet.HostInvalid`, vóór er iets aangeraakt wordt. Anders:

```powershell
$results = @($list.Hosts | Install-NexusNode @install)
```

Dat is de gewone installatie, met de gewone preflight en stappen. `-WhatIf` hoeft niet doorgegeven te worden:
`$WhatIfPreference` wordt geërfd. Tot slot worden de hosts die nu een gezonde node zijn bewaard met
`Save-NexusUserInventory`, na `ShouldProcess`.

**Veel machines tegelijk (#231, #232, #233).** `Add-NexusNode` neemt adressen ook uit de pipeline. Daarvoor staat bij
`-Address` `ValueFromPipeline`, en is de functie in drie blokken verdeeld:

```powershell
begin   { $addresses = [System.Collections.Generic.List[string]]::new() }
process { foreach ($item in $Address) { $text = "$item".Trim(); if ($text -and -not $text.StartsWith('#')) { $addresses.Add($text) } } }
end     { ... alles van hierboven, met $addresses ... }
```

`process` loopt één keer per regel van het tekstbestand; pas in `end` zijn alle adressen bekend en begint het werk.
Lege regels en `#`-commentaar worden overgeslagen (daarom `[AllowEmptyString()]`: anders weigert PowerShell elke lege
regel apart). Met `-Path` (een tweede *parameter set*, `Inventory`) leest `Add-NexusNode` een inventaris met
`Import-NexusInventory` en gaat daarna dezelfde weg: dus ook verse hosts uit een bestand worden klaargezet. En in een
inventaris zijn alleen nog het adres en de gebruiker verplicht: `ConvertTo-NexusHostList` vult een ontbrekende naam in
met `node-<adres>` en een ontbrekende locatie met `default`.

## 4. Waarom zo

- **Het token zelf vragen.** Tom typte bij de demo het token als *prompt* van `Read-Host` (F7), waardoor het
  leesbaar op het scherm en in de geschiedenis stond. Als de cmdlet zelf vraagt, met de vraag als prompt, kan dat
  niet meer gebeuren.
- **Onthouden na succes, niet ervoor.** Een adres met een tikfout zou anders bij elke volgende sessie terugkomen.
- **Een `.psd1` schrijven in plaats van JSON.** De config is overal `.psd1`; met JSON zouden getallen als `[long]`
  terugkomen, terwijl de regels van `Get-NexusConfig` `[int]` verwachten.
- **Het broker-adres afleiden.** In NexusInfra draait de broker op de control plane; twee keer hetzelfde adres
  ingeven (F2) is overbodig. Wie een ander adres nodig heeft, zet `Broker.Host` gewoon zelf.
- **Geen tweede installatiepad.** `Add-NexusNode` had zijn eigen preflight en stappen kunnen krijgen. Verworpen:
  dan zouden twee wegen uit elkaar groeien. Daarom verhuisden de controles naar `ConvertTo-NexusHostList` (een
  `refactor`-commit zonder gedragswijziging) en roept `Add-NexusNode` gewoon `Install-NexusNode` aan.
- **Veel machines via dezelfde voordeur.** `Install-NexusNode` met een inventaris kon al honderd hosts tegelijk, maar
  zette geen verse hosts klaar en vroeg een naam per host. In plaats van dat klaarzetten ook in `Install-NexusNode`
  te stoppen (de kern van het MVP, die nooit iets vraagt), kreeg `Add-NexusNode` de pipeline en `-Path`.
- **Alleen geslaagde hosts onthouden** (K21): een mislukte host zou anders als probleem en als drift blijven terugkomen.

## 5. PowerShell-concepten

- **`$PSBoundParameters.ContainsKey`** (werd een parameter echt meegegeven?):
  https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_automatic_variables
- **`FullyQualifiedErrorId`** van een fout: https://learn.microsoft.com/dotnet/api/system.management.automation.errorrecord.fullyqualifiederrorid
- **Splatting** (`Install-NexusNode @install`): https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_splatting
- **`$WhatIfPreference` en `ShouldProcess`:**
  https://learn.microsoft.com/powershell/scripting/learn/deep-dives/everything-about-shouldprocess
- **`Import-PowerShellDataFile`:** https://learn.microsoft.com/powershell/module/microsoft.powershell.utility/import-powershelldatafile
- **`ValidateScript` met `ErrorMessage`:**
  https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_functions_advanced_parameters
- **`ConvertFrom-Json -AsHashtable`:** https://learn.microsoft.com/powershell/module/microsoft.powershell.utility/convertfrom-json
- **`begin`/`process`/`end` en `ValueFromPipeline`:**
  https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_functions_advanced_methods
- **Parameter sets** (`-Address` of `-Path`, nooit samen):
  https://learn.microsoft.com/powershell/scripting/developer/cmdlet/cmdlet-parameter-sets

## 6. Zelf proberen

```powershell
Import-Module ./NexusFleet.psd1 -Force

# Eerste keer: vraagt het token, onthoudt adres en token
Connect-NexusInfra -BaseUrl https://panel.voorbeeld.be
Get-Content (Join-Path (& (Get-Module NexusFleet) { Get-NexusUserFolder }) 'config.psd1')

# Volgende sessie: niets meer nodig
Connect-NexusInfra

# Het afgeleide broker-adres
(& (Get-Module NexusFleet) { Get-NexusConfig }).Broker.Host

# Een VM toevoegen: eerst het plan, dan echt
Add-NexusNode -Address 20.31.4.5 -User azureuser -KeyFile ~/.ssh/azure.pem -WhatIf
Add-NexusNode -Address 20.31.4.5 -User azureuser -KeyFile ~/.ssh/azure.pem
Get-NexusFleetStatus

# Veel machines: één adres per regel, of een inventaris met alleen adressen
Set-Content ./machines.txt "# lab`n192.168.0.50`n192.168.0.51"
Get-Content ./machines.txt | Add-NexusNode -User tom -WhatIf
Add-NexusNode -Path ./config/inventory.example.json -WhatIf

# Fouten zien
Add-NexusNode -Address -oProxyCommand=x -User fleet            # NexusFleet.HostInvalid, niets aangeraakt
Add-NexusNode -Address 1.2.3.4, 1.2.3.5 -User fleet -Name a    # -Name kan maar bij één adres

# Tests
Invoke-Pester -Path ./tests/public/Connect-NexusInfra.Tests.ps1, ./tests/public/Connect-NexusFleet.Tests.ps1, ./tests/public/Add-NexusNode.Tests.ps1 -Output Detailed
```

## 7. Controlevragen

1. Wanneer vraagt `Connect-NexusFleet` het token zelf, en waarom niet bij elke fout van `Get-NexusStoredToken`?
2. Waarom wordt `-BaseUrl` pas onthouden na een geslaagde verbinding?
3. Waarom schrijft `ConvertTo-NexusPsd1` een `.psd1` en geen JSON?
4. Hoe zorgt `Add-NexusNode` ervoor dat er geen tweede installatiepad is, en hoe komt `-WhatIf` bij `Install-NexusNode`?
5. Waarom bewaart `Add-NexusNode` alleen de hosts die gelukt zijn?
6. Waarom begint het echte werk van `Add-NexusNode` pas in het `end`-blok, en niet in `process`?
