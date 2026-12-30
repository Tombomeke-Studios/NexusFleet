# Stappen en rollback

> Uitleg gegenereerd met Claude Code als studiemateriaal. Niet mijn leerlogboek.

_Stand: het stappencontract en de step runner (#27). De vier echte stappen en hoe `Install-NexusNode` ze gebruikt:
zie `installatie.md`._

## 1. Wat het doet

Een server een node maken bestaat uit een paar stappen na elkaar. Elke stap kan drie dingen: **controleren** of
hij al gedaan is, hem **uitvoeren**, en hem **terugdraaien**. De step runner werkt de stappen voor één server
af. Is een stap al in orde, dan slaat hij die over; daardoor verandert een tweede run niets. Mislukt een stap,
dan draait hij terug wat hij zelf gedaan heeft, zodat er geen half geïnstalleerde server achterblijft.

## 2. Waar het staat

| Pad | Inhoud |
|---|---|
| `src/core/Register-NexusStep.ps1` | Het stappencontract en het register (`$script:NexusStepRegistry`) |
| `src/core/Get-NexusStep.ps1` | De geregistreerde stappen, gesorteerd op `Order` |
| `src/core/Invoke-NexusStepSequence.ps1` | De runner: Test → Apply, rollback bij een fout, `-PlanOnly` voor de dry run |
| `src/steps/` | Hier komt per stap één bestand (fase 3) |
| `tests/core/Register-NexusStep.Tests.ps1`, `Invoke-NexusStepSequence.Tests.ps1` | 6 + 11 tests met nep-stappen |

## 3. Hoe het werkt

**1. Een stap registreert zichzelf.** Later staat in `src/steps/` bijvoorbeeld een bestand `Docker.ps1` met:

```powershell
Register-NexusStep -Name 'Docker' -Order 10 -Description 'Install Docker Engine' `
    -Test     { param($Context) <# is Docker er al? $true of $false #> } `
    -Apply    { param($Context) <# installeer Docker #> } `
    -Rollback { param($Context) <# verwijder wat Apply installeerde #> }
```

De loader laadt eerst `src/core` (dus `Register-NexusStep` bestaat al) en daarna `src/steps`. Elke stap komt zo
in het register. `Register-NexusStep` weigert een tweede stap met dezelfde naam of dezelfde `Order`, zodat de
volgorde nooit dubbelzinnig is.

**2. De runner werkt de stappen af** voor één host:

```powershell
$result = Invoke-NexusStepSequence -HostName 'web01' -Step (Get-NexusStep) -Context $stepContext -RunContext $run
```

Per stap, op volgorde van `Order`:

1. `& $current.Test $Context`. Het antwoord moet `$true` of `$false` zijn; iets anders is een fout (zo valt een
   slordige Test meteen op).
2. `$true`: **AlreadyDone**, door naar de volgende stap.
3. `$false` en `-PlanOnly`: **WouldApply** (dry run), door naar de volgende stap.
4. `$false`: `& $current.Apply $Context` → **Applied**.
5. Gooit Test of Apply een fout: **Failed**, en de lus stopt (`break`). De stappen erna blijven **NotRun**.

**3. Terugdraaien.** Na een fout loopt een tweede lus **achteruit** vanaf de mislukte stap:

```powershell
$wasTouched = ($i -eq $failedIndex -and $failedPhase -eq 'Apply') -or $outcomes[$i].Outcome -eq 'Applied'
```

Alleen stappen die deze run zelf aanraakte, worden teruggedraaid: elke **Applied**-stap, en de mislukte stap als
zijn Apply al begonnen was (die kan half gelukt zijn). Een **AlreadyDone**-stap blijft staan. Faalt een rollback,
dan wordt dat genoteerd (`Rollback = 'Failed'`) en gaan de andere rollbacks gewoon door. Faalt de rollback van de
mislukte stap zelf, dan komt de fout van de rollback **achter** die van de Apply (`Apply ... failed: ...; Rollback
... failed: ...`), en niet in de plaats ervan: anders zou je niet meer zien waarom de stap mislukte (#118).

**4. Het resultaat** is één object per host:

```text
Host     : web01
Success  : False
PlanOnly : False
Step     : c                                   (de stap die faalde)
Error    : Apply of step 'c' failed: ...
Steps    : a AlreadyDone · b Applied (Rollback Done) · c Failed (Rollback Done) · d NotRun
```

Met `-RunContext` schrijft de runner elke uitkomst ook naar het logbestand van die host (`Write-NexusLog`).

### Terugzetten wat er was, en opruimen na succes (#243, #244, K26)

Een rollback die alleen weghaalt, is niet genoeg als de run iets **verving**. Neem `Install-NexusNode -Force` op een
node die al werkt: de oude agent moest weg om de nieuwe te starten. Faalde daarna een controle, dan haalde de rollback
ook de nieuwe weg, en had de node géén agent meer. Daarom:

1. `Apply` van `AgentContainer` stopt de oude agent en hernoemt hem, in plaats van hem te verwijderen:

   ```bash
   sudo -n docker stop $name
   sudo -n docker rename $name $previous      # nexusinfra-node-agent-previous
   ```

   Het env-bestand gaat eerst naar `agent.env.previous`.
2. Faalt een latere stap, dan zet `Rollback` dat terug: de nieuwe container weg, de oude terug onder zijn naam,
   zijn env-bestand terug, `docker start`.
3. Lukt alles, dan ruimt een vierde, optionele fase van het stapcontract op: `Complete`. De runner roept die pas aan
   als **elke** stap van de host gelukt is, en alleen voor stappen die deze run toepaste:

   ```powershell
   if ($failedIndex -lt 0 -and -not $PlanOnly) {
       ... & $complete.Value $Context
   }
   ```

   Faalt het opruimen, dan is de host toch in orde; dat wordt een waarschuwing in het log, niets meer.

**Een rollback die niets mag doen (#279).** De runner draait ook de mislukte stap zelf terug als zijn `Apply` begonnen
was. Bij `AgentContainer` kon dat een werkende node offline halen: het image werd binnen het grote script gedownload,
vóór de oude agent opzij stond. Lukte `docker pull` niet (een tikfout in `Agent.Image` bij `Update-NexusNode`, een
registry die plat lag), dan deed de `Rollback` `docker rm -f` op de agent die nog gewoon draaide, en wiste zijn
env-bestand. Nu:

1. `Apply` doet de `docker pull` eerst, als een apart commando. Faalt dat, dan is er op de host nog niets veranderd.
2. Pas daarna zet `Apply` een vlag, en het grote script zet de oude agent als éérste opzij (vóór het nieuwe
   env-bestand geschreven wordt):

   ```powershell
   $Context.State.AgentChanged = $true
   ```
3. `Rollback` begint met die vlag. Zonder vlag heeft deze run de agent niet aangeraakt, dus is er niets terug te zetten:

   ```powershell
   if (-not $Context.State.AgentChanged) {
       return
   }
   ```

**Welke container is van mij? (#322)** De vlag was nog niet genoeg. Tussen `docker stop` en `docker rename` heeft de oude
agent nog de gewone naam. Weigerde Docker een van die twee, dan deed de rollback `docker rm -f` op de óude agent. De naam
zegt dus niet van wie een container is. Daarom:

1. `Invoke-NexusHostInstall` maakt per host één nummer: `State.InstallId`.
2. Elke stap start zijn container met dat nummer als label: `docker run ... --label nexusfleet.install=<nummer>`.
3. De rollback leest het label. Alleen een container met dít nummer mag weg.

Drie stappen vervangen een container (`AgentContainer`, `AgentProxy`, `PortainerAgent`). Hun gedeelde stuk staat één keer in
`src/utils/Get-NexusContainerUndoScript.ps1`. Daarna zegt de shellvariabele `$old` wat er aan de hand was: `kept` (de oude is
nooit verplaatst), `restored` (de oude is teruggehernoemd) of `none` (er was er geen). De stap gebruikt dat om te weten
welke bestanden hij moet terugzetten of weghalen.

`RegisterNode` onthoudt in zijn `Test` het record zoals het was (`State.PreviousRecord`); zijn `Rollback` stuurt die
oude naam, locatie en agentUrl terug met `POST /nodes`. Een outbound-agent waarvan de link werkt, houdt zijn eigen
link-token (op de host gelezen), want een nieuw token zou de link van de oude agent verbreken.

## 4. Waarom zo

- **Test vóór Apply maakt het idempotent.** Het voorstel vraagt dat "een tweede uitvoering niets wijzigt" (Klaar
  als, punt 2). Elke stap kijkt eerst of hij nodig is; bij de tweede run zegt elke Test `$true` en gebeurt er
  niets. Dat is getest: alle stappen AlreadyDone, geen enkele Apply.
- **Alleen terugdraaien wat deze run deed.** Als Docker al op de server stond voordat NexusFleet kwam, mag een
  mislukte agent-stap Docker niet verwijderen: andere software kan het gebruiken. Dat geldt ook binnen één stap
  (#249): staat Docker er wel maar antwoordt de daemon niet (gestopt, of Docker CE uit Docker's eigen repository),
  dan wordt de stap Docker toch uitgevoerd. `Apply` kijkt daarom eerst of het commando `docker` bestaat en onthoudt
  dat in `$Context.State.DockerInstalledByRun`. Bestaat het al, dan wordt alleen de daemon gestart (geen `apt-get
  install`, dat zou Docker CE vervangen), en de `Rollback` laat Docker dan staan:

  ```powershell
  if (-not $Context.State.DockerInstalledByRun) {
      ... 'Docker was installed before this run: it is left as it is' ...
      return
  }
  ```
- **Achteruit terugdraaien.** De agent-container hangt af van Docker. Eerst de container weg, dan Docker; andersom
  kan niet.
- **Hernoemen in plaats van naast elkaar laten draaien.** Twee agents voor één node kunnen niet allebei poort 9100
  publiceren, en zouden allebei heartbeats sturen. Daarom staat de oude even gestopt opzij.
- **Opruimen pas na de laatste stap (`Complete`).** De laatste stap (`AgentReachable`) is de echte controle. Wie de
  oude agent al na `AgentContainer` zou weggooien, heeft niets meer om terug te zetten als die controle faalt.
- **Doorgaan als één rollback faalt.** Anders blijft er nog meer half-geïnstalleerd achter. De fout wordt wel
  gemeld, zodat de beheerder weet wat hij moet nakijken.
- **Zelfregistratie in plaats van een lijst in de code.** Een stap toevoegen, vervangen of weglaten is een bestand
  toevoegen, vervangen of verwijderen (criterium *uitbreidbaarheid*, en zo beloofd in het voorstel). Er is geen
  centrale lijst die je moet bijwerken en kunt vergeten.
- **Een unieke `Order` met gaten (10, 20, 30).** Zo kun je later een stap "15" ertussen zetten (bijvoorbeeld een
  firewall-stap voor de beveiligde verbinding), zonder de andere te hernummeren.
- **`-PlanOnly` in plaats van `ShouldProcess`.** De runner draait straks in `ForEach-Object -Parallel`, en daar is
  `$PSCmdlet.ShouldProcess` niet beschikbaar (CLAUDE.md, sectie 8). De publieke cmdlet heeft `-WhatIf` en zet dat
  om naar `-PlanOnly`. Beperking: in een dry run draaien alleen de Tests. Een Test die afhangt van een eerdere stap
  (de agent-test heeft Docker nodig), meldt dan gewoon "WouldApply".
- **De uitvoer van een stap wordt weggegooid** (`$null = & $current.Apply $Context`). Een Apply die tekst uitvoert,
  zou anders naast het resultaatobject in de uitvoer van de runner belanden, en een aanroeper krijgt dan een mengeling
  terug. Stappen melden wat ze doen via de logging. Gevonden met het voorbeeld in "Zelf proberen" en eerst met een
  test vastgelegd.
- **Een context-object voor alle stappen.** Elke stap krijgt hetzelfde object met de host, de configuratie en de
  transportinstellingen. Zo hoeft geen stap zelf iets op te zoeken, en kan een test een nep-context meegeven.

## 5. PowerShell-concepten

- **Scriptblokken als waarde** (`-Test { ... }`, opslaan in een object, later uitvoeren met `&`):
  https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_script_blocks
- **`$script:`-scope** (het register leeft in de scope van de module):
  https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_scopes
- **`try` / `catch` / `break` / `continue` in een lus:**
  https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_try_catch_finally ·
  https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_break
- **`GetNewClosure()`** (in de tests: een scriptblok dat de waarden van dat moment onthoudt):
  https://learn.microsoft.com/dotnet/api/system.management.automation.scriptblock.getnewclosure
- **`[PSTypeName('NexusFleet.Step')]`:** alleen echte stappen worden aanvaard.
  https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_functions_advanced_parameters#pstypename-attribute

## 6. Zelf proberen

```powershell
. ./src/core/Register-NexusStep.ps1
. ./src/core/Get-NexusStep.ps1
. ./src/core/Invoke-NexusStepSequence.ps1

# Drie nep-stappen; "web" faalt
Register-NexusStep -Name 'Docker' -Order 10 -Test { $true } -Apply { 'docker' }
Register-NexusStep -Name 'Agent' -Order 20 -Test { $false } -Apply { Write-Host 'agent geplaatst' } -Rollback { Write-Host 'agent weg' }
Register-NexusStep -Name 'Web' -Order 30 -Test { $false } -Apply { throw 'poort bezet' } -Rollback { Write-Host 'web opgeruimd' }

Get-NexusStep | Format-Table Order, Name
$r = Invoke-NexusStepSequence -HostName 'web01' -Step (Get-NexusStep) -Context @{}
$r | Format-List Host, Success, Step, Error
$r.Steps | Format-Table

# Dry run: alleen de Tests
(Invoke-NexusStepSequence -HostName 'web01' -Step (Get-NexusStep) -Context @{} -PlanOnly).Steps | Format-Table

# Tests
Import-Module Pester -MinimumVersion 5.0 -MaximumVersion 5.99
Invoke-Pester -Path ./tests/core -Output Detailed
```

Zien hoe het faalt:

```powershell
Register-NexusStep -Name 'Docker' -Order 15 -Test { $true } -Apply { }      # naam bestaat al
Register-NexusStep -Name 'Firewall' -Order 20 -Test { $true } -Apply { }    # Order 20 is van Agent
```

## 7. Controlevragen

1. Hoe zorgt de runner ervoor dat een tweede uitvoering niets wijzigt?
2. Welke stappen worden teruggedraaid als stap 3 van 4 faalt, in welke volgorde, en waarom niet stap 1 als die al
   in orde was?
3. Waarom draait de runner ook de mislukte stap zelf terug, maar alleen als zijn Apply al begonnen was?
4. Waarom gebruikt de runner `-PlanOnly` en niet `ShouldProcess`, en welke beperking heeft de dry run daardoor?
5. Wat moet je doen om een nieuwe installatiestap toe te voegen, en welke bestanden raak je daarvoor níet aan?
6. Waarom verwijdert `AgentContainer` de oude agent niet meteen, en wanneer verdwijnt `nexusinfra-node-agent-previous`?
7. Waarom maakt NexusFleet geen nieuw link-token voor een outbound-agent waarvan de link werkt?
8. De stap Docker werd uitgevoerd op een host waar Docker CE stond met een gestopte daemon. Wat doet `Apply` daar,
   en wat doet de `Rollback` als een latere stap faalt?
9. `Update-NexusNode` draait met een `Agent.Image` waarvan de tag niet bestaat. Wat gebeurt er met de agent die op de
   node draait, en welke regel in `AgentContainer.ps1` zorgt daarvoor?
10. Waarom is de naam van een container niet genoeg om te weten of de rollback hem mag verwijderen, en wat is wel genoeg?
