# De agent-geheimen uit de `.env` van NexusInfra

> Uitleg gegenereerd met Claude Code als studiemateriaal. Niet mijn leerlogboek.

## 1. Wat het doet

Elke node-agent heeft drie waarden nodig die altijd in de `.env` van NexusInfra staan: de broker-gebruiker, het
broker-wachtwoord en het `INTERNAL_API_TOKEN`. NexusFleet leest ze daar nu zelf, bij elke installatie, in plaats van
ze te laten overtypen en te bewaren. Alleen *waar* het bestand staat wordt onthouden.

## 2. Waar het staat

| Pad | Inhoud |
|---|---|
| `config/nexusinfra.psd1` | De sectie `ControlPlane`: `EnvFile`, en `Host`/`User`/`Port`/`KeyFile` als het bestand op een andere machine staat |
| `src/utils/ConvertFrom-NexusEnvFile.ps1` | Tekst van een `.env` → hashtable (commentaar, `export`, aanhalingstekens) |
| `src/utils/Get-NexusControlPlaneSecret.ps1` | Leest het bestand (lokaal of over ssh) en bouwt de broker-URL en het token als SecureString |
| `src/utils/Get-NexusAgentSecret.ps1` | De volgorde: parameters → bewaard met `Set-NexusAgentSecret` → `.env` |
| `src/public/Install-NexusNode.ps1` | Roept `Get-NexusAgentSecret` aan, alleen als er echt iets geïnstalleerd wordt |
| `src/public/Start-NexusFleetSetup.ps1` | Stap 3 vraagt één keer waar de `.env` staat en onthoudt die plaats |
| `tests/utils/ConvertFrom-NexusEnvFile.Tests.ps1`, `Get-NexusControlPlaneSecret.Tests.ps1`, `Get-NexusAgentSecret.Tests.ps1` | De tests |

## 3. Hoe het werkt

1. **Waar komen de geheimen vandaan?** `Install-NexusNode` vraagt het aan `Get-NexusAgentSecret`. Die neemt per
   geheim eerst wat je als parameter meegaf, anders wat `Set-NexusAgentSecret` bewaarde, en pas als daar niets staat
   de `.env`:

   ```powershell
   $nothingStored = $caught.FullyQualifiedErrorId -like 'NexusFleet.TokenNotStored*' -or
   $caught.FullyQualifiedErrorId -like 'NexusFleet.SecretManagementMissing*'
   if (-not $nothingStored) {
       throw $caught
   }
   if (-not $Config.ControlPlane.EnvFile) {
       # ... NexusFleet.AgentSecretMissing
   }
   ```

   Alleen "er is niets bewaard" valt door naar de `.env`. Een kluis die stuk is, wordt gemeld zoals hij is. Is er
   niets bewaard en weet NexusFleet niet waar de `.env` staat, dan komt één fout, `NexusFleet.AgentSecretMissing`
   (#225), die alle manieren noemt, de eenvoudigste eerst: de plaats van de `.env` opgeven (de begeleide setup vraagt
   ze), `Set-NexusAgentSecret`, of de parameters. Vroeger kreeg je daar alleen de melding dat SecretManagement
   ontbrak, terwijl je die sinds K23 niet nodig hebt.
2. **Het bestand lezen.** `Get-NexusControlPlaneSecret` leest het bestand op deze computer met `Get-Content`, of op de
   control plane over ssh:

   ```powershell
   $quoted = ConvertTo-NexusShellArgument -Value $path
   $result = Invoke-NexusHostCommand @ssh -Command "cat -- $quoted 2>/dev/null || sudo -n cat -- $quoted"
   ```

   `cat` eerst; `sudo -n cat` alleen als de gebruiker het bestand niet zelf mag lezen. `-n` zorgt dat sudo nooit om
   een wachtwoord vraagt.
