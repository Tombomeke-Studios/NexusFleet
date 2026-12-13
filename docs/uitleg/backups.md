# Back-ups over de fleet

> Uitleg gegenereerd met Claude Code als studiemateriaal. Niet mijn leerlogboek.

_Stand: `Get-NexusBackup`, `Backup-NexusFleet` (#256), `Test-NexusBackupRetention` en `Set-NexusBackupRetention`
(#257). De extra "back-ups"; ontwerp in K30–K32 van [ontwerpkeuzes.md](../ontwerpkeuzes.md)._

## 1. Wat het doet

NexusInfra maakt al back-ups van een server: een tar van zijn datamap, op de node zelf, soms ook off-site. Het houdt
per server ook een bewaarbeleid bij ("hou de laatste 7, niets ouder dan 30 dagen") en gooit zelf weg wat buiten dat
beleid valt. NexusFleet maakt dus géén eigen back-ups: het start ze voor veel servers tegelijk, toont ze, en zorgt dat
elke server hetzelfde beleid heeft.

## 2. Waar het staat

| Pad | Inhoud |
|---|---|
| `src/connectors/NexusInfra/Connector.ps1` | De vier operaties `GetBackups`, `InvokeBackup`, `GetBackupRetention`, `SetBackupRetention`: de enige plek met de routes van NexusInfra |
| `src/core/Register-NexusConnector.ps1` | De lijst met toegelaten operatienamen (`$script:NexusPlatformOperationNames`) |
| `src/public/Get-NexusBackup.ps1` | De back-ups van elke server |
| `src/public/Backup-NexusFleet.ps1` | Nu een back-up per server, na elkaar |
| `src/public/Test-NexusBackupRetention.ps1` | Het beleid controleren, niets veranderen |
| `src/public/Set-NexusBackupRetention.ps1` | Het beleid zetten waar het afwijkt |
| `src/core/Get-NexusServerRetention.ps1` | De controle van één server (gedeeld door Test en Set) |
| `src/utils/Resolve-NexusServerList.ps1` | Welke servers: uit de pijplijn, of anders gevraagd aan het platform |
| `src/utils/Get-NexusExpiredBackup.ps1` | Welke back-ups buiten een beleid vallen (dezelfde regel als NexusInfra) |
| `src/utils/Format-NexusRetention.ps1` | Een beleid in woorden: `keep the last 7, at most 30 days` |
| `src/utils/ConvertTo-NexusUtcTime.ps1` | Een tijd uit de API als UTC-`[datetime]` |
| `config/nexusinfra.psd1` | Sectie `Backup`: `KeepLast`, `KeepDays`, `TimeoutSeconds` |
| `tests/public/FakeBackupPlatform.ps1` | Een nagebootst platform: drie servers, twee back-ups elk (geen testbestand, een hulp) |
| `tests/public/*Backup*.Tests.ps1`, `tests/core/Get-NexusServerRetention.Tests.ps1`, `tests/utils/` | De tests |
| `tests/connectors/NexusInfra/Connector.Tests.ps1` | De vier operaties tegen een nagebootste `Invoke-NexusApi` |

## 3. Hoe het werkt

### De servers kiezen

Alle vier de cmdlets beginnen hetzelfde. In `process` worden de servers uit de pijplijn alleen verzameld; in `end`
kiest `Resolve-NexusServerList` welke servers het worden:

```powershell
if ($FromPipeline -or $Server.Count -gt 0) {
    foreach ($item in $Server) {
        $item
    }
    return
}
Invoke-NexusPlatformOperation -Name 'GetServers' -Config $Config -Context $filter
```

`-FromPipeline` krijgt `$MyInvocation.ExpectingInput`: dat is `$true` zodra er iets in de pijplijn staat, ook als dat
niets oplevert. Zo maakt `Get-NexusServer -Node leeg | Backup-NexusFleet` géén back-up van de hele fleet.

### Een back-up maken

`Backup-NexusFleet` vraagt zonder invoer alleen de servers met status `running` (`-Status 'running'`): een gestopte
server kan NexusInfra niet back-uppen. Dan per server:

```powershell
if (-not $PSCmdlet.ShouldProcess("server $label on node $($item.Node)", 'Back up')) {
    $result.PlanOnly = $true
    ...
}
$backup = Invoke-NexusPlatformOperation -Name 'InvokeBackup' -Config $config -Context @{ Session = $session; ServerId = $item.Id }
```

De operatie `InvokeBackup` in de connector stuurt `POST /deployments/<id>/backups`. NexusInfra antwoordt pas als de
node de tar geschreven heeft, daarom krijgt dit ene verzoek een langere time-out:

```powershell
$api = Get-NexusApiParameter -Session $Context.Session
$api.TimeoutSeconds = $Context.Config.Backup.TimeoutSeconds
```

Mislukt een server, dan vangt `catch` de fout op en krijgt die server `Success = $false` met de reden; de lus gaat
door met de volgende. Een time-out (`NexusApi.Unreachable`) krijgt een extra zin: de node maakt de back-up misschien
nog af.

### Het beleid controleren

`Get-NexusServerRetention` doet het werk voor één server: het beleid lezen (`GetBackupRetention`, uit
`GET /deployments/<id>`), de back-ups lezen (`GetBackups`), en dan vergelijken. Welke back-ups buiten een beleid
vallen, zegt `Get-NexusExpiredBackup`:

```powershell
$newestFirst = @($Backup | Sort-Object -Property CreatedAt -Descending)
for ($index = 1; $index -lt $newestFirst.Count; $index++) {
    $beyondCount = $KeepLast -gt 0 -and $index -ge $KeepLast
    $tooOld = $KeepDays -gt 0 -and $item.CreatedAt -lt $cutoff
    ...
}
```

De lus begint bij index 1: index 0 is de nieuwste back-up, en die blijft altijd (zo doet NexusInfra het ook). Is er
een beleid in de config, dan wordt daartegen gemeten; anders tegen het eigen beleid van de server. `Problem` zegt in
woorden wat er mis is.

### Het beleid zetten

`Set-NexusBackupRetention` doet eerst dezelfde controle. Is de server in orde, dan gebeurt er niets (een tweede run
verandert niets). Anders vraagt `ShouldProcess` het, met het aantal back-ups dat zal verdwijnen, en stuurt de
operatie `SetBackupRetention` een `PUT .../backups/retention`. NexusInfra verwijdert dan zelf, meteen, en zegt hoeveel
(`expired`); dat komt in `Removed`.

## 4. Waarom zo

- **Geen eigen back-ups** (K30): back-ups die NexusFleet zelf over ssh maakt, kent NexusInfra niet. Het panel kan ze
  niet terugzetten en ze hebben geen retentie.
- **NexusInfra verwijdert, niet NexusFleet** (K31): NexusFleet zet alleen het beleid. Zelf `DELETE` per back-up sturen
  zou een tweede plek maken die back-ups weggooit, en het beleid van de server bleef fout. De regel is wel nagebootst
  in `Get-NexusExpiredBackup`, maar alleen om te melden.
- **Na elkaar, niet parallel** (K32): elke back-up is schrijfwerk op een node en een verzoek aan de gateway. Na elkaar
  laat `ShouldProcess` per server vragen, en een fout per server blijft eenvoudig.
- **Een operatie per vraag aan het platform**: de cmdlets kennen geen enkele route van NexusInfra. Een ander platform
  kan dezelfde vier operaties leveren (K15).

## 5. PowerShell-concepten

| Concept | Wat het is | Meer |
|---|---|---|
| `$MyInvocation.ExpectingInput` | `$true` als de cmdlet in een pijplijn staat, ook als die niets oplevert | [about_Automatic_Variables](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_automatic_variables) |
| Parametersets (`ParameterSetName`, `DefaultParameterSetName`) | `-Server` uit de pijplijn óf `-Node`/`-Name`, nooit allebei | [about_Parameter_Sets](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_parameter_sets) |
| `[PSTypeName('NexusFleet.Server')]` | Laat alleen objecten met die typenaam toe, zoals `Get-NexusServer` ze geeft | [about_Functions_Advanced_Parameters](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_functions_advanced_parameters) |
| `ShouldProcess`, `ConfirmImpact = 'High'` | `-WhatIf` en `-Confirm`; bij `High` vraagt PowerShell ook zonder `-Confirm` | [about_Functions_CmdletBindingAttribute](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_functions_cmdletbindingattribute) |
| `Write-Error -ErrorId` | Een fout die de cmdlet niet stopt (`Get-NexusBackup` gaat door met de volgende server) | [Write-Error](https://learn.microsoft.com/powershell/module/microsoft.powershell.utility/write-error) |
| `$PSBoundParameters.ContainsKey` | Werd `-KeepLast` echt meegegeven, of moet de config beslissen? | [about_Automatic_Variables](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_automatic_variables) |
| `Mock` met `-ParameterFilter` | Eén operatie anders laten antwoorden, de rest via het nagebootste platform | [Pester: Mock](https://pester.dev/docs/commands/Mock) |

## 6. Zelf proberen

```powershell
Import-Module ./NexusFleet.psd1 -Force
Connect-NexusInfra
Get-NexusBackup | Format-Table Server, Node, Name, CreatedAt, SizeBytes
Backup-NexusFleet -WhatIf                        # welke servers, er gebeurt niets
Backup-NexusFleet -Node node-home01 -Confirm:$false
Test-NexusBackupRetention -KeepLast 2            # welke servers meer dan 2 back-ups hebben
Set-NexusBackupRetention -KeepLast 2 -WhatIf     # hoeveel back-ups er zouden verdwijnen
```

En zien dat het faalt:

```powershell
Get-NexusServer -Status stopped | Backup-NexusFleet -Confirm:$false   # NexusInfra weigert: not running
Set-NexusBackupRetention -Confirm:$false                              # zonder beleid: NexusFleet.BackupRetentionNotSet
Invoke-Pester -Path ./tests/public/Backup-NexusFleet.Tests.ps1, ./tests/core/Get-NexusServerRetention.Tests.ps1 -Output Detailed
```

## 7. Controlevragen

1. Waarom maakt `Get-NexusServer -Node x | Backup-NexusFleet` geen back-up van alle servers als node x geen servers
   heeft? Welke regel zorgt daarvoor?
2. Waarom heeft `InvokeBackup` een eigen time-out, en waarom wordt een back-up na een time-out niet opnieuw gevraagd?
3. `Set-NexusBackupRetention` verwijdert zelf geen enkele back-up. Wie dan wel, en waarom is dat zo gekozen?
4. Waarom begint de lus in `Get-NexusExpiredBackup` bij index 1 en niet bij 0?
5. Wat zie je in `Test-NexusBackupRetention` niet, ook al beïnvloedt het hoeveel back-ups NexusInfra bewaart?
