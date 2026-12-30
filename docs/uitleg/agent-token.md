# Een eigen token per node

> Uitleg gegenereerd met Claude Code als studiemateriaal. Niet mijn leerlogboek.

_Stand: de stap `AgentToken` (#299), keuze K50 in [ontwerpkeuzes.md](../ontwerpkeuzes.md)._

## 1. Wat het doet

NexusInfra bewijst met een token dat het de agent op een node mag aansturen. Vroeger was dat voor elke node hetzelfde token
(`INTERNAL_API_TOKEN`). Wie één node overnam, had dus de sleutel van alle andere. Nu krijgt elke node een eigen token, en
komt het gedeelde token niet meer op de node. Dat gebeurt vanzelf als NexusInfra het ondersteunt; een oudere NexusInfra
(0.4) blijft het gedeelde token gebruiken.

## 2. Waar het staat

| Pad | Inhoud |
|---|---|
| `src/connectors/NexusInfra/AgentToken.ps1` | De stap (Order 27): nakijken, een token laten maken, terugdraaien |
| `src/connectors/NexusInfra/AgentContainer.ps1` | Zet het token in het env-bestand van de agent |
| `src/connectors/NexusInfra/AgentReachable.ps1` | Bewijst op het einde dat NexusInfra de agent met dat token kan aanroepen |
| `config/nexusinfra.psd1` | `Agent.PerNodeToken` (aan) en `Agent.EnvNames.AgentToken` |
| `tests/core/Invoke-NexusHostInstall.Tests.ps1` | De context "a token of its own for every agent (K50)" |
| `tests/shell/HostScripts.Tests.ps1` | Wat er echt in het env-bestand komt |
| `tests/public/Install-NexusNode.Integration.Tests.ps1` | Echt, in het node-lab |

## 3. Hoe het werkt

1. **Kan NexusInfra dit?** De Test vraagt `GET /nodes`. Een NexusInfra met deze functie zet bij elke node `agentToken: true`
   of `false`. Staat dat veld er niet, dan is de stap klaar en verandert er niets:

   ```powershell
   $supported = @($nodes | Where-Object { $null -ne $_.agentToken }).Count -gt 0
   ```

2. **Is het in orde?** Dat vraagt twee kanten: NexusInfra heeft een token voor deze node, en de agent heeft er een in zijn
   env-bestand. Mist er één, dan zet de Test `State.AgentTokenChanging`, zodat AgentContainer weet dat de agent opnieuw moet starten.
3. **Apply** vraagt NexusInfra om een token met `POST /nodes/<id>/agent-token`. NexusInfra toont het maar één keer. Het gaat
   meteen bij de geheimen die het log verbergt, en in `State.AgentToken` als SecureString.
4. **AgentContainer** stuurt het over stdin naar de node, op de plaats van het gedeelde token:

   ```powershell
   if ($Context.State.AgentToken) {
       $internalToken = $Context.State.AgentToken
       $ownTokenEnv = "$(& $q $agent.EnvNames.AgentToken) " + '"$internal_token"'
   }
   ```

   Het staat dan onder twee namen in het bestand. De nieuwe agent leest `AGENT_TOKEN`; een oud agent-image kent die naam niet
   en leest `INTERNAL_API_TOKEN`. Zo werken ze allebei, en geen van beide kent het gedeelde token.
5. **Rollback.** Mislukt er iets, dan komt eerst de oude agent terug (AgentContainer), en daarna vergeet NexusInfra het
   nieuwe token (`DELETE /nodes/<id>/agent-token`). De oude agent kent immers alleen het gedeelde.
6. **`-Force`** houdt een token dat werkt. Kan NexusInfra de agent er niet mee aanroepen, dan maakt de stap een nieuw.
7. **Intrekken** gaat vanzelf: `Remove-NexusNode` verwijdert de node, en NexusInfra vergeet daarmee zijn token.

## 4. Waarom zo

- **Aan, zonder schakelaar om over na te denken.** Een veilige instelling die je zelf moet aanzetten, vergeet je. Het kost
  hier niets extra: geen ssh naar de control plane en geen configuratie.
- **NexusInfra maakt het token, niet NexusFleet.** NexusInfra moet het zelf bewaren, want het stuurt het mee met elke oproep.
- **Een eigen stap vóór AgentContainer.** Zo heeft het token een eigen Test, een eigen regel in het plan en een eigen rollback.
- **Zonder `SECRETS_KEY` stopt de installatie.** NexusInfra kan het token dan niet versleuteld bewaren. Verworpen: stil
  terugvallen op het gedeelde token, want dan denk je dat je veiliger bent dan je bent.
- **Wat het niet oplost:** de broker. Daarvoor is er een broker-gebruiker per node ([beveiligde-verbinding.md](beveiligde-verbinding.md), K45 en K51).

## 5. PowerShell-concepten

| Concept | Wat het is | Meer |
|---|---|---|
| `$null -ne $_.agentToken` | Een veld dat niet bestaat, geeft `$null`. `$false` is niet `$null`, dus dit maakt het verschil tussen "nee" en "ken ik niet". | [about_Comparison_Operators](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_comparison_operators) |
| SecureString | Tekst die niet leesbaar in een variabele staat. Pas vlak voor het versturen wordt ze uitgepakt. | [SecureString](https://learn.microsoft.com/dotnet/api/system.security.securestring) |
| Een gedeelde hashtable (`$Context.State`) | Stappen van dezelfde node geven er waarden in door. | [about_Hash_Tables](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_hash_tables) |

## 6. Zelf proberen

In een node-lab met NexusInfra `dev` (`./lab/node-lab/Start-NodeLab.ps1 -Version dev-lab -BuildFrom <map van NexusInfra>`):

```powershell
$hosts | Install-NexusNode -WhatIf | Select-Object -ExpandProperty Steps     # zie de regel AgentToken
$hosts | Install-NexusNode

# Alleen de namen in het env-bestand, nooit de waarden:
ssh -p 2231 -i ./lab/node-lab/.keys/id_ed25519 fleet@127.0.0.1 "sudo cut -d= -f1 /etc/nexusinfra/agent.env"
```

Zien falen: maak in NexusInfra een nieuw token voor de node (`POST /nodes/node-lab1/agent-token`). De node blijft *healthy*,
maar `Install-NexusNode` stopt bij `AgentReachable`. Met `-Force` komt het weer goed.

## 7. Controlevragen

1. Wat kon iemand die één node overnam met het gedeelde token, en wat kan hij nu nog?
2. Hoe weet NexusFleet of NexusInfra een token per node kent?
3. Waarom komt bij een rollback eerst de oude agent terug, en wordt daarna pas het token vergeten?
4. Waarom staat het token onder twee namen in het env-bestand?
5. Waarom blijft een node *healthy* als zijn token niet meer klopt?
