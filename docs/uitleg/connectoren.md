> Uitleg gegenereerd met Claude Code als studiemateriaal. Niet mijn leerlogboek.

# Connectoren: NexusFleet voor meer dan één platform

Dit bestand groeit mee met de extra "connectoren" (K15, `docs/connectors.md`). Deze versie gaat over het eerste
deel: het register van connectoren en de stappen per platform.

## 1. Wat het doet

NexusFleet maakt van Linux-servers nodes van een platform. Tot nu toe was dat platform altijd NexusInfra. Een
**connector** bundelt alles wat bij één platform hoort: zijn naam, zijn configuratie en zijn eigen
installatiestappen. De sleutel `Platform` in de config kiest welke connector een run gebruikt. De rest van NexusFleet
(inventaris, ssh, preflight, de stap-runner, de parallelle lus, logging) blijft hetzelfde voor elk platform.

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

## 4. Waarom zo

- **Hetzelfde patroon als de stappen.** De stappen melden zich al aan in een register (K6, `Register-NexusStep`).
  Een connector doet hetzelfde. Een platform toevoegen is dus een map toevoegen, zoals een stap toevoegen een bestand
  toevoegen is. Het alternatief, `if ($platform -eq ...)` in elke functie, zou bij elk nieuw platform alle bestanden
  raken.
- **Een map per platform in de module, geen aparte module per platform.** Dat laatste (zoals SecretManagement met
  zijn extensies) is meer publicatie- en versiewerk voor twee platformen; de map kan later nog een module worden.
- **Geen config-sleutel verhuist.** `Api`, `Agent`, `Broker` blijven waar ze staan, zodat geen enkel lokaal
  configbestand breekt. De connector zegt alleen welke secties van hem zijn.
- **Eerst verhuizen, gedrag niet veranderen.** In deze stap gebeurt voor NexusInfra precies hetzelfde als ervoor:
  dezelfde stappen, in dezelfde volgorde. De bestaande tests en de demo in CI moeten ongewijzigd groen blijven.

## 5. PowerShell-concepten

- **Dot-sourcing** (een script in de huidige scope laden): https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_scripts#script-scope-and-dot-sourcing
- **`$script:`-variabelen** (één register voor de hele module): https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_scopes
- **`Get-ChildItem -Recurse`**: https://learn.microsoft.com/powershell/module/microsoft.powershell.management/get-childitem
- **`ThrowTerminatingError` met een fout-id**: https://learn.microsoft.com/dotnet/api/system.management.automation.cmdlet.throwterminatingerror
- **`ValidatePattern`**: https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_functions_advanced_parameters#validatepattern-validation-attribute

## 6. Zelf proberen

```powershell
$m = Import-Module ./NexusFleet.psd1 -Force -PassThru
& $m { Get-NexusConnector }                                     # de platformen die NexusFleet kent
& $m { Get-NexusStep -Connector 'NexusInfra' } | Select-Object Order, Name, Connector
& $m { Get-NexusStep -Connector 'Bestaatniet' }                  # NexusFleet.UnknownPlatform, met de lijst
Invoke-Pester -Path ./tests/core/Register-NexusConnector.Tests.ps1, ./tests/connectors -Output Detailed
```

## 7. Controlevragen

1. Wat is een connector, en wat hoort er wél en niet in?
2. Waarom mogen twee platformen elk een stap met dezelfde naam hebben, maar een platform niet een stap met de naam
   van een gedeelde stap?
3. Hoe weet `Install-NexusNode` welke stappen hij moet draaien?
4. Waarom verhuizen de config-sleutels van NexusInfra niet naar een eigen sectie?
5. Wat moet je allemaal toevoegen om een tweede platform te ondersteunen?