3. **De waarden eruit halen.** `ConvertFrom-NexusEnvFile` leest de regels `KEY=waarde`: lege regels en `#` slaat het
   over, alleen het eerste `=` scheidt, en één paar aanhalingstekens rond de waarde gaat eraf.
4. **De broker-URL bouwen.** Met `ConvertTo-NexusBrokerUrl`, zoals `Set-NexusAgentSecret` dat al deed, met
   `Broker.Host` (zoals de nodes de broker bereiken) en `BROKER_PORT` uit de `.env` als die er staat.
5. **Foutmeldingen.** Elke fout eindigt met een `Fix:`: het pad klopt niet, ssh lukt niet, of er ontbreekt een
   waarde (die worden allemaal tegelijk genoemd).

## 4. Waarom zo

- **Lezen in plaats van bewaren.** Een bewaarde kopie veroudert als het wachtwoord verandert, en bewaren had een kluis
  nodig (K20). De `.env` is altijd juist, want NexusInfra zelf gebruikt hem.
- **Over ssh, niet via een API-route.** Een route in NexusInfra die de geheimen teruggeeft, zou ze aan elk API-token
  geven. De `.env` kan alleen lezen wie al op de control plane kan inloggen.
- **Met de hand blijft mogelijk.** Een waarde die je met `Set-NexusAgentSecret` bewaart of als parameter meegeeft,
  wint van de `.env`. Zo kan je één waarde overschrijven zonder het bestand te veranderen.

## 5. PowerShell-concepten

- **`FullyQualifiedErrorId`**: de vaste naam van een fout, waarop je kunt beslissen zonder de tekst te lezen.
  [ErrorRecord](https://learn.microsoft.com/dotnet/api/system.management.automation.errorrecord)
- **`$PSCmdlet.ThrowTerminatingError`**: gooit een fout met een eigen id en categorie.
  [ThrowTerminatingError](https://learn.microsoft.com/dotnet/api/system.management.automation.cmdlet.throwterminatingerror)
- **`SecureString` via `NetworkCredential`**: tekst wordt meteen een SecureString, zodat ze niet per ongeluk getoond
  wordt. [NetworkCredential](https://learn.microsoft.com/dotnet/api/system.net.networkcredential)
- **`-split '=', 2`**: splitst op het eerste `=` alleen.
  [about_Split](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_split)
- **`Mock` met `-ParameterFilter`**: de tests controleren het exacte ssh-commando zonder ssh te gebruiken.
  [Mock](https://pester.dev/docs/commands/Mock)

## 6. Zelf proberen

```powershell
Import-Module ./NexusFleet.psd1 -Force
# In config.psd1 van je gebruikersmap (of via Start-NexusFleetSetup):
# @{ ControlPlane = @{ EnvFile = '/home/admin/nexusinfra/community/.env'; Host = '192.168.0.10'; User = 'admin' } }
Connect-NexusInfra
Add-NexusNode -Address 192.168.0.50 -User fleet -KeyFile ~/.ssh/nexusfleet_lab -WhatIf
Add-NexusNode -Address 192.168.0.50 -User fleet -KeyFile ~/.ssh/nexusfleet_lab   # vraagt geen geheimen meer

# Zien falen: een verkeerd pad
# @{ ControlPlane = @{ EnvFile = '/bestaat/niet/.env'; Host = '192.168.0.10'; User = 'admin' } }
```

## 7. Controlevragen

1. In welke volgorde zoekt NexusFleet de agent-geheimen, en waarom wint een bewaarde waarde van de `.env`?
2. Waarom worden de waarden zelf nooit bewaard, alleen de plaats van het bestand?
3. Waarom gebruikt het commando eerst `cat` en dan `sudo -n cat`, en wat doet `-n`?
4. Waarom valt een fout van de kluis niet door naar de `.env`, maar "niets bewaard" wel?
5. Waarom kozen we voor ssh naar de control plane en niet voor een API-route in NexusInfra?
