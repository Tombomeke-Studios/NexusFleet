# Snap ik het? De kernvragen op één plaats

> Uitleg gegenereerd met Claude Code als studiemateriaal. Niet mijn leerlogboek.

_Stand: 31 december 2026._

Dit is de startplek om jezelf te testen. Elk uitlegbestand heeft zijn eigen controlevragen, samen meer dan 200. Begin met
de vragen hieronder: dat zijn de dingen die een docent het eerst vraagt.

**Zo gebruik je het:**

1. Beantwoord een vraag **hardop**, zonder te kijken. Kun je het in twee of drie zinnen, met een voorbeeld uit de code?
2. Ja: zet een kruisje (`[x]`). Nee: lees het bestand erachter, en probeer het de volgende dag opnieuw.
3. Lukt het dan nog niet, zeg dat dan aan Claude Code. Dan is de uitleg of de code niet eenvoudig genoeg.

Er staan met opzet geen antwoorden bij.

## 1. Het geheel

- [ ] Wat doet NexusFleet in twee zinnen, en welk probleem lost het op? → [projectvoorstel](../projectvoorstel.md)
- [ ] Wat is nieuw voor dit vak, en wat bestond al in NexusInfra? → [projectvoorstel](../projectvoorstel.md)
- [ ] Vertel wat er gebeurt vanaf `Install-NexusNode` tot de node *healthy* is. Noem elke stap. → [installatie](installatie.md)
- [ ] Waarom heeft `src/` aparte mappen voor `core`, `steps`, `transports`, `api` en `public`? → [module-opbouw](module-opbouw.md)
- [ ] Hoe bewijs je de drie "Klaar als"-criteria? → [ci-cd](ci-cd.md)

## 2. Stappen, tweede run en rollback

- [ ] Hoe weet NexusFleet bij een tweede run dat er niets meer moet gebeuren? → [stappen-en-rollback](stappen-en-rollback.md)
- [ ] Stap 3 van 4 faalt. Wat wordt teruggedraaid, in welke volgorde, en wat niet? → [stappen-en-rollback](stappen-en-rollback.md)
- [ ] Waarom krijgt elke nieuwe container een label met het nummer van de installatie? Wat ging er mis zonder? → [stappen-en-rollback](stappen-en-rollback.md)
- [ ] Hoe voeg je een nieuwe installatiestap toe, en welke bestanden raak je niet aan? → [stappen-en-rollback](stappen-en-rollback.md)

## 3. Parallel werken

- [ ] Wat is een runspace, en waarom ziet de code daarin je variabelen en functies niet vanzelf? → [parallel-uitvoering](parallel-uitvoering.md)
- [ ] Waarom `ForEach-Object -Parallel` en niet `Start-Job`? Welke cijfers heb je? → [parallel-uitvoering](parallel-uitvoering.md)
- [ ] Hoe zorgt de code ervoor dat één kapotte host de andere niet stopt? → [gedeelde-hulpfuncties](gedeelde-hulpfuncties.md)
- [ ] Noem een fout die alleen opduikt als twee hosts tegelijk werken. Hoe werd ze gevonden? → [beveiligde-verbinding](beveiligde-verbinding.md)
- [ ] Waarom loopt `Update-NexusNode` juist niet parallel? → [rolling-onderhoud](rolling-onderhoud.md)

## 4. Verbinden en geheimen

- [ ] Hoe komt een geheim op de server zonder ooit op een commandoregel te staan? → [ssh-transport](ssh-transport.md)
- [ ] Waar bewaart NexusFleet je token op Windows, en waarom kan een ander account het niet lezen? → [config-en-geheimen](config-en-geheimen.md)
- [ ] Hoe blijft een geheim uit het logbestand, ook als het pas tijdens de run ontstaat? → [logging](logging.md)
- [ ] Waarom wordt een `GET` opnieuw geprobeerd en een `POST` meestal niet? → [api-client](api-client.md)
- [ ] Een node is *healthy*, maar NexusInfra kan er niets op starten. Hoe kan dat? → [installatie](installatie.md)

## 5. PowerShell zelf

- [ ] Wat doet `ShouldProcess`, en waarom wordt het vóór de parallelle lus gevraagd? → [installatie](installatie.md)
- [ ] Waarom verzamelt een cmdlet zijn hosts in `process` en werkt hij pas in `end`? → [preflight](preflight.md)
- [ ] Waarom geeft een cmdlet objecten terug en geen tekst? → [weergave](weergave.md)
- [ ] Wat is het verschil tussen `catch` en `finally` als iemand op Ctrl+C drukt? → [rolling-onderhoud](rolling-onderhoud.md)
- [ ] Waarom liet `-notmatch '^[a-z]+$'` de naam `Web1` door? → [inventaris](inventaris.md)

## 6. Testen en kwaliteit

- [ ] Wat is een mock, en wat kan een test met mocks nooit bewijzen? → [kwaliteitscontrole](kwaliteitscontrole.md)
- [ ] Welke soorten tests zijn er, en welke fout vond elke soort? → [kwaliteitscontrole](kwaliteitscontrole.md)
- [ ] Waarom draaien de scripts voor een host nu ook echt in bash, met een nagemaakte `docker`? → [kwaliteitscontrole](kwaliteitscontrole.md)
- [ ] Hoe test je code voor 100 servers zonder 100 servers? → [ci-cd](ci-cd.md)

