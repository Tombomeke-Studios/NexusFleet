# De TUI: `Show-NexusFleet`

> Uitleg gegenereerd met Claude Code als studiemateriaal. Niet mijn leerlogboek.

_Stand: 30 december 2026 (#312, #314, #327, K47)._

## 1. Wat het doet

`Show-NexusFleet` opent NexusFleet als een menu in de terminal (een TUI, *text user interface*). Je ziet je machines en
servers in een lijst en kiest met de pijltjes wat ermee moet gebeuren. Het menu kan zelf niets: elke actie is een bestaande
cmdlet, en het toont welke.

## 2. Waar het staat

| Pad | Inhoud |
|---|---|
| `src/public/Show-NexusFleet.ps1` | Het startmenu |
| `src/tui/Show-NexusNodeScreen.ps1`, `Show-NexusServerScreen.ps1` | De lijst met machines en die met servers |
| `src/tui/Invoke-NexusScreenAction.ps1` | Eén actie uitvoeren: commando, plan, vraag, resultaat |
| `src/tui/Select-NexusItem.ps1` | De lus van een menu |
| `src/tui/Format-NexusMenu.ps1` | De tekst van een menu |
| `src/utils/Write-NexusProgress.ps1` | Een machine noteert waar ze mee bezig is |
| `src/tui/Format-NexusProgress.ps1`, `Write-NexusProgressBoard.ps1` | De tekst van de live balken, en het tekenen |
| `src/utils/Invoke-NexusHostLoop.ps1` | Start het parallelle werk en tekent intussen |
| `src/tui/Write-NexusScreen.ps1`, `Read-NexusKey.ps1`, `Get-NexusScreenSize.ps1`, `Test-NexusScreen.ps1` | De vier plekken die de echte terminal aanraken |
| `src/utils/Read-NexusAnswer.ps1` | Een vraag met `-Choice` is nu ook zo'n menu |
| `tests/tui/`, `tests/public/Show-NexusFleet.Tests.ps1` | De tests |

## 3. Hoe het werkt

**Een menu is een lus.** `Select-NexusItem` onthoudt welk item het huidige is (`$index`) en welke gemarkeerd zijn
(`$marked`), en herhaalt: tekst maken, tekenen, op een toets wachten, aanpassen.

```powershell
$lines = @(Format-NexusMenu -Title $Title -Item $Item -Index $index ...)
Write-NexusScreen -Line $lines -Previous $drawn -FullScreen:$FullScreen
$key = Read-NexusKey
switch ($key.Key) {
    'UpArrow' { $index-- }
    'DownArrow' { $index++ }
```

**Elke tekst is precies één regel.** `Write-NexusScreen` telt regels om te weten waar de vorige tekening begon. Een
foutmelding van Docker heeft er vaak meer, en dan schoof alles op. `Format-NexusLine` maakt van regeleinden en tabs één
spatie, en kort af op de breedte (#327). Het menu en de live balken gebruiken allebei die functie.

Na elke toets wordt `$index` tussen 0 en het laatste item gehouden, zodat geen enkele toets daar zelf op moet letten.

**Tekenen gebeurt met escape-codes.** Dat zijn tekens die de terminal niet toont maar uitvoert. `ESC[5A` zet de cursor vijf
regels omhoog; daarna schrijft `Write-NexusScreen` over de oude tekst heen. Een lijst op volledig scherm gebruikt het
*tweede scherm* van de terminal (`ESC[?1049h`); bij het sluiten (`ESC[?1049l`) staat je oude tekst er weer.

**Wat past er?** `Format-NexusMenu` toont bij een lange lijst alleen het stuk rond het huidige item:

```powershell
$first = [math]::Max(0, [math]::Min($Index - [math]::Floor($rows / 2), $Item.Count - $rows))
```

Het huidige item staat dus in het midden, maar het stuk begint nooit vóór het eerste of eindigt nooit na het laatste item.

**Op een toets wachten.** `[Console]::ReadKey` blokkeert PowerShell, en dan werkt Ctrl+C pas na een volgende toets. Daarom
kijkt `Read-NexusKey` eerst om de 20 milliseconden of er een toets klaarstaat. Bij Ctrl+C stopt PowerShell meteen, en
`finally` in `Select-NexusItem` zet de cursor en het gewone scherm terug.

**Elke actie gaat dezelfde weg.** `Invoke-NexusScreenAction` krijgt twee scriptblocks: het plan (dezelfde cmdlet met
`-WhatIf`) en de actie zelf. Het toont het commando en het plan, vraagt `yes` of `no` (standaard `no`), en voert pas dan uit:

```powershell
Invoke-NexusScreenAction -Command "$from | Remove-NexusNode" -Question "Remove $($names -join ', ') now" `
    -Plan { Remove-NexusNode -InputObject $chosen -WhatIf } -Action { Remove-NexusNode -InputObject $chosen -Confirm:$false }
```

`-Confirm:$false` mag daar, omdat je net zelf "yes" koos. Een fout wordt één zin en het menu blijft open. Bij start, stop en
herstart van servers is het plan gewoon de lijst van de gekozen servers.

**Wat een platform niet kan, staat er niet.** Back-ups verschijnen alleen als de connector de operatie `InvokeBackup` heeft.

**De live balken.** Bij het installeren werken meerdere machines tegelijk, elk in een eigen *runspace*. Als ze allemaal zelf
zouden tekenen, schrijven ze door elkaar. Daarom is het werk verdeeld:

1. Een machine noteert alleen waar ze is. `Invoke-NexusStepSequence` doet dat vóór elke stap:
   ```powershell
   Write-NexusProgress -Context $RunContext -HostName $HostName -Step $current.Name -Done $i -Total $ordered.Count
   ```
   Dat gaat in `$RunContext.Progress`, een `ConcurrentDictionary`: een hashtable die meerdere threads tegelijk mogen
   gebruiken. Alle runspaces zitten in hetzelfde proces en delen dat ene object.
   Let op: de functie leest gewoon `$Context.Progress`. Een eerdere versie keek met `$Context.PSObject.Properties['Progress']`
   of de tabel bestond, en dat ging in CI soms mis als twee runspaces het tegelijk deden. Een test met acht runspaces die
   telkens samen starten, bewaakt dat nu.
2. De hoofdrunspace tekent. `Invoke-NexusHostLoop` start het parallelle werk als job, en kijkt om de 150 milliseconden:
   ```powershell
   $job = $InputObject | ForEach-Object -ThrottleLimit $ThrottleLimit -Parallel $oneHost -AsJob
   do {
       $running = $job.State -in 'NotStarted', 'Running'
       Receive-Job -Job $job                  # de resultaten die klaar zijn
       Write-NexusProgressBoard -Board $board
       if ($running) { Start-Sleep -Milliseconds 150 }
   } while ($running)
   ```
   Zonder `-AsJob` wacht PowerShell op alle machines en kan het intussen niets tekenen.
3. `finally` ruimt de job op, ook na Ctrl+C. Er staat `-WhatIf:$false` bij `Remove-Job`: de cmdlets erven `-WhatIf`, en zonder
   dat bleef na een dry run de job staan (#354).

`$running` wordt vóór `Receive-Job` gelezen: zo komt er na het einde altijd nog één ronde, en gaat er geen resultaat
verloren. De job staat ook in een hashtable (`$parallel.Job`), omdat een variabele die je in `& { }` zet daarbuiten niet
bestaat.

Bij `Update-NexusNode` gaan de machines na elkaar, in de hoofdrunspace zelf. Dan tekent `Write-NexusProgress` meteen; de tijd
loopt dan alleen verder bij een volgende stap.

## 4. Waarom zo

- **Geen bibliotheek** (K47). Terminal.Gui en PwshSpectreConsole kunnen meer, maar zijn een extra module om te installeren en
  code die je niet zelf kunt uitleggen.
- **Tekst maken en tekenen gescheiden.** `Format-NexusMenu` raakt de terminal niet aan, dus de tests kunnen elke regel
  nakijken. Alleen wat echt niet te testen is zonder terminal, zit in een minieme functie apart.
- **Het commando tonen.** Zo is het menu ook een manier om de cmdlets te leren.
- **Een woord typen blijft werken.** Vroeger typte je `skip`. Het menu onthoudt wat je typte (`$typed`), anders zou de laatste
  `p` van `skip` naar `prepare` springen.
- **De balk schat niet.** Hij telt afgewerkte stappen. Tijdens een lange stap staat hij dus stil, maar de tijd loopt door.
- **Niet vanzelf verversen.** F5 leest de lijst opnieuw. Dat is monitoring, en dat hoort bij NexusWatch.
- **`kill` staat er niet in.** Dat kan data kosten; het blijft een commando dat je bewust typt.

## 5. PowerShell-concepten

| Concept | Wat het is | Meer |
|---|---|---|
| Escape-codes en `$PSStyle` | Tekens die de terminal uitvoert; `$PSStyle` geeft de kleuren | [about_ANSI_Terminals](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_ansi_terminals) |
| `[Console]::ReadKey($true)` | Eén toets lezen zonder hem te tonen | [Console.ReadKey](https://learn.microsoft.com/dotnet/api/system.console.readkey) |
| Scriptblock als parameter | Code die je meegeeft en later uitvoert met `&` | [about_Script_Blocks](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_script_blocks) |
| `try`/`finally` | `finally` loopt altijd, ook na Ctrl+C | [about_Try_Catch_Finally](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_try_catch_finally) |
| `switch` | Kiest een blok op basis van een waarde | [about_Switch](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_switch) |
| `ForEach-Object -Parallel -AsJob` | Start het parallelle werk op de achtergrond; `Receive-Job` haalt de resultaten op | [ForEach-Object](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/foreach-object) |
| `ConcurrentDictionary` | Een hashtable die meerdere threads tegelijk mogen gebruiken | [ConcurrentDictionary](https://learn.microsoft.com/dotnet/api/system.collections.concurrent.concurrentdictionary-2) |
| `HashSet` | Een verzameling zonder dubbels; `Add` geeft `$false` als het er al in zat | [HashSet](https://learn.microsoft.com/dotnet/api/system.collections.generic.hashset-1) |
| `Out-Host` | Toont objecten in de terminal in plaats van ze terug te geven | [Out-Host](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/out-host) |

## 6. Zelf proberen

```powershell
Import-Module ./NexusFleet.psd1 -Force
Show-NexusFleet

# Zien falen: geen terminal (NexusFleet.NoScreen)
pwsh -NoProfile -Command "Import-Module ./NexusFleet.psd1; Show-NexusFleet" | Out-File ./out.txt

# Zonder kleur
$env:NO_COLOR = '1'; Show-NexusFleet; $env:NO_COLOR = $null

# Tests
Import-Module Pester -MinimumVersion 5.0 -MaximumVersion 5.99
Invoke-Pester -Path ./tests/tui, ./tests/public/Show-NexusFleet.Tests.ps1 -Output Detailed
```

## 7. Controlevragen

1. Waarom zijn `Format-NexusMenu` en `Write-NexusScreen` twee functies en niet één?
2. Wat zou er met Ctrl+C gebeuren als `Read-NexusKey` alleen `[Console]::ReadKey` opriep?
3. Hoe weet je zeker dat het menu niets verandert vóór je "yes" koos?
4. Hoe testen de tests een menu zonder dat iemand op een toets drukt?
5. Waarom tekent een machine haar balk niet zelf, en hoe weet de hoofdrunspace dan waar ze is?
6. Wat gaat er mis op het scherm als een foutmelding uit twee regels bestaat, en waar wordt dat opgelost?
