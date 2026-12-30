# Rolling onderhoud

> Uitleg gegenereerd met Claude Code als studiemateriaal. Niet mijn leerlogboek.

_Stand: `Update-NexusNode` (#187). De derde extra uit het voorstel, met het verplaatsen van servers (#188)._

## 1. Wat het doet

`Update-NexusNode` zet een nieuwe versie van de agent op elke node, zonder dat de hele vloot tegelijk plat gaat. Het
doet de nodes één na één: zet de node in onderhoud, maakt de agent opnieuw, wacht tot de node weer gezond is, en haalt
hem uit onderhoud. Gaat er bij één node iets mis, dan stopt het daar en blijven de andere nodes onaangeroerd.

## 2. Waar het staat

| Pad | Inhoud |
|---|---|
| `src/public/Update-NexusNode.ps1` | De cmdlet: de nodes na elkaar, vragen per node, stoppen bij de eerste fout |
| `src/core/Invoke-NexusHostMaintenance.ps1` | Het werk voor één node: onderhoud aan, servers, upgrade, onderhoud uit |
| `src/core/Invoke-NexusServerStop.ps1` | Servers stoppen en wachten tot ze echt gestopt zijn |
| `src/core/Get-NexusMoveTarget.ps1` | Welke nodes een server kunnen overnemen, de beste eerst |
| `src/core/Invoke-NexusServerMove.ps1` | Eén server verplaatsen; weigert een node, dan de volgende |
| `src/connectors/NexusInfra/Connector.ps1` | `MoveServer`: de API-oproepen voor het verplaatsen |
| `config/nexusinfra.psd1` | De sectie `Maintenance`: `Servers` (`Keep`, `Stop` of `Move`), `StopTimeoutSeconds` en `MoveTimeoutSeconds` |
| `tests/core/Invoke-NexusHostMaintenance.Tests.ps1` | Eén node tegen een klein nep-paneel |
| `tests/public/Update-NexusNode.Tests.ps1` | Het "rolling" deel: volgorde, stoppen, `-WhatIf` |
| `tests/public/Update-NexusNode.Integration.Tests.ps1` | Echt, in het node-lab (draait in CI) |

## 3. Hoe het werkt

### De nodes na elkaar, niet parallel

Alle andere cmdlets doen de servers tegelijk (`Invoke-NexusHostLoop`). Hier juist niet: de cmdlet loopt met een
gewone `foreach` over de nodes. Na de eerste mislukte node krijgt de rest een resultaat `NotRun`, zonder dat er
iets voor gebeurt:

```powershell
foreach ($hostInfo in $hosts) {
    if ($failedNode) {
        [pscustomobject]@{ ...; Outcome = 'NotRun'; Error = "not run: $failedNode failed first, ..." }
        continue
    }
    $planOnly = -not $PSCmdlet.ShouldProcess($hostInfo.Name, "Rolling maintenance: ...")
    $result = Invoke-NexusHostMaintenance @maintenance
    if (-not $result.Success) {
        $failedNode = $hostInfo.Name
    }
    $result
}
```

Omdat alles in dezelfde runspace gebeurt, mag `ShouldProcess` hier gewoon per node in de lus staan. In
`Install-NexusNode` kan dat niet: daar moet het vóór de parallelle lus.

### Eén node: zes stukken, in deze volgorde

`Invoke-NexusHostMaintenance` houdt in `$result.Step` bij waar het is, zodat een fout altijd zegt waar ze gebeurde.

1. **Node**: `GET /nodes`. Is het geen node, dan is er geen agent om te upgraden: fout. Staat hij al in onderhoud,
   dan wordt hij overgeslagen (`Skipped`) en is dat geen fout.
2. **Drain**: `PATCH /nodes/<naam>/maintenance` met `{ maintenance = $true }`. NexusInfra zet er dan geen nieuwe
   servers op. Wat er draait, blijft draaien.
3. **StopServers** (alleen met `-Servers Stop`): de draaiende servers stoppen met `Invoke-NexusFleetAction`, en dan
   wachten tot NexusInfra ze gestopt meldt. Dat wachten is een teller, net als in
   `VerifyHealthy` (`Invoke-NexusServerStop`). Met `-Servers Move` verhuizen ze in plaats daarvan, zie hieronder:

   ```powershell
   $attempts = [math]::Max(1, [math]::Ceiling($Config.Maintenance.StopTimeoutSeconds / $Config.Health.PollIntervalSeconds))
   ```

4. **Upgrade**: de installatie, geforceerd, voor deze ene server:

   ```powershell
   $install = Install-NexusNode -InputObject $HostInfo -Force -ThrottleLimit 1 -Confirm:$false -WhatIf:$false @InstallParameter
   ```

   `-Force` maakt de `Test` van `AgentContainer` onwaar, dus de stap haalt het image van de config op en maakt de
   container opnieuw. Daarna wachten `VerifyHealthy` en `AgentReachable` tot de node weer gezond en bereikbaar is.
5. **Undrain**: dezelfde `PATCH` met `$false`.
6. **StartServers**: de servers uit stap 3 weer starten. Dat moet ná stap 5: NexusInfra weigert een server te starten
   op een node in onderhoud.

### Servers verplaatsen (`-Servers Move`)

NexusInfra verplaatst alleen een server die gestopt is. Daarom gaat het per server, in deze volgorde:

```powershell
foreach ($server in $running) {
    $stopped = @($server.Id)
    Invoke-NexusServerStop -Id $server.Id -Node $name -Config $Config
    $target = Invoke-NexusServerMove -Server $server -Config $Config -Session $Session
    $start = Invoke-NexusFleetAction -Action start -Id $server.Id -Confirm:$false -WhatIf:$false
    $stopped = @()
}
```

(Ingekort: de controle op `$start.Success` en het log staan er niet bij.) `$stopped` onthoudt welke servers nu door ons
platliggen. Dat is precies wat de `catch` en de `finally` moeten melden.

`Get-NexusMoveTarget` geeft de gezonde nodes die niet in onderhoud staan, die met de minste servers eerst. De connector
vraagt dan `POST /deployments/<id>/migrate`. NexusInfra antwoordt meteen en kopieert op de achtergrond, dus daarna vraagt
`MoveServer` telkens opnieuw of `migrating` nog waar is. Of het gelukt is, zegt `nodeId`: NexusInfra verandert dat pas als
alles aangekomen is.

Lukt het op geen enkele node, dan staat de server onveranderd op zijn eigen node. De `catch` haalt de node eerst uit
onderhoud en start de server dan weer. Na een time-out doet hij dat niet: NexusInfra kan nog aan het kopiëren zijn. Zie K49.

### Een valkuil: `ForEach-Object Name` in een dry run

`$nodes | ForEach-Object Name` lijkt hetzelfde als `$nodes.Name`, maar de korte vorm kent zelf `-WhatIf`. Die erft hij van
`Update-NexusNode -WhatIf`, en dan drukt hij een regel af en geeft hij **niets** terug. In het lab leek er daardoor geen andere
node te zijn, en het plan van `-Servers Stop` toonde al langer geen servers. Nu staat er overal een `foreach` of een
scriptblok, en een test zoekt de korte vorm in de hele module.

### Als er iets misgaat

Alles staat in één `try`. In de `catch` gebeuren twee dingen:

```powershell
if ($drained) {
    & $setMaintenance $false
}
if ($stopped.Count -gt 0 -and $result.Step -ne 'StartServers') {
    $result.Error += " The server(s) stopped for this upgrade are still stopped: ..."
}
```

De node gaat terug uit onderhoud, omdat hij er vóór de run ook niet in stond. De gestopte servers worden niet
automatisch herstart: na een mislukte upgrade is de node offline, en starten zou toch geweigerd worden. Het resultaat
zegt welke servers nog gestopt zijn.

**Ctrl+C is geen fout (#328).** Stopt iemand de cmdlet, dan slaat PowerShell de `catch` over; alleen `finally` draait dan
nog. Vroeger bleef de node zo in onderhoud staan, en sloeg de volgende run hem over ("al in onderhoud"). Nu kijkt `finally`
of de node nog in onderhoud staat, haalt hem eruit en noemt de servers die nog gestopt zijn:

```powershell
finally {
    if ($drained) {
        Write-Warning $message
        & $setMaintenance $false
    }
}
```

`$drained` staat na een gewone afloop, en na de `catch`, al op `$false`. Dan doet `finally` dus niets.

## 4. Waarom zo

- **De upgrade ís de installatie.** Er is geen aparte upgradestap. Zo maakt de upgrade de agent met exact dezelfde
  instellingen die `Install-NexusNode` en `Sync-NexusFleet` controleren, inclusief de drie die stil falen. De
  alternatieve aanpak (een eigen stap "agent upgraden") zou dezelfde kennis op twee plaatsen zetten. Zie K16.
- **Na elkaar, niet parallel.** "Rolling" betekent dat er altijd maar één node uit de pool is. Een slechte versie
  breekt dan één node, niet de hele vloot, en "stop bij de eerste fout" betekent iets duidelijks.
- **Standaard blijven de servers draaien.** Een agent die opnieuw start, stopt de servers niet (het zijn eigen
  containers). Stoppen is dus alleen nodig als je ook aan de machine zelf wil werken; daarvoor is `-Servers Stop`.
- **Een node die al in onderhoud stond, blijft van je af.** Iemand heeft hem bewust uit de pool gehaald. De run zet
  de onderhoudsstand altijd terug zoals hij hem vond.
- **Interne cmdlets hergebruiken.** De node-functie roept `Install-NexusNode`, `Get-NexusServer` en
  `Invoke-NexusFleetAction` aan. Dat kan omdat alles in dezelfde runspace loopt. Het nadeel: elke aanroep van
  `Install-NexusNode` en `Invoke-NexusFleetAction` maakt een eigen logmap. Dat is dezelfde keuze als bij
  `Sync-NexusFleet`.

## 5. PowerShell-concepten

| Concept | Wat het is | Meer |
|---|---|---|
| `ConfirmImpact = 'High'` | Bij een cmdlet met hoge impact vraagt PowerShell standaard bevestiging, ook zonder `-Confirm`. `-Confirm:$false` slaat dat over. | [about_Functions_CmdletBindingAttribute](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_functions_cmdletbindingattribute) |
| `$PSCmdlet.ShouldProcess` | Vraagt (of meldt bij `-WhatIf`) of een actie mag. Geeft `$false` terug bij `-WhatIf` of bij "nee". | [ShouldProcess](https://learn.microsoft.com/powershell/scripting/learn/deep-dives/everything-about-shouldprocess) |
| `-WhatIf:$false`, `-Confirm:$false` | Doorgeven aan een cmdlet die je zelf aanroept, zodat die niet opnieuw vraagt of een geërfde `-WhatIf` overneemt. | [about_Preference_Variables](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_preference_variables) |
| `$PSCmdlet.ThrowTerminatingError` | Stopt de cmdlet met een fout die een eigen id heeft (`NexusFleet.MaintenanceUnsupported`), zodat een script erop kan reageren. | [ThrowTerminatingError](https://learn.microsoft.com/dotnet/api/system.management.automation.cmdlet.throwterminatingerror) |
| `try` / `catch` met opruimen | In de `catch` eerst de fout bewaren, dan opruimen; een tweede `try` rond het opruimen zodat die fout de eerste niet verbergt. | [about_Try_Catch_Finally](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_try_catch_finally) |
| Splatting (`@InstallParameter`) | Een hashtable als parameters doorgeven; een lege hashtable geeft geen parameters mee. | [about_Splatting](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_splatting) |
| `Mock` met een nep-paneel | De test vervangt `Invoke-NexusApi`, `Get-NexusServer`, `Invoke-NexusFleetAction` en `Install-NexusNode`, en houdt in `$panel.Calls` bij wat er in welke volgorde gebeurde. | [Pester Mock](https://pester.dev/docs/usage/mocking) |

## 6. Zelf proberen

In het node-lab (`./lab/node-lab/Start-NodeLab.ps1`), na `Connect-NexusInfra` en `Install-NexusNode`:

```powershell
$hosts = Import-NexusInventory ./lab/node-lab/.keys/inventory.lab.json

# Het plan, er verandert niets:
$hosts | Update-NexusNode -WhatIf

# Echt, zonder te vragen. Kijk intussen in het paneel: telkens staat er één node in onderhoud.
$hosts | Update-NexusNode -Confirm:$false

# De agent is nieuw: de container is pas gemaakt.
ssh -p 2231 -i ./lab/node-lab/.keys/id_ed25519 fleet@127.0.0.1 "sudo docker ps --format '{{.Names}} {{.CreatedAt}}'"
```

Zien falen:

```powershell
# Een node die al in onderhoud staat (zet hem in het paneel op "drain"): Skipped, en hij blijft in onderhoud.
$hosts | Update-NexusNode -Confirm:$false | Format-Table Host, Outcome, Detail

# Een server die geen node is, tussen twee nodes: de laatste krijgt NotRun.
$fake = $hosts[0].PSObject.Copy(); $fake.Name = 'node-bestaat-niet'
$hosts[0], $fake, $hosts[1] | Update-NexusNode -Confirm:$false | Format-Table Host, Outcome, Error
```

De tests:

```powershell
Invoke-Pester -Path ./tests/core/Invoke-NexusHostMaintenance.Tests.ps1, ./tests/public/Update-NexusNode.Tests.ps1 -Output Detailed
```

## 7. Controlevragen

1. Waarom loopt `Update-NexusNode` met een gewone `foreach` en niet via `Invoke-NexusHostLoop` zoals de andere
   cmdlets? Wat zou er misgaan met "stop bij de eerste fout" als het parallel liep?
2. Waarom worden de gestopte servers pas ná het uit onderhoud halen weer gestart, en niet ervoor?
3. Na een mislukte upgrade haalt de cmdlet de node toch uit onderhoud. Waarom is dat veilig?
4. Wat doet `-Force` precies in de installatie, en waarom is dat genoeg om de agent te upgraden, ook als het image
   dezelfde naam (`:community`) houdt?
5. Waarom wordt een node die al in onderhoud stond overgeslagen in plaats van gewoon geüpgraded?
6. Wat gebeurt er met de node als je `Update-NexusNode` met Ctrl+C stopt, en waarom kan dat niet in de `catch` staan?
7. Waarom verplaatst `-Servers Move` één server tegelijk, en start hij hem meteen?
8. Waarom probeert NexusFleet na een time-out geen andere node, en na een weigering wel?
