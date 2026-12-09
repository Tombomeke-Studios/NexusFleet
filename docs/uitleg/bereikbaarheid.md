# Overal bereikbaar: jump host en NexusFleet op de NexusInfra-server (K25)

> Uitleg gegenereerd met Claude Code als studiemateriaal. Niet mijn leerlogboek.

## Wat het doet

NexusFleet moet een machine kunnen bereiken waar ze ook staat: op je eigen netwerk, in een ander datacenter of in
Azure, en vanaf je Windows-pc of vanaf de server waar NexusInfra draait. Een machine met alleen een privé-adres bereikt
NexusFleet nu via een **jump host**: één machine met SSH open die de verbinding doorgeeft. En wie NexusFleet op de
NexusInfra-server zelf draait, krijgt een duidelijke fout in plaats van nodes die de broker op zichzelf zoeken.

## Waar het staat

| Bestand | Functie | Rol |
|---|---|---|
| `src/utils/ConvertFrom-NexusJumpHost.ps1` | `ConvertFrom-NexusJumpHost` | Splitst `azureuser@bastion:2222` in gebruiker, adres en poort |
| `src/utils/ConvertTo-NexusHostList.ps1` | `ConvertTo-NexusHostList` | Controleert `jumpHost` en `jumpKeyFile` in de inventaris; dubbels per jump host |
| `src/utils/Get-NexusSshParameter.ps1` | `Get-NexusSshParameter` | Voegt de jump-instellingen toe aan de ssh-parameters van een host |
| `src/transports/Get-NexusSshProxyCommand.ps1` | `Get-NexusSshProxyCommand` | Bouwt de tweede ssh-opdracht (naar de jump host) |
| `src/transports/Get-NexusSshPath.ps1` | `Get-NexusSshPath` | Het volledige pad van het ssh-programma |
| `src/transports/Invoke-NexusHostCommand.ps1` | `-JumpHostName` e.a. | Zet `ProxyCommand` en `HostKeyAlias` op de ssh-opdracht |
| `src/utils/Save-NexusUserInventory.ps1` | `Save-NexusUserInventory` | Bewaart de jump host bij de host |
| `src/public/Add-NexusNode.ps1` | `-JumpHost`, `-JumpKeyFile` | Hetzelfde zonder inventarisbestand |
| `src/utils/Test-NexusLoopbackHost.ps1` | `Test-NexusLoopbackHost` | Is dit adres "deze computer" (localhost, 127.x, ::1)? |
| `src/utils/Assert-NexusBrokerUrl.ps1`, `src/connectors/NexusInfra/Connector.ps1`, `src/public/Install-NexusNode.ps1` | | Weigeren een broker of agent link op localhost |
| `src/utils/Get-NexusPublicUrl.ps1`, `src/public/Connect-NexusFleet.ps1` | `Get-NexusPublicUrl`, `PublicUrl` | Het adres dat de nodes krijgen: het publieke adres van NexusInfra (`panelUrl`) als je op localhost verbindt |
| `src/utils/Read-NexusLocalFile.ps1` | `Read-NexusLocalFile` | Leest de `.env` op deze computer, met `sudo -n cat` als alleen root hem mag lezen |

## Hoe het werkt

**1. De inventaris.** Een host krijgt (of erft uit `defaults`) een `jumpHost`. `ConvertTo-NexusHostList` laat
`ConvertFrom-NexusJumpHost` hem lezen met één reguliere expressie en schrijft hem altijd op dezelfde manier terug:

```powershell
$jumpHost = "$($jump.User)@${jumpAddress}:$($jump.Port)"     # azureuser@bastion.example.com:22
```

Een lege `jumpHost` op een host zet de standaard uit voor die ene host. Dubbels worden nu per jump host geteld:
`10.0.0.4` achter twee verschillende jump hosts zijn twee machines.

**2. De ssh-parameters.** Alle commando's (preflight, installatie, status, verwijderen, klaarzetten) halen hun
ssh-instellingen uit één functie, `Get-NexusSshParameter`. Daar komen de jump-instellingen bij:

```powershell
$ssh.JumpHostName = $jump.Address
$ssh.JumpUserName = $jump.User
```

Daardoor hoeft geen enkel ander commando iets van jump hosts te weten.

**3. De ssh-opdracht.** `Invoke-NexusHostCommand` voegt twee opties toe:

```powershell
'-o', "ProxyCommand=$(Get-NexusSshProxyCommand @proxy)",
'-o', "HostKeyAlias=${HostName}:$Port@${JumpHostName}:$JumpPort"
```

De `ProxyCommand` is een tweede ssh, naar de jump host, met `-W "[%h]:%p"`: "geef één verbinding door naar host `%h`
op poort `%p`". De echte login (sleutel, host key, het commando, de geheimen op stdin) gaat daar versleuteld doorheen
naar de host zelf. De jump host ziet dus alleen versleutelde bytes.

**4. Paden met spaties.** De tweede ssh wordt op Linux door een shell gestart en op Windows door OpenSSH zelf.
`Get-NexusSshProxyCommand` zet daarom elk pad tussen dubbele aanhalingstekens, verdubbelt een `%` (ssh leest `%h` en
`%p`), en weigert een pad met `"`, `$` of een backtick.

**5. localhost.** NexusFleet geeft elke node het adres van de broker mee. Standaard haalt het dat uit het
panel-adres. Op de NexusInfra-server zelf is dat vaak `http://localhost:9400`, en dan zou elke node de broker op
zichzelf zoeken. `Test-NexusLoopbackHost` herkent zo'n adres; de preflight laat de check `Broker` dan meteen falen,
zonder de host iets te vragen, en `Install-NexusNode` stopt vóór de eerste host.

