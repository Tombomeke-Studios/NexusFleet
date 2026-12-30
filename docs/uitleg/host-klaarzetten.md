# Een vers geïnstalleerde host klaarzetten (K24)

> Uitleg gegenereerd met Claude Code als studiemateriaal. Niet mijn leerlogboek.

## Wat het doet

Een node toevoegen vraagt een host waar NexusFleet met een sleutel op kan, en waar de gebruiker `sudo` mag zonder
wachtwoord. Een cloud-VM heeft dat meteen, een vers geïnstalleerde Ubuntu niet. NexusFleet ziet dat nu zelf en zet de
host één keer klaar met het wachtwoord van de gebruiker: het zet zijn sleutel op de host en een sudo-regel. Daarna
gaat alles weer met de sleutel, en is het wachtwoord nooit meer nodig.

## Waar het staat

| Bestand | Functie | Rol |
|---|---|---|
| `src/core/Get-NexusHostReadiness.ps1` | `Get-NexusHostReadiness` | Eén snelle vraag aan de host: klaar, sleutel ontbreekt, sudo vraagt een wachtwoord, of onbereikbaar |
| `src/core/Invoke-NexusHostBootstrap.ps1` | `Invoke-NexusHostBootstrap` | Het klaarzetten zelf, in één ssh-verbinding met het wachtwoord |
| `src/utils/Get-NexusSshKey.ps1` | `Get-NexusSshKey` | Welke sleutel op de host komt; maakt NexusFleet's eigen sleutel de eerste keer |
| `src/transports/New-NexusAskPassFile.ps1` | `New-NexusAskPassFile` | Het mini-programma dat ssh het wachtwoord geeft |
| `src/transports/Invoke-NexusSshClient.ps1` | `-AskPass` | Zet de omgevingsvariabelen alleen terwijl ssh loopt |
| `src/transports/Invoke-NexusHostCommand.ps1` | `-Password` | `BatchMode=no` en één wachtwoordpoging, alleen hier |
| `src/utils/Test-NexusInteractive.ps1` | `Test-NexusInteractive` | Kan iemand hier een vraag beantwoorden? |
| `src/public/Add-NexusNode.ps1` | `Add-NexusNode` | Vraagt het en zet klaar vóór `Install-NexusNode` |
| `src/public/Start-NexusFleetSetup.ps1` | stap 4 | Biedt "prepare" aan als alleen SshAuth of Sudo faalt |

## Hoe het werkt

**1. Is de host klaar?** `Add-NexusNode` vraagt het elke host eerst, met één ssh-oproep:

```powershell
$result = Invoke-NexusHostCommand @ssh -Command 'sudo -n true'
if ($result.Succeeded) { 'Ready' }
elseif ($result.TransportFailed -and "$($result.StdErr)" -match 'Permission denied') { 'NeedsKey' }
elseif ($result.TransportFailed) { 'Unreachable' }
else { 'NeedsSudo' }
```

Exit 255 is van ssh zelf (de verbinding). "Permission denied" betekent: de host antwoordt, maar kent de sleutel niet.
Een andere exitcode komt van `sudo -n`: binnen, maar sudo wil een wachtwoord. Gaf je geen `-KeyFile` en weigert de host
ssh's eigen sleutels, dan probeert de functie ook NexusFleet's eigen sleutel: een host die al eens klaargezet is, kent
die.

