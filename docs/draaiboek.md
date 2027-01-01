# NexusFleet: draaiboek om te testen en te demonstreren

> Geschreven door Claude Code voor Tom Dekoning · stand 31 december 2026 · alles hieronder zit in `dev`

- **Deel A** test alles in het lab op je eigen pc (Docker). Dat duurt ongeveer een uur.
- **Deel B** is wat je alleen op echte VM's kunt testen.
- **Deel C** is de korte demo: welke stukken je kiest en wat je erbij vertelt.

Vul bij elke test **OK** in, of schrijf op wat je zag. Volg deel A in volgorde: elke stap bouwt verder op de vorige.

**Volgorde:** eerst deel A door Claude Code op je pc, dan de tijdmeting (E0) door jou, en dan deel A en B zelf.

## Laten testen door Claude Code op je pc

Open Claude Code in de map van de repo, op `dev`, met Docker Desktop aan. Plak dit:

> Lees `docs/draaiboek.md` en voer deel A uit, van A0 tot en met A7. Hou je aan de regels onder "Regels voor Claude Code".

### Regels voor Claude Code

1. Voer **exact** de opdrachten uit die hier staan, in deze volgorde, met `pwsh` (PowerShell 7.6). Vul niets aan uit eigen
   kennis: ontbreekt er iets, dan is dat een fout in het draaiboek. Schrijf die op.
2. Gebruik één `pwsh`-sessie als dat kan. Begint elke opdracht in een nieuwe sessie, voer dan eerst het blok "Opnieuw
   beginnen in een nieuw venster" uit. Zet `$lab`, `$server`, `$node` en `$veilig` opnieuw met de regels uit het onderdeel zelf.
3. Vergelijk elk resultaat met de tabel. Klopt iets niet, noteer dan de opdracht, de letterlijke melding en de `Fix:`-zin,
   en ga verder met het volgende onderdeel. **Herstel niets** en verander geen bestand in de repo.
4. Sla over wat een echt toetsenbord of een wachtwoord vraagt: A2 (het menu), de test met Ctrl+C in A3, en in A7 het menu en
   het inloggen in de browser. Die doet Tom.
5. Doe niets uit deel B of C. De tijdmeting E0 is van Tom.
6. Blijf van alles af wat niet van het lab is. De containers van het lab heten `nexusfleet-node-lab...` en
   `nexusfleet-portainer-lab...`. Op deze pc kan ook een echte NexusInfra draaien.
7. Toon nooit de inhoud van `.env`, `api-token`, `api-key`, `admin-password` of een sleutel.
8. Schrijf op het einde `nexusfleet-testverslag.md` in de gebruikersmap (`$HOME`), buiten de repo: per rij van elke tabel
   OK of wat er gebeurde, en onderaan de fouten in NexusFleet en in dit draaiboek apart.

---

# Deel A. Testen in het lab

## A0. Klaarzetten

Nodig: Docker Desktop (aan het draaien), PowerShell 7.6 in Windows Terminal, en de repo. Voer alles uit in de map van de repo:

```powershell
git switch dev                 # al uitgecheckt in een andere worktree? git switch --detach origin/dev
git pull                       # niet nodig na --detach; doe dan vooraf git fetch
$PSVersionTable.PSVersion      # 7.6 of hoger
```

**Doe dit eerst, in elk nieuw venster.** Zo krijgt het lab een eigen gebruikersmap en overschrijf je je echte instellingen en geheimen niet:

```powershell
$env:NEXUSFLEET_HOME = Join-Path $HOME 'nexusfleet-lab'
New-Item $env:NEXUSFLEET_HOME -ItemType Directory -Force | Out-Null
```

**Start het lab** (de eerste keer duurt langer, want Docker haalt dan de images op). De eerste regel ruimt een lab van vroeger op, zodat je met verse machines begint:

```powershell
./lab/node-lab/Start-NodeLab.ps1 -Remove
./lab/node-lab/Start-NodeLab.ps1
$env:NEXUSFLEET_CONFIG = (Resolve-Path ./lab/node-lab/.keys/nexusinfra.lab.psd1).Path
Import-Module ./NexusFleet.psd1 -Force
```