Beter nog: NexusInfra geeft zijn publieke adres (`PANEL_URL`) in `GET /config`. Verbind je op localhost, dan bewaart
`Connect-NexusFleet` dat adres als `PublicUrl` op de sessie:

```powershell
if ((Test-NexusLoopbackHost -Name ([uri]$BaseUrl).Host) -and ... $account.PanelUrl) {
    $publicUrl = $account.PanelUrl
}
```

`Get-NexusConfig` leidt het broker-adres dan af van `PublicUrl`, en `Get-NexusPublicUrl` geeft het aan wie de agent
link bouwt. Zo werkt NexusFleet op de server zonder dat je iets instelt.

**6. De `.env` op de server.** De installer van NexusInfra laat alleen root de `.env` lezen. `Read-NexusLocalFile`
probeert eerst gewoon te lezen, en anders `sudo -n cat` (zonder wachtwoordvraag), net zoals het lezen over ssh al deed.

## Waarom zo

- **Een `ProxyCommand` in plaats van `ssh -J`.** Met `-J` start ssh de tweede ssh zonder onze opties: die kan dan
  blijven wachten op "yes" bij een nieuwe host key, of op een wachtwoord. Met een eigen `ProxyCommand` krijgt de jump
  dezelfde regels als elke andere call (BatchMode, time-out, accept-new, de sleutel).
- **Geen eigen configbestand (`-F`).** ssh geeft `-F` wel door aan de tweede ssh, maar zonder aanhalingstekens, dus
  een gebruikersmap met een spatie (`C:\Users\Tom Dekoning`) zou breken.
- **`HostKeyAlias`.** Zonder alias staat de sleutel van `10.0.0.4` maar één keer in known_hosts. Een tweede netwerk
  met hetzelfde adres zou dan een "gewijzigde" sleutel hebben en geweigerd worden, of erger: verwisseld kunnen worden.
- **Geen VPN.** Dat was een afspraak van het project. De nodes verbinden zelf met de control plane (broker, agent
  link), en NexusFleet gebruikt gewone ssh, rechtstreeks of via één jump host.

## PowerShell-concepten

- **`-match` en `$Matches` met benoemde groepen** (`(?<user>...)`): na een geslaagde match staat elke groep in
  `$Matches.user`. Let op: `-match` is niet hoofdlettergevoelig, `-cmatch` wel.
  [about_Regular_Expressions](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_regular_expressions)
- **Splatting met een hashtable** (`Invoke-NexusHostCommand @ssh`): de sleutels worden parameters. Zo kan
  `Get-NexusSshParameter` parameters toevoegen zonder dat de aanroepers veranderen.
  [about_Splatting](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_splatting)
- **`$obj.PSObject.Properties['JumpHost']`**: kijkt of een object die eigenschap heeft, zodat ook een object zonder
  jump host (de control plane in `Get-NexusControlPlaneSecret`) werkt.
  [about_PSObject](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_intrinsic_members)
- **`[System.Net.IPAddress]::TryParse` en `IsLoopback`**: .NET leest een IP-adres en zegt of het "deze computer" is.
  [IPAddress.IsLoopback](https://learn.microsoft.com/dotnet/api/system.net.ipaddress.isloopback)
- **Een native programma mocken in Pester** (`Mock -CommandName sudo`): werkt zolang er niets naar het programma
  gepipet wordt. [Pester Mock](https://pester.dev/docs/usage/mocking)
- **`Set-ItResult -Skipped`**: een Integration-test slaat zichzelf over als het lab niet draait.
  [Pester Set-ItResult](https://pester.dev/docs/commands/Set-ItResult)

## Zelf proberen

```powershell
Import-Module ./NexusFleet.psd1 -Force
# Hoe een jump host gelezen wordt (interne functie, via de module):
& (Get-Module NexusFleet) { ConvertFrom-NexusJumpHost -Text 'bastion.example.com:2222' -DefaultUser 'azureuser' }
# De tweede ssh-opdracht die NexusFleet bouwt:
& (Get-Module NexusFleet) { Get-NexusSshProxyCommand -SshPath (Get-NexusSshPath) -HostName 'bastion.example.com' -UserName 'azureuser' -KeyFile 'C:\Users\Tom Dekoning\.ssh\azure.pem' }
# Een plan door een jump host, zonder iets te veranderen:
Add-NexusNode -Address 10.1.0.4 -User azureuser -JumpHost bastion.example.com -Reach outbound -WhatIf
# De tests:
Invoke-Pester ./tests/transports, ./tests/utils/ConvertFrom-NexusJumpHost.Tests.ps1 -Output Detailed
```

Laten falen: geef een jump host die met een streepje begint (`-JumpHost '-oProxyCommand=x'`) en kijk naar de fout van
`Add-NexusNode`. Of verbind met `-BaseUrl http://localhost:9400` en draai `Test-NexusHost`: de check `Broker` faalt
met een `Fix:`.

## Controlevragen

1. Waarom gaat de login naar de host zelf nog altijd end-to-end, ook al loopt de verbinding via de jump host? Wat ziet
   de jump host wel en niet?
2. Waarom gebruikt NexusFleet een eigen `ProxyCommand` en niet gewoon `ssh -J`?
3. Wat zou er misgaan zonder `HostKeyAlias` als twee datacenters allebei een machine op `10.0.0.4` hebben?
4. Waarom is `localhost` als broker-adres altijd fout voor een node, en waar in de code wordt dat tegengehouden?
5. Waarom gebruikt NexusFleet het publieke adres van NexusInfra alleen als je op localhost verbindt, en niet altijd?
6. Waarom hoeven `Test-NexusHost`, `Get-NexusFleetStatus` en `Remove-NexusNode` niets te weten van jump hosts?