**Eerst: kan de installatie wel lopen? (#224)** Vóór er één host gevraagd wordt, kijkt `Add-NexusNode` of er een
verbinding is (`Get-NexusSession`) en of de geheimen van de agent er zijn (`Get-NexusAgentSecret`). Anders zou je een
wachtwoord typen en de host klaarzetten, om daarna te horen dat je niet verbonden bent.

**2. Vragen.** Is de host niet klaar en kan iemand antwoorden (`Test-NexusInteractive`: een gebruikerssessie en
invoer van een terminal, ook die van VS Code, #227), dan vraagt `Add-NexusNode`:
"... is not prepared for NexusFleet yet ... Prepare it now with the password of tom (yes/no)", en daarna het wachtwoord,
verborgen (`Read-NexusAnswer -AsSecureString`). Eén keer per oproep, ook voor meerdere hosts. Met `-Password` vraagt
het niets. Kan niemand antwoorden (het panel, een script), dan vraagt het ook niets: de preflight zegt dan wat ontbreekt.

**3. De sleutel.** `Get-NexusSshKey` geeft de sleutel van `-KeyFile` (de publieke uit `.pub`, of via `ssh-keygen -y`), of
NexusFleet's eigen sleutel in de gebruikersmap:

```powershell
$output = & ssh-keygen -q -t ed25519 -N '' -C 'nexusfleet' -f $KeyFile 2>&1
```

**4. Het wachtwoord naar ssh.** ssh leest een wachtwoord nooit van stdin. Het vraagt het aan de terminal, of aan een
programma dat in `SSH_ASKPASS` staat. NexusFleet schrijft zo'n programma, zonder wachtwoord erin:

```sh
#!/bin/sh
printf '%s\n' "$NEXUSFLEET_SSH_PASSWORD"
```

`Invoke-NexusSshClient -AskPass` zet drie omgevingsvariabelen, start ssh, en zet ze in een `finally` terug zoals ze
waren. Het programma wordt daar ook verwijderd:

```powershell
[System.Environment]::SetEnvironmentVariable('SSH_ASKPASS', $askPassFile)
[System.Environment]::SetEnvironmentVariable('SSH_ASKPASS_REQUIRE', 'force')
[System.Environment]::SetEnvironmentVariable('NEXUSFLEET_SSH_PASSWORD', [System.Net.NetworkCredential]::new('', $AskPass).Password)
```

`SSH_ASKPASS_REQUIRE=force` zegt ssh: altijd het programma gebruiken, ook als er een terminal is.
`Invoke-NexusHostCommand -Password` zet daarvoor `BatchMode=no` en `NumberOfPasswordPrompts=1`.

**5. Op de host.** Eén shell-script, met twee stdin-regels: de publieke sleutel en het sudo-wachtwoord.

```sh
IFS= read -r key || exit 90
IFS= read -r pw || pw=''
...
if grep -qxF "$key" "$HOME/.ssh/authorized_keys"; then echo "key=present"
else
  if [ -n "$(tail -c 1 "$HOME/.ssh/authorized_keys")" ]; then echo >> "$HOME/.ssh/authorized_keys"; fi
  printf '%s\n' "$key" >> "$HOME/.ssh/authorized_keys" && echo "key=added"
fi
...
printf '%s ALL=(ALL) NOPASSWD:ALL\n' "$user" > "$tmp"
if printf '%s\n' "$pw" | sudo -S -p '' sh -c "visudo -cqf '$tmp' && install -m 440 -o root -g root '$tmp' /etc/sudoers.d/nexusfleet-$user" 2>/dev/null; then
```

- `grep -qxF`: de sleutel staat er al (hele regel, letterlijk), dan niet nog eens. Zo verandert een tweede run niets.
- `sudo -S` leest het wachtwoord van stdin; `-p ''` toont geen prompt.
- `visudo -cqf` controleert de regel eerst. Een kapot sudoers-bestand zou sudo voor iedereen blokkeren.
- `install -m 440 -o root -g root` kopieert het bestand met de juiste eigenaar en rechten in één keer.
- Als root: geen sudo-regel nodig, maar wel `sudo` zelf (elke stap gebruikt `sudo -n`), dus `apt-get install sudo` als
  het ontbreekt.

Het script drukt `key=...` en `sudo=...` af; `ConvertFrom-NexusFactLine` maakt daar een hashtable van, en de functie
maakt er één resultaatobject van (`NexusFleet.BootstrapResult`: Success, Changed, Detail, Error).

**6. Daarna.** De host krijgt de sleutel als `KeyFile`, `Install-NexusNode` loopt zoals altijd, en de host wordt met die
sleutel in de inventaris gezet.

## Waarom zo

- **Klaarzetten in plaats van een eigen gebruiker `nexusfleet`.** Een eigen gebruiker aanmaken is een stap méér: je
  moet toch met de bestaande gebruiker en zijn wachtwoord binnen.
- **Eén keer, niet bij elke run.** Met `sudo -S` bij elke stap moest het wachtwoord bewaard of telkens getypt worden.
- **`SSH_ASKPASS` in plaats van `sshpass`.** `sshpass` is een extra programma (niet op Windows) en geeft het wachtwoord
  via een opdrachtregel of bestand. `SSH_ASKPASS` zit in OpenSSH zelf.
- **Niet de prompt van ssh zelf.** Die werkt niet zonder terminal (het panel) en vraagt het wachtwoord twee keer.
- **Host na host, niet parallel.** Omgevingsvariabelen gelden voor het hele PowerShell-proces. Twee hosts tegelijk
  zouden elkaars wachtwoord kunnen zien.

## PowerShell-concepten

- **`try`/`finally`**: `finally` loopt altijd, ook na een fout, dus de variabelen en het bestand worden altijd
  opgeruimd. [about_Try_Catch_Finally](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_try_catch_finally)
- **`[System.Environment]::SetEnvironmentVariable`**: een omgevingsvariabele van dit proces zetten; `$null` verwijdert
  ze. Kindprocessen (ssh, en ssh's askpass) erven ze.
  [Environment.SetEnvironmentVariable](https://learn.microsoft.com/dotnet/api/system.environment.setenvironmentvariable)
- **`SecureString` en `NetworkCredential`**: een wachtwoord blijft een SecureString tot het laatste moment.
  [SecureString](https://learn.microsoft.com/dotnet/api/system.security.securestring)
- **`[System.IO.File]::SetUnixFileMode`**: rechten van een bestand op Linux/macOS (hier 700).
  [File.SetUnixFileMode](https://learn.microsoft.com/dotnet/api/system.io.file.setunixfilemode)
- **`Mock` op een extern programma**: Pester kan `ssh` vervangen; de mock ziet dezelfde omgevingsvariabelen, zo test
  `Invoke-NexusSshClient.Tests.ps1` dat ze alleen tijdens ssh bestaan.
  [Mock](https://pester.dev/docs/commands/Mock)
- **`$PesterBoundParameters`**: in een mock de parameters die echt meegegeven zijn. Een gewone `$KeyFile` vindt anders
  de variabele `$keyFile` van de test zelf (PowerShell kijkt niet naar hoofdletters).
  [Mock](https://pester.dev/docs/commands/Mock)

## Zelf proberen

Een VM uit de lab-template, of een verse Ubuntu met OpenSSH aan, met een gebruiker `tom`:

```powershell
Import-Module ./NexusFleet.psd1 -Force
Connect-NexusInfra
Add-NexusNode -Address 192.168.0.50 -User tom -WhatIf    # zegt alleen dat hij de host zou klaarzetten
Add-NexusNode -Address 192.168.0.50 -User tom            # vraagt, vraagt het wachtwoord, zet klaar, installeert
Add-NexusNode -Address 192.168.0.50 -User tom            # tweede keer: vraagt niets meer
```

Op de host: `cat /etc/sudoers.d/nexusfleet-tom` en `cat ~/.ssh/authorized_keys`.

Laten mislukken: typ een fout wachtwoord ("the host refused the password for tom"), of zet
`PasswordAuthentication no` in `/etc/ssh/sshd_config` van de host.

Tests: `Invoke-Pester ./tests/core/Invoke-NexusHostBootstrap.Tests.ps1, ./tests/transports -Output Detailed`.

## Controlevragen

1. Waarom kan NexusFleet het wachtwoord niet gewoon via stdin aan ssh geven, zoals de agent-geheimen?
2. Wat gebeurt er met `NEXUSFLEET_SSH_PASSWORD` als ssh halverwege een fout gooit? Waar zie je dat in de code?
3. Waarom wordt de sudo-regel eerst met `visudo` gecontroleerd, en waarom in een tijdelijk bestand?
4. Hoe weet `Get-NexusHostReadiness` het verschil tussen "sleutel ontbreekt" en "host onbereikbaar"?
5. Waarom mag het klaarzetten niet in `ForEach-Object -Parallel` gebeuren?
6. Waarom kijkt het script naar het laatste teken van `authorized_keys` voor het een sleutel toevoegt (#323)?