**Bewaar de gegevens van het lab één keer.** Daarna vindt elk commando, en ook het menu, ze vanzelf:

```powershell
Copy-Item ./lab/node-lab/.keys/inventory.lab.json (Join-Path $env:NEXUSFLEET_HOME 'inventory.json')
$lab = @{}
Get-Content ./lab/node-lab/.keys/.env | ForEach-Object { $naam, $waarde = $_ -split '=', 2; $lab[$naam] = $waarde }
$token = ConvertTo-SecureString (Get-Content ./lab/node-lab/.keys/api-token -Raw).Trim() -AsPlainText -Force
Connect-NexusInfra -Token $token -Save
Set-NexusAgentSecret -BrokerUser $lab.RABBITMQ_USER `
    -BrokerPassword (ConvertTo-SecureString $lab.RABBITMQ_PASS -AsPlainText -Force) `
    -InternalApiToken (ConvertTo-SecureString $lab.INTERNAL_API_TOKEN -AsPlainText -Force)
$hosts = Import-NexusInventory
```

| Test | Verwacht | Resultaat |
|---|---|---|
| `Connect-NexusInfra` | Verbonden met `http://127.0.0.1:29400` | |
| `Set-NexusAgentSecret` | `Saved` is `True` | |
| `$hosts` | `node-lab1` en `node-lab2` | |

**Opnieuw beginnen in een nieuw venster** (alleen als je het vorige sloot):

```powershell
$env:NEXUSFLEET_HOME = Join-Path $HOME 'nexusfleet-lab'
$env:NEXUSFLEET_CONFIG = (Resolve-Path ./lab/node-lab/.keys/nexusinfra.lab.psd1).Path
Import-Module ./NexusFleet.psd1 -Force
Connect-NexusInfra
$hosts = Import-NexusInventory
```

Vanaf A5 gebruik je `veilig.psd1` in plaats van `nexusinfra.lab.psd1`.

## A1. De MVP

```powershell
$hosts | Test-NexusHost                   # controle vooraf
$hosts | Install-NexusNode -WhatIf        # dry run
$hosts | Install-NexusNode                # echte installatie
$hosts | Install-NexusNode                # tweede run
$hosts | Get-NexusFleetStatus
$hosts | Get-NexusFleetStatus | Export-NexusFleetStatus -Path ./status.csv
```

| Test | Verwacht | Resultaat |
|---|---|---|
| Controle vooraf | Elke controle slaagt, of zegt met `Fix:` wat je moet doen | |
| Dry run | Toont de stappen, er verandert niets | |
| Installatie | Een live balk per machine; daarna `Success` `True`. Ook twee waarschuwingen over verkeer zonder encryptie: dat klopt voor dit lab, zie A5 | |
| Tweede run | `Changed` is `False` en het gaat veel sneller | |
| Status | Beide nodes `healthy` | |
| Export | `status.csv` bevat beide nodes. Gooi het daarna weg: `Remove-Item ./status.csv` | |
| Hulp: `Get-Help Install-NexusNode -Full` | Uitleg, parameters en voorbeelden | |
| Hulp: `Get-Help about_NexusFleet_Troubleshooting` | Hoe je uitzoekt wat er misging | |

**Logs zonder geheimen.** Dit commando mag niets teruggeven:

```powershell
Select-String -Path "$env:NEXUSFLEET_HOME/logs/*/*.log" -SimpleMatch $lab.RABBITMQ_PASS, $lab.INTERNAL_API_TOKEN
```

**De drie criteria in één commando**, met een host die bewust niet bestaat (`node-broken`):

```powershell
./lab/demo/Invoke-NexusLabDemo.ps1
Import-Module ./NexusFleet.psd1 -Force; Connect-NexusInfra; $hosts = Import-NexusInventory
```

| Test | Verwacht | Resultaat |
|---|---|---|
| Logs doorzoeken | Geen enkel resultaat | |
| `summary.md` in de map die het script noemt | De drie criteria houden, `node-broken` faalt en de rest niet | |

## A2. Het menu (TUI)

```powershell
Show-NexusFleet
```

Doe dit in Windows Terminal: daar heeft nog niemand het menu bekeken.

