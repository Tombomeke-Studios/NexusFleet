# Uitleg — index

> Uitleg gegenereerd met Claude Code als studiemateriaal. Niet mijn leerlogboek.

Eén bestand per onderwerp. Elk bestand groeit mee wanneer de code van dat onderwerp verandert.

**Wil je weten of je alles snapt? Begin bij [controlevragen.md](controlevragen.md).**

| Onderwerp | Bestand | Over |
|---|---|---|
| Module-opbouw | [module-opbouw.md](module-opbouw.md) | De mappenstructuur, de manifest en de loader |
| Kwaliteitscontrole | [kwaliteitscontrole.md](kwaliteitscontrole.md) | PSScriptAnalyzer-regels, de exporttest, de Pester-valkuil, de shell-tests en de CI |
| Repository-instellingen | [repository-instellingen.md](repository-instellingen.md) | `.gitignore`, `.gitattributes` en waarom scripts LF nodig hebben |
| Parallel uitvoering | [parallel-uitvoering.md](parallel-uitvoering.md) | E2 (`-Parallel`, ThreadJob, Start-Job) en E3 (mocks in runspaces) |
| SSH-transport | [ssh-transport.md](ssh-transport.md) | E1: `ssh`, remoting en Posh-SSH; geheimen via stdin; de lab-doelhost |
| Logging | [logging.md](logging.md) | Run-context, `Write-NexusLog`, redactie, logs vanuit `-Parallel` |
| Configuratie | [configuratie.md](configuratie.md) | `config/nexusinfra.psd1`, lokale overschrijving, validatie |
| API-client | [api-client.md](api-client.md) | `Invoke-NexusApi`: token, herhalen, foutcodes, de http-regel, echte HTTP-tests |
| Experimenten in gewone taal | [experimenten-in-gewone-taal.md](experimenten-in-gewone-taal.md) | Wat E1–E4 moesten beslissen en waarom de voorstellen zo zijn, zonder vakjargon |
| Stappen en rollback | [stappen-en-rollback.md](stappen-en-rollback.md) | Stappencontract, de step runner, idempotentie, terugdraaien, dry run |
| Verbinden | [verbinden.md](verbinden.md) | `Connect-NexusInfra`, SecretManagement, de sessie, de help-test |
| Inventaris | [inventaris.md](inventaris.md) | `Import-NexusInventory`: JSON-formaat, defaults, controles, dubbels |
| Preflight | [preflight.md](preflight.md) | `Test-NexusHost`: de checks, het parallelle patroon in de praktijk, drie soorten tests |
| Installatie | [installatie.md](installatie.md) | `Install-NexusNode`: de vier stappen, geheimen naar de agent, `-WhatIf`, de nep-fleet, het node-lab |
| Status | [status.md](status.md) | `Get-NexusFleetStatus` en `Export-NexusFleetStatus`: twee kanten van een node, nooit stoppen, export |
| Bereik (outbound) | [agent-link.md](agent-link.md) | `reach: outbound`: de agent verbindt zelf, link-token per node, geen open poort, de check `AgentLink` |
| CI/CD | [ci-cd.md](ci-cd.md) | Testresultaten en dekking in CI, het buildscript, de release-workflow, schaaltests, het demoscript |
| CI-kwaliteitspoorten | [ci-kwaliteitspoorten.md](ci-kwaliteitspoorten.md) | Commitberichten, lint in code scanning (SARIF), ondergrens voor de dekking, actionlint, macOS |
| CI-beveiliging | [ci-beveiliging.md](ci-beveiliging.md) | Actions vast op een commit-SHA, gitleaks, OpenSSF Scorecard, rechten per job |
| Bulkacties en uitschrijven | [bulkacties-en-uitschrijven.md](bulkacties-en-uitschrijven.md) | `Remove-NexusNode`, `Get-NexusServer`, `Invoke-NexusFleetAction`: de volgorde van uitschrijven, pagina's, pakketten van 100 |
| Drift detection | [drift-detection.md](drift-detection.md) | `Sync-NexusFleet`: de inventaris als gewenste staat, de droge run als vergelijking, verschillen in woorden, herstellen |
| Gedeelde hulpfuncties | [gedeelde-hulpfuncties.md](gedeelde-hulpfuncties.md) | De gedeelde lus per server (`Invoke-NexusHostLoop`), ssh- en API-parameters, `sleutel=waarde` lezen |
| Weergave | [weergave.md](weergave.md) | De standaardtabellen voor de resultaten (`NexusFleet.format.ps1xml`): hoe PowerShell ze kiest, waarom de objecten heel blijven |
| Rolling onderhoud | [rolling-onderhoud.md](rolling-onderhoud.md) | `Update-NexusNode`: de nodes na elkaar in onderhoud, de upgrade als installatie met `-Force`, stoppen bij de eerste fout |
| Connectoren | [connectoren.md](connectoren.md) | De extra "connectoren" (K15): het register van platformen, stappen per platform, de sleutel `Platform`, de operaties, de geheimen per platform (K28), de Portainer-connector (K27, K29), geen vragen als alles gegeven is (#181) |
| Gebruikersmap en geheimen | [config-en-geheimen.md](config-en-geheimen.md) | De gebruikersmap (K19), geheimen zonder kluis (K20), de controle van de broker-URL, `Set-NexusAgentSecret`, `Read-NexusAnswer` |
| Het eenvoudige pad | [eenvoudig-pad.md](eenvoudig-pad.md) | `Connect-NexusFleet` vraagt het token en onthoudt het panel, het broker-adres van het panel, `Add-NexusNode` zonder inventarisbestand (K21) |
| TUI | [tui.md](tui.md) | `Show-NexusFleet`: een menu tekenen, toetsen lezen, plan en bevestiging per actie |
| Begeleide setup | [begeleide-setup.md](begeleide-setup.md) | `Start-NexusFleetSetup`: de zes stappen, één vraagfunctie (`Read-NexusAnswer -Choice`), velden controleren met de regels van de inventaris |
| Lab-VM's | [lab-vms.md](lab-vms.md) | De VirtualBox-template (`prepare-template.sh`) en de klonen met snapshot `fresh` (`New-NexusLabVm.ps1`) |
| De runner | [runner.md](runner.md) | Prototype: de HTTP-service waarmee de knop "Nieuwe node" in het panel `Add-NexusNode` uitvoert (K22) |
| Geheimen uit de `.env` | [geheimen-uit-env.md](geheimen-uit-env.md) | De agent-geheimen lezen uit de `.env` van NexusInfra (lokaal of over ssh), de volgorde parameters → bewaard → `.env` (K23) |
| Host klaarzetten | [host-klaarzetten.md](host-klaarzetten.md) | Een vers geïnstalleerde Ubuntu klaarzetten met het wachtwoord: sleutel, sudo-regel met `visudo`, `SSH_ASKPASS` (K24) |
| Token per node | [agent-token.md](agent-token.md) | Elke agent een eigen token in plaats van het gedeelde `INTERNAL_API_TOKEN` (stap AgentToken, `Agent.PerNodeToken`) |
| Beveiligde verbinding | [beveiligde-verbinding.md](beveiligde-verbinding.md) | De agent alleen op `127.0.0.1`, Caddy ervoor met een allowlist (stap AgentProxy, `Agent.Proxy`), terugdraaien en uitzetten (K33); deel 2: TLS met een eigen CA, een certificaat per node en `NODE_EXTRA_CA_CERTS` (K34, K43, K44); een eigen broker-gebruiker per node met `rabbitmqctl` over ssh (stap BrokerUser, `Broker.PerNodeUser`, K45, K46), met alleen zijn eigen queue en adressen (K51); deel 4: TLS naar de broker (`Broker.Tls`, K53); deel 5: alles vanzelf aan (stap AgentAuthority, K54) |
| Overal bereikbaar | [bereikbaarheid.md](bereikbaarheid.md) | Een jump host voor machines met alleen een privé-adres (`ProxyCommand`, `HostKeyAlias`), en NexusFleet op de NexusInfra-server zelf: geen broker op localhost, de `.env` met `sudo -n cat` (K25) |
| Back-ups | [backups.md](backups.md) | `Get-NexusBackup`, `Backup-NexusFleet`, `Test-`/`Set-NexusBackupRetention`: NexusInfra maakt en verwijdert, NexusFleet start en zet het beleid (K30–K32) |
| Portainer-lab | [portainer-lab.md](portainer-lab.md) | De tweede connector tegen een echte Portainer: het lab, de test, wachten op een agent die nog start, het adres uit `agentUrl` (K38), rollend upgraden zonder onderhoudsmodus (K39), een zelfondertekend certificaat (K40) |