## 7. De extra's

- [ ] Hoe vindt `Sync-NexusFleet` een verschil, en waar staat de gewenste staat? → [drift-detection](drift-detection.md)
- [ ] Wat is een connector, en wat moest erbij voor Portainer? → [connectoren](connectoren.md)
- [ ] Wie verwijdert oude backups, en waarom niet NexusFleet? → [backups](backups.md)
- [ ] Waarom helpt `ufw` niet tegen een open Docker-poort, en wat doet Caddy eraan? → [beveiligde-verbinding](beveiligde-verbinding.md)
- [ ] Hoe kan Caddy vanzelf aanstaan terwijl NexusFleet het adres van de server maar afleidt? → [beveiligde-verbinding](beveiligde-verbinding.md)
- [ ] Hoe weet een agent dat hij met de echte broker praat? → [beveiligde-verbinding](beveiligde-verbinding.md)
- [ ] Waarom kan het menu niets wat de cmdlets niet kunnen? → [tui](tui.md)

## 8. Doe het voor

Een docent kan ook vragen om iets te tonen of te veranderen. Probeer dit zelf, zonder hulp:

- [ ] Toon in het logbestand van één host waar de rollback begon.
- [ ] Laat een host falen en leg elk veld van het resultaat uit.
- [ ] Voeg aan `Test-NexusHost` een controle toe, met een test die eerst faalt.
- [ ] Geef `Get-NexusServer` een extra eigenschap en toon hem in de tabel.
- [ ] Zet een breakpoint in `Invoke-NexusStepSequence.ps1` en loop door één stap van een unittest.
- [ ] Verander een regel in een `Rollback` zodat er een test rood wordt, en leg uit waarom die test dat zag.

## 9. Hoe je met Claude Code werkte

Je docent vraagt dit zeker. Antwoord met je eigen voorbeelden; `git log`, de PR's en `docs/ontwerpkeuzes.md` helpen je zoeken.

- [ ] Wat deed jij, en wat deed Claude Code? Geef van elk drie voorbeelden.
- [ ] Welke keuze heb jij anders beslist dan Claude Code voorstelde, en waarom?
- [ ] Welke fout van Claude Code werd gevonden, en door wie of wat: jij, een test of de CI?
- [ ] Hoe weet je dat code klopt die je niet zelf getypt hebt?
- [ ] Wijst een docent een willekeurige functie aan, kun je die dan uitleggen? Probeer het met vijf bestanden uit `src/`.

## 10. Per onderwerp

Klaar met de kernvragen? Dan heeft elk bestand onderaan zijn eigen controlevragen. Zet een kruisje als je ze allemaal kunt.

| Eerst | Daarna | De extra's | Rond de code |
|---|---|---|---|
| [ ] [module-opbouw](module-opbouw.md) | [ ] [ssh-transport](ssh-transport.md) | [ ] [bulkacties-en-uitschrijven](bulkacties-en-uitschrijven.md) | [ ] [kwaliteitscontrole](kwaliteitscontrole.md) |
| [ ] [stappen-en-rollback](stappen-en-rollback.md) | [ ] [api-client](api-client.md) | [ ] [drift-detection](drift-detection.md) | [ ] [ci-cd](ci-cd.md) |
| [ ] [installatie](installatie.md) | [ ] [parallel-uitvoering](parallel-uitvoering.md) | [ ] [rolling-onderhoud](rolling-onderhoud.md) | [ ] [ci-kwaliteitspoorten](ci-kwaliteitspoorten.md) |
| [ ] [preflight](preflight.md) | [ ] [gedeelde-hulpfuncties](gedeelde-hulpfuncties.md) | [ ] [connectoren](connectoren.md) | [ ] [ci-beveiliging](ci-beveiliging.md) |
| [ ] [inventaris](inventaris.md) | [ ] [logging](logging.md) | [ ] [portainer-lab](portainer-lab.md) | [ ] [repository-instellingen](repository-instellingen.md) |
| [ ] [verbinden](verbinden.md) | [ ] [configuratie](configuratie.md) | [ ] [beveiligde-verbinding](beveiligde-verbinding.md) | [ ] [experimenten-in-gewone-taal](experimenten-in-gewone-taal.md) |
| [ ] [status](status.md) | [ ] [config-en-geheimen](config-en-geheimen.md) | [ ] [backups](backups.md) | [ ] [lab-vms](lab-vms.md) |
| [ ] [weergave](weergave.md) | [ ] [geheimen-uit-env](geheimen-uit-env.md) | [ ] [tui](tui.md) | [ ] [runner](runner.md) |
| [ ] [eenvoudig-pad](eenvoudig-pad.md) | [ ] [bereikbaarheid](bereikbaarheid.md) | [ ] [host-klaarzetten](host-klaarzetten.md) | |
| [ ] [begeleide-setup](begeleide-setup.md) | [ ] [agent-link](agent-link.md) | [ ] [agent-token](agent-token.md) | |