| Test | Verwacht | Resultaat |
|---|---|---|
| Startmenu | "Connected to ..." bovenaan, pijltjes en Enter werken, niets staat scheef | |
| Machines | Alle nodes met hun status | |
| Spatie, daarna Ctrl+A | Eén aangeduid, daarna alles aangeduid | |
| F5 | De lijst wordt opnieuw gelezen | |
| Machine → Details, en → Log | De gegevens, en wat NexusFleet er laatst deed | |
| Machine → Check | De controle vooraf, zonder iets te veranderen | |
| `node-lab2` → Update, antwoord "no" | Commando en plan verschijnen, er verandert niets | |
| `node-lab2` → Update, antwoord "yes" | De node wordt bijgewerkt en is daarna weer `healthy` | |
| Servers → `backup-demo` → Restart | Na "yes" draait de server opnieuw (ververs met F5) | |
| Servers → `backup-demo` → Backup | `Success` `True` | |
| Venster klein maken en door de lijst gaan | De lijst schuift mee | |
| Esc, en ook een keer Ctrl+C | Het menu sluit en je gewone scherm staat er weer | |

`node-lab3` staat in de lijst maar kun je alleen bekijken: hij zit niet in jouw inventaris. Dat hoort zo.

"Add machines" test je in deel B. In het lab werkt het niet, omdat de machines daar een speciaal adres hebben.

## A3. Bulkacties, drift en onderhoud

```powershell
Get-NexusServer
Get-NexusServer -Name backup-demo | Invoke-NexusFleetAction -Action restart -WhatIf
Get-NexusServer -Name backup-demo | Invoke-NexusFleetAction -Action restart -Confirm:$false
```

Maak nu zelf iets kapot: verwijder de agent van `node-lab2` met de hand, en laat NexusFleet het vinden en herstellen.

```powershell
ssh -i ./lab/node-lab/.keys/id_ed25519 -o UserKnownHostsFile=./lab/node-lab/.keys/known_hosts -p 2232 fleet@127.0.0.1 "sudo docker rm -f nexusinfra-node-agent"
$hosts | Sync-NexusFleet -WhatIf           # toont het verschil
$hosts | Sync-NexusFleet -Confirm:$false   # herstelt
$hosts | Sync-NexusFleet -WhatIf           # alles klopt weer
$hosts | Update-NexusNode -Confirm:$false  # één node na de andere

# Eén node leegmaken: de server verhuist met zijn data, en daarna krijgt de node zijn update.
$node = $hosts | Where-Object Name -EQ (Get-NexusServer -Name backup-demo).Node
$node | Update-NexusNode -Servers Move -WhatIf
$node | Update-NexusNode -Servers Move -Confirm:$false
Get-NexusServer -Name backup-demo
```

| Test | Verwacht | Resultaat |
|---|---|---|
| Herstart met `-WhatIf` | Alleen het plan, met de naam `backup-demo` | |
| Herstart echt | `backup-demo` draait daarna weer | |
| Drift zoeken | `node-lab2` heeft `InSync` `False` | |
| Drift herstellen | `Repaired` `True` | |
| Daarna opnieuw zoeken | `node-lab1` en `node-lab2` hebben `InSync` `True` | |
| Onderhoud | De nodes gaan na elkaar en zijn daarna `healthy` | |
| Server verhuizen | `backup-demo` heeft een andere `Node` en is weer `running` (dat kan even duren) | |
| Onderhoud stoppen: start het nog eens en druk op Ctrl+C | Een waarschuwing; in het panel staat geen enkele node nog in onderhoud | |

`node-lab3` kan bij de drift als `Unmanaged` verschijnen, om dezelfde reden als in A2.

## A4. Backups

Begin met een nieuwe server, want het demoscript heeft het bewaarbeleid van de vorige al aangepast:

```powershell
./lab/node-lab/New-NexusLabServer.ps1 -Node node-lab1 -Remove
./lab/node-lab/New-NexusLabServer.ps1 -Node node-lab1
$server = Get-NexusServer -Name backup-demo
1..3 | ForEach-Object { $server | Backup-NexusFleet -Confirm:$false }
$server | Get-NexusBackup
$server | Test-NexusBackupRetention -KeepLast 1
$server | Set-NexusBackupRetention -KeepLast 1 -WhatIf
$server | Set-NexusBackupRetention -KeepLast 1 -Confirm:$false
$server | Set-NexusBackupRetention -KeepLast 1 -Confirm:$false
```

