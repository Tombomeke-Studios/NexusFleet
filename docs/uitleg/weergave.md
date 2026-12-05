> Uitleg gegenereerd met Claude Code als studiemateriaal. Niet mijn leerlogboek.

# Weergave: standaardtabellen voor de resultaten

## 1. Wat het doet

De cmdlets van NexusFleet geven objecten terug, geen tekst. Zonder extra uitleg toont PowerShell zo'n object als een
lange lijst van al zijn eigenschappen, ook de geneste (`Steps`, `Preflight`, `Checks`). Een weergavebestand zegt tegen
PowerShell: toon dit soort object standaard als een tabel met deze kolommen. Je hoeft dus niet meer zelf
`Format-Table Host, Success, Changed, Step, Error -Wrap` te typen.

## 2. Waar het staat

| Bestand | Wat |
|---|---|
| `NexusFleet.format.ps1xml` | De tabellen, één `<View>` per resultaattype |
| `NexusFleet.psd1` | `FormatsToProcess = @('NexusFleet.format.ps1xml')`: laadt het bestand mee met de module |
| `tools/Build-NexusModule.ps1` | Neemt het bestand op in de gebouwde module |
| `tests/NexusFleet.Tests.ps1` | Controleert per type de kolommen van de standaardweergave |

## 3. Hoe het werkt

1. Elke cmdlet geeft zijn resultaat een typenaam, bijvoorbeeld `PSTypeName = 'NexusFleet.InstallResult'`.
2. Bij `Import-Module` leest PowerShell `FormatsToProcess` uit het manifest en laadt het weergavebestand.
3. Komt er een object op het scherm, dan zoekt PowerShell een `<View>` waarvan `<ViewSelectedBy>` die typenaam noemt.
   Gevonden: die tabel wordt gebruikt.

   ```xml
   <ViewSelectedBy>
     <TypeName>NexusFleet.InstallResult</TypeName>
   </ViewSelectedBy>
   ```

4. `<TableHeaders>` zijn de kolomtitels, `<TableColumnItems>` de eigenschappen die erin komen, in dezelfde volgorde.
   `<Wrap />` laat lange tekst (een foutmelding) over meerdere regels lopen in plaats van hem af te kappen met `...`.
5. Bij `Sync-NexusFleet` is `Differences` een lijst. Daar staat een `<ScriptBlock>` in plaats van een
   `<PropertyName>`: `$_.Differences -join [Environment]::NewLine` zet elk verschil op een eigen regel.

## 4. Waarom zo

- **Alleen de weergave verandert.** Het object houdt al zijn eigenschappen. `Select-Object`, `Where-Object`,
  `Export-Csv` en `Format-List *` werken zoals voordien. Het alternatief, in de cmdlet een kleiner object teruggeven,
  zou informatie weggooien die je later nodig hebt (`Steps`, `Checks`).
- **Niet `Format-Table` in de cmdlet zelf.** Dan zou de cmdlet tekst teruggeven en geen objecten meer, en werkt de
  pipeline niet meer (regel uit `CLAUDE.md`: "return objects, never formatted text").
- **De kolommen** zijn de kolommen die bij de eerste demo op de lab-VM's telkens met de hand gekozen werden.
- **Een test per type**, zodat een hernoemde eigenschap meteen opvalt in plaats van als lege kolom.

## 5. PowerShell-concepten

- **Format files (`.format.ps1xml`):**
  https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_format.ps1xml
- **`FormatsToProcess` in een modulemanifest:**
  https://learn.microsoft.com/powershell/scripting/developer/module/how-to-write-a-powershell-module-manifest
- **Typenamen van een object (`PSObject.TypeNames`, `PSTypeName`):**
  https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_pscustomobject
- **`Out-String -Width`** (gebruikt in de test): https://learn.microsoft.com/powershell/module/microsoft.powershell.utility/out-string

## 6. Zelf proberen

```powershell
Import-Module ./NexusFleet.psd1 -Force
Import-NexusInventory ./config/inventory.json | Test-NexusHost            # meteen een tabel
Import-NexusInventory ./config/inventory.json | Test-NexusHost | Format-List *   # alle eigenschappen
(Import-NexusInventory ./config/inventory.json | Test-NexusHost)[0].Checks  # de geneste controles

# Zien hoe het zonder weergave was: het object zonder zijn typenaam
$r = (Import-NexusInventory ./config/inventory.json | Test-NexusHost)[0]
$r.PSObject.TypeNames.Remove('NexusFleet.PreflightResult'); $r
```

## 7. Controlevragen

1. Hoe weet PowerShell welke tabel het voor een object moet gebruiken?
2. Waarom zet de cmdlet niet zelf `Format-Table` op zijn uitvoer?
3. Wat doet `<Wrap />`, en waarom staat het er voor de kolom `Error`?
4. Waarom staat er bij `Differences` een scriptblok in plaats van een eigenschapsnaam?
5. Gaan er eigenschappen verloren door de standaardweergave? Hoe toon je ze allemaal?
