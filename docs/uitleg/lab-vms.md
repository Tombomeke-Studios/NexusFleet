# Lab-VM's in VirtualBox

> Uitleg gegenereerd met Claude Code als studiemateriaal. Niet mijn leerlogboek.

## 1. Wat het doet

Twee scripts maken echte VM's voor de demo. Het eerste maakt van een verse Ubuntu-VM een template. Het tweede maakt
daar klonen van, zoekt hun IP-adres en neemt een snapshot `fresh`, zodat je elke demo vanaf een schone host start.

## 2. Waar het staat

- `lab/vm-template/prepare-template.sh`: draait één keer als root op de template-VM (bash).
- `lab/vm-template/New-NexusLabVm.ps1`: draait op Windows, stuurt VirtualBox aan met `VBoxManage`.
- `lab/vm-template/README.md`: de stappen. `lab/demo/README.md` (sectie 2): wat een lab-VM nodig heeft.

Ze horen niet bij de module: de build neemt ze niet mee, maar PSScriptAnalyzer controleert het PowerShell-script wel.

## 3. Hoe het werkt

**De template.** Het script installeert de updates, maakt de gebruiker `fleet` (inloggen alleen met een SSH-key, `sudo`
zonder wachtwoord) en zet wachtwoord- en root-login over SSH uit. Daarna drie dingen die een kloon nodig heeft:

1. Een netplan-config voor elke kaart waarvan de naam met `en` begint, met DHCP:

   ```yaml
   match:
     name: "en*"
   dhcp4: true
   ```

2. Een service die bij elke opstart kijkt of de host nog de naam van de template heeft. Zo ja, dan maakt hij nieuwe
   SSH-hostkeys en een naam uit de machine-id: `suffix=$(head -c 4 /etc/machine-id)`, dus `node-1a2b`.
3. Het IP-adres op het loginscherm: `IP: \4{enp0s3}` in `/etc/issue`.

Tot slot maakt het `/etc/machine-id` leeg en wist het de hostkeys, zodat elke kloon ze zelf opnieuw maakt.

**De klonen.** `New-NexusLabVm.ps1` doet per VM `VBoxManage clonevm ... --options link` (een *linked clone*: hij deelt
de schijf van de snapshot en bewaart alleen zijn eigen wijzigingen), zet het geheugen en start hem. Om het IP te
vinden pingt het het hele subnet in parallel, zodat Windows de MAC-adressen leert, en zoekt het daarna het MAC-adres
van de VM op met `Get-NetNeighbor`. Antwoordt poort 22, dan is de eerste opstart klaar en neemt het de snapshot
`fresh`. Het script geeft de VM's terug als objecten.

`Invoke-VBox` is een kleine functie rond `VBoxManage`: ze controleert `$LASTEXITCODE` en gooit een fout met de uitvoer
erbij, zodat een mislukte opdracht niet ongemerkt voorbijgaat.

## 4. Waarom zo

- **De naam uit de machine-id, niet uit het MAC-adres.** Een eerdere versie las het MAC-adres, maar de service draaide
  toen de netwerkkaart nog niet bestond. systemd maakt de machine-id aan vóór er een service start.
- **DHCP op `en*`.** De installer bindt de netwerkconfig aan het MAC-adres van de template; een kloon krijgt een
  nieuw MAC-adres en had dus geen IP.
- **`\4{enp0s3}`** in plaats van `\4`: zonder kaartnaam toont `\4` het adres van de hostnaam, en dat is loopback.
- **Geen Docker in de template.** `Install-NexusNode` installeert Docker zelf; anders bewijst de demo dat deel niet.
- **Linked clones** in plaats van volledige kopieën: ze zijn in seconden klaar en kosten weinig schijfruimte.
  Verworpen: per VM opnieuw Ubuntu installeren, want dat duurt per VM een kwartier en geeft telkens kans op fouten.

## 5. PowerShell-concepten

- **`$LASTEXITCODE`**: de exitcode van het laatste externe programma. PowerShell gooit geen fout als een programma
  faalt, dus je moet hem zelf controleren. [about_Automatic_Variables](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_automatic_variables)
- **`ForEach-Object -Parallel` met `$using:`**: de ping-sweep loopt in 64 runspaces tegelijk; `$using:Subnet` brengt de
  variabele erin. [ForEach-Object](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/foreach-object)
- **`Get-NetNeighbor`**: de buurtabel (ARP) van Windows: welk IP-adres hoort bij welk MAC-adres.
  [Get-NetNeighbor](https://learn.microsoft.com/powershell/module/nettcpip/get-netneighbor)
- **`SuppressMessageAttribute`**: zet één PSScriptAnalyzer-regel uit voor dit script, met een reden
  (`Write-Host` mag hier, want het script is voor iemand aan het toetsenbord).
  [PSScriptAnalyzer](https://learn.microsoft.com/powershell/utility-modules/psscriptanalyzer/overview)

## 6. Zelf proberen

```powershell
# Op Windows, nadat de template de snapshot 'basis' heeft:
./lab/vm-template/New-NexusLabVm.ps1 -Count 2 -Subnet 192.168.0

# Zien falen: een template die niet bestaat
./lab/vm-template/New-NexusLabVm.ps1 -Template bestaat-niet
```

```bash
# Op de template-VM, als root:
sudo bash prepare-template.sh ~/nexusfleet_lab.pub
# Zien falen: geen public key
sudo bash prepare-template.sh "geen key"
```

## 7. Controlevragen

1. Waarom krijgt een kloon zonder de netplan-config met `en*` geen IP-adres?
2. Waarom komt de hostname uit de machine-id, en wat gebeurt er als `/etc/machine-id` in de template niet leeggemaakt wordt?
3. Waarom controleert `Invoke-VBox` `$LASTEXITCODE`, en wat zou er gebeuren zonder die controle?
4. Waarom installeert de template Docker níet, terwijl elke node Docker nodig heeft?
5. Hoe vindt `New-NexusLabVm.ps1` het IP-adres van een VM, en waarom eerst een ping-sweep?