| Test | Verwacht | Resultaat |
|---|---|---|
| Drie backups | Drie keer `Success` `True` | |
| Lijst | Drie backups | |
| Bewaarbeleid nakijken | `Ok` `False`, twee te veel | |
| Beleid zetten | `Removed` 2 | |
| Nog een keer zetten | `Changed` `False` | |

## A5. Beveiliging

Caddy staat vanzelf aan: de agent is al sinds A1 van buitenaf dicht. Dit lab draait NexusInfra 0.4, dus TLS staat nog uit, en `Install-NexusNode` waarschuwt daar bij A1 voor. Dat klopt. Dit maakt een tweede config waarin alles aan staat, en laat de gewone config ongemoeid:

```powershell
$tekst = Get-Content ./lab/node-lab/.keys/nexusinfra.lab.psd1 -Raw
$tekst = $tekst.Replace("Broker       = @{", "Broker       = @{ PerNodeUser = `$true; Tls = `$true;").Replace('Port = 5672;', 'Port = 5671;')
$tekst = $tekst.Replace("AllowFrom = @('172.29.50.11')", "AllowFrom = @('172.29.50.11'); Tls = @{ Enabled = `$true }")
Set-Content ./lab/node-lab/.keys/veilig.psd1 $tekst
$env:NEXUSFLEET_CONFIG = (Resolve-Path ./lab/node-lab/.keys/veilig.psd1).Path

# Met TLS bereikt NexusInfra de agent via https op poort 9101. NexusFleet past het adres zelf aan.
$veilig = Import-NexusInventory

$veilig | Test-NexusHost
$veilig | Install-NexusNode
$veilig | Install-NexusNode
$veilig | Get-NexusFleetStatus
docker exec nexusfleet-node-lab-rabbitmq rabbitmqctl list_users
docker exec nexusfleet-node-lab-rabbitmq rabbitmqctl list_connections user peer_host ssl
ssh -i ./lab/node-lab/.keys/id_ed25519 -o UserKnownHostsFile=./lab/node-lab/.keys/known_hosts -p 2232 fleet@127.0.0.1 "sudo docker port nexusinfra-node-agent"
```

`172.29.50.11` is de orchestrator van het lab: alleen die mag bij de agent.

| Test | Verwacht | Resultaat |
|---|---|---|
| Installatie | `Success` `True`, en de nodes blijven `healthy` | |
| Tweede run | `Changed` `False` | |
| `list_users` | `nexusfleet-node-lab1` en `nexusfleet-node-lab2` | |
| `list_connections` | Bij `nexusfleet-node-lab1` en `nexusfleet-node-lab2` staat `ssl` op `true`: de broker zegt zelf dat het versleuteld is. NexusInfra's eigen diensten staan op `false`; die draaien naast de broker | |
| `docker port` | `127.0.0.1:9100`: de agent is van buitenaf niet meer bereikbaar | |

## A6. Een node verwijderen

Op `node-lab1` draait nog een server, dus die moet geweigerd worden:

```powershell
$veilig[0] | Remove-NexusNode -Confirm:$false      # geweigerd
$veilig[1] | Remove-NexusNode -WhatIf
$veilig[1] | Remove-NexusNode -Confirm:$false
docker exec nexusfleet-node-lab-rabbitmq rabbitmqctl list_users
```

| Test | Verwacht | Resultaat |
|---|---|---|
| `node-lab1` | Geweigerd, met de reden; er verandert niets (`BrokerUser` is `Unknown`: zover kwam NexusFleet niet) | |
| `node-lab2` | `Success` `True`. `Get-NexusFleetStatus` toont hem nog als `not registered`: hij staat nog in je `inventory.json`, en die past NexusFleet bij het verwijderen niet aan | |
| `list_users` | `nexusfleet-node-lab2` bestaat niet meer | |

Opruimen:

```powershell
./lab/node-lab/Start-NodeLab.ps1 -Remove
```

## A7. Portainer

```powershell
./lab/portainer-lab/Start-PortainerLab.ps1 -Remove
./lab/portainer-lab/Start-PortainerLab.ps1
./lab/demo/Invoke-NexusLabDemo.ps1 -Platform Portainer
$env:NEXUSFLEET_CONFIG = (Resolve-Path ./lab/portainer-lab/.keys/portainer.lab.psd1).Path
Import-Module ./NexusFleet.psd1 -Force
Connect-NexusFleet -Platform Portainer -Token (ConvertTo-SecureString (Get-Content ./lab/portainer-lab/.keys/api-key -Raw).Trim() -AsPlainText -Force)
$p = Import-NexusInventory ./lab/portainer-lab/.keys/inventory.lab.json
$p | Get-NexusFleetStatus
$p[1] | Remove-NexusNode -Confirm:$false
```

Bekijk ook het menu, met je toetsenbord:

```powershell
$p | Show-NexusFleet
```

Open http://127.0.0.1:29000 en log in als `admin`. Het wachtwoord staat in `lab/portainer-lab/.keys/admin-password`.

| Test | Verwacht | Resultaat |
|---|---|---|
| Demoscript | Dezelfde drie criteria houden | |
| Portainer in de browser | `portainer-lab1` en `portainer-lab2` staan er | |
| Menu | Machines werkt; "Add machines" ontbreekt, want dat is alleen voor NexusInfra | |
| Verwijderen | `portainer-lab2` verdwijnt in Portainer | |

Opruimen:

```powershell
./lab/portainer-lab/Start-PortainerLab.ps1 -Remove
Remove-Item Env:NEXUSFLEET_HOME, Env:NEXUSFLEET_CONFIG
```

---

# Deel B. Testen op echte VM's

**Open een nieuw venster**, zonder `NEXUSFLEET_HOME` en `NEXUSFLEET_CONFIG` van het lab. Zet elke VM terug op zijn snapshot `fresh`.

**Zet daarna de klok juist.** Is een snapshot gemaakt terwijl de VM draaide, dan staat de klok na het terugzetten nog op die oude datum. Apt weigert dan zijn pakketlijsten ("not valid yet") en de stap Docker mislukt. Doe dit voor elke VM, en kijk of de datum klopt:

```powershell
ssh -i ~/.ssh/nexusfleet_lab fleet@<ip> 'sudo systemctl restart chrony; sleep 8; date'
```

Antwoordt een VM na een paar minuten nog niet, dan hangt hij tijdens het opstarten: kies *Machine → Reset* in VirtualBox.

Je VM's en NexusInfra klaarzetten staat in [`lab/demo/README.md`](../lab/demo/README.md). Welke vragen de begeleide setup stelt en wat je antwoordt, staat in [getting-started.md](getting-started.md#4-run-the-guided-setup).

| Test | Hoe | Verwacht | Resultaat |
|---|---|---|---|
| Handmeting E0 | Eén node met de hand, met de chronometer, volgens `lab/E0-baseline/README.md` | Je eigen tijd per stap | |
| Begeleide setup | `Show-NexusFleet` → Add machines | Eén VM wordt een `healthy` node zonder dat je een bestand schrijft | |
| Beveiliging via de setup | Neem eerst een snapshot van je NexusInfra-VM. Zelfde setup: kies `server` bij de vraag waar de `.env` staat, en daarna Enter bij *Encrypt that traffic* en bij *Let NexusFleet do that now* | Het paneel is ongeveer een minuut weg en komt terug. De node wordt `healthy`, zonder waarschuwingen | |
| Nagaan op de server | Op je NexusInfra-VM, in de map van `docker-compose.yml`: `sudo docker compose exec rabbitmq rabbitmq-diagnostics listeners` | Poort 5671 met `amqp/ssl` | |
| Eén commando | `Add-NexusNode -Address <ip> -User fleet -KeyFile <sleutel>` | `healthy` | |
| Verse VM met wachtwoord | `Add-NexusNode -Address <ip> -User <gebruiker>` | Vraagt het wachtwoord één keer en zet sleutel en sudo zelf klaar. De VM's van de template laten geen wachtwoord toe: zet op de VM eerst `PasswordAuthentication yes`, of neem een gewone Ubuntu-VM | |
| De drie criteria | `./lab/demo/Invoke-NexusDemo.ps1 -InventoryPath <jouw inventory.json>`, met een `node-broken` erin | Drie criteria houden; noteer de tijden naast E0 | |
| Node buiten je netwerk | Een Azure-VM, of een machine met `"reach": "outbound"` in een inventaris, en dan `Add-NexusNode -Path <bestand>` | `healthy`, zonder VPN | |
| Poort van buitenaf | Vanaf een **andere** machine: `Test-NetConnection <ip> -Port 9100` | `TcpTestSucceeded` `False`. Poort 9101 (Caddy) is wel open, maar geeft alleen de NexusInfra-server antwoord | |
| Backup | Stappen van A4 met een server op je VM | Zoals in A4 | |

---

# Deel C. De demo (15 tot 20 minuten)

Doe A0 vooraf, draai `Invoke-NexusLabDemo.ps1` één keer als repetitie, en start het lab daarna opnieuw (`-Remove`, en dan heel A0) voor verse hosts. Kies bij weinig tijd stuk 1, 2 en 3.

| Stuk | Tijd | Toon | Vertel |
|---|---|---|---|
| 1. MVP | 5 min | A1 | "Een verse machine wordt met één commando een node, een tweede keer verandert er niets, en één kapotte machine houdt de rest niet tegen." |
| 2. Menu | 3 min | A2: een node updaten | "Het menu heeft geen eigen logica. Het toont welk commando het uitvoert en vraagt altijd eerst bevestiging." |
| 3. Drift | 2 min | A3: agent weg, en herstellen | "NexusFleet vergelijkt met de gewenste staat en herstelt alleen wat afwijkt." |
| 4. Backups | 3 min | A4 | "NexusFleet wist nooit zelf een backup. Het zet het beleid, NexusInfra ruimt op." |
| 5. Portainer | 3 min | A7 | "Dezelfde module, een andere connector." |
| 6. Beveiliging | 4 min | A5 | "Een poortwachter voor de agent, versleuteld verkeer, en een broker-login per node die je kunt intrekken." |

**Eerlijk zeggen als het gevraagd wordt:**

- Met NexusInfra 0.4 delen de nodes nog één token (`INTERNAL_API_TOKEN`). Met de ontwikkelversie van NexusInfra krijgt elke node vanzelf een eigen token. In dit lab (0.4) zie je dat dus niet; de CI test het wel.
- Een server die verhuist, ligt even plat terwijl zijn data gekopieerd wordt. Met de standaardinstelling blijven de servers gewoon draaien.
- Met NexusInfra 0.4 ziet een node nog de commando's voor andere nodes. In de ontwikkelversie is dat opgelost; de CI test het.
- Caddy staat vanzelf aan. TLS naar de agent ook, maar alleen met de ontwikkelversie van NexusInfra; de CI test dat. Met 0.4, en altijd voor de broker, is er één stap op de NexusInfra-server nodig. De setup zet die stap zelf als je "yes" antwoordt, en NexusFleet waarschuwt tot hij gedaan is.

**De knop "New node" in het panel** toon je het best met de CI-job "Panel install" op GitHub. Zelf draaien kan ook, maar het bouwen duurt lang:

```powershell
./lab/node-lab/Start-NodeLab.ps1 -Version fleet-community -BuildFrom <pad naar NexusInfra> -WithRunner
./lab/node-lab/Test-NexusPanelInstall.ps1
```

## Als iets misgaat

- **Een host faalt:** lees de `Fix:`-zin in het resultaat. Meer staat in de log: `Show-NexusFleet` → Machines → Log.
- **"The node's agent needs RABBITMQ_URL":** `NEXUSFLEET_HOME` staat niet goed in dit venster, of `Set-NexusAgentSecret` uit A0 is nog niet gedaan.
- **Docker Hub geeft een fout bij het starten:** het lab probeert het drie keer. Start het daarna opnieuw.
- **Live lukt niets:** toon de laatste groene run van "Integration" op GitHub, met de criteria en tijden in de samenvatting.
