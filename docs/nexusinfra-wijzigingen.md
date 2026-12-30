# NexusInfra — wijzigingen voor NexusFleet

NexusInfra ([Tombomeke-Studios/NexusInfra](https://github.com/Tombomeke-Studios/NexusInfra)) is een apart
project en wordt **niet** beoordeeld. Soms heeft NexusFleet een kleine aanpassing in NexusInfra nodig. Die
gebeurt in de NexusInfra-repository zelf, nooit vanuit deze repository, in aparte commits met het voorvoegsel
`fleet-support:`.

**Peilpunt:** de stand van NexusInfra bij de start van dit project is de git-tag `nexusfleet-baseline`
(versie 0.4.0). Alles wat sindsdien veranderde, toon je in de NexusInfra-repository met:

```powershell
git diff nexusfleet-baseline..HEAD
```

Elke wijziging krijgt hieronder één regel. Deze lijst maakt de scheiding tussen de twee projecten zichtbaar.

| Datum | Commit (NexusInfra) | Wat | Waarom NexusFleet dit nodig heeft |
|---|---|---|---|
| 2026-11-04 | `2c03a16` (NexusInfra #411) | `DELETE /nodes/:id` voor een node die niet bestaat antwoordt `404` in plaats van `500` | De rollback van `RegisterNode`, en later `Remove-NexusNode`, moeten "die node is er al niet meer" kunnen herkennen. Een `500` lijkt op een echte fout |
| 2026-11-04 | `b1f74e0` (NexusInfra #409) | De broker (RabbitMQ, 5672) is in beide bundels te publiceren met `BROKER_BIND` / `BROKER_PORT`; standaard alleen op `127.0.0.1` | Een agent op een andere machine moet de broker bereiken. Zonder dit moest je het compose-bestand zelf aanpassen voor elke VM-test |
| 2026-11-04 | `33c3e5f` (NexusInfra #410) | De installers maken een eigen broker-gebruiker met een willekeurig wachtwoord in plaats van `guest/guest` | RabbitMQ laat `guest` alleen toe vanaf de eigen machine, dus een agent op een VM werd altijd geweigerd |
| 2026-11-04 | `95e421a` (NexusInfra #414) | De installers vragen op welk adres de broker gepubliceerd wordt, en schrijven dat als `BROKER_BIND` | Zonder die vraag was een control plane voor agents op andere machines pas klaar na het met de hand aanpassen van `.env` |
| 2026-11-05 | `df55d7f` (NexusInfra #417) | undici als afhankelijkheid van de orchestrator | Nodig om de bestaande agent-aanroepen over een andere verbinding (de link) te sturen |
| 2026-11-05 | `e6a860d` (NexusInfra #417) | Het berichtformaat van de agent link en het multiplexen van streams (gedeelde code) | De basis van `reach: outbound`: één verbinding van de node draagt elke aanroep van NexusInfra naar de agent (K11, `docs/agent-link.md`) |
| 2026-11-05 | `acb1ce7` (NexusInfra #417) | Een heartbeat kan `connection: outbound` melden | De control plane moet weten dat zo'n node geen eigen adres heeft |
| 2026-11-05 | `c612c52` (NexusInfra #417) | De agent opent zelf de link (`AGENT_LINK_URL`, `AGENT_LINK_TOKEN`, `AGENT_LINK_ALLOW_INSECURE`) | `AgentContainer` start een outbound agent zonder open poort; die moet zelf naar buiten bellen |
| 2026-11-05 | `a9aa77b` (NexusInfra #417) | De database bewaart per node hoe hij bereikt wordt en de hash van zijn link-token | Een eigen token per node, waarvan alleen de hash bewaard wordt |
| 2026-11-05 | `c61b029` (NexusInfra #417) | Agent-aanroepen gaan over de link van de node | Zonder dit wordt een node achter NAT *healthy* maar kan NexusInfra hem niet besturen; `AgentReachable` (`GET /nodes/:id/disk`) bewijst dat het werkt |
| 2026-11-05 | `3ef519e` (NexusInfra #417) | `POST /nodes` aanvaardt `connection: outbound`; `POST /nodes/:id/link-token` maakt het token | `RegisterNode` registreert een outbound host, `AgentContainer` vraagt zijn token |
| 2026-11-05 | `962ce4e` (NexusInfra #417) | De orchestrator aanvaardt links (token per node) en de console werkt erover | Alleen de juiste node mag zijn link openen; de console moet ook op een outbound node werken |
| 2026-11-05 | `15484b1` (NexusInfra #417) | `GET /config` meldt `features: ["agent-link"]` | `Connect-NexusInfra` en de preflight (`AgentLink`) zien zo of de control plane de link kent |
| 2026-11-05 | `e05eece` (NexusInfra #417) | De gateway stuurt `/agent-link` door naar de orchestrator | De agent belt hetzelfde publieke adres (en met TLS poort 443) als het panel |
| 2026-11-05 | `55ba60b` (NexusInfra #417) | Een geweigerde link wordt één keer gelogd, niet twee keer | Duidelijkere logs van de agent bij een fout token |
| 2026-11-05 | `c383ca8` (NexusInfra #417) | Documentatie van de agent link | De installatie zonder NexusFleet moet ook beschreven zijn |
| 2026-11-05 | `ef551a9` (NexusInfra #417) | De codekaart en TODO van NexusInfra bijgewerkt | Onderhoud van de NexusInfra-repo zelf |
| 2026-11-05 | `657a643` (NexusInfra #419) | undici vastgezet op 6.x, dat op Node 18 draait | De orchestrator-image van #417 startte niet (`File is not defined`); gevonden door de integratietest van NexusFleet tegen NexusInfra dev |
| 2026-11-05 | `c284e3d` (NexusInfra #419) | De CI van NexusInfra bouwt en start elke service-image | Zo valt een image dat niet start op in NexusInfra zelf, en niet pas in de NexusFleet-lab |
| 2026-12-05 | `5108adf` (NexusInfra #523, gemerged op 2026-12-09) | Een client voor de NexusFleet-runner in de orchestrator | De knop "Nieuwe node" draait `Add-NexusNode` via de runner (K22, prototype) |
| 2026-12-05 | `85a8c97` (NexusInfra #523, gemerged op 2026-12-09) | De routes `/nodes/install` (sleutel, job starten, job volgen) met een API-token van 20 minuten per job, daarna ingetrokken | De knop "Nieuwe node" draait `Add-NexusNode` via de runner (K22, prototype) |
| 2026-12-05 | `d5cb5b3` (NexusInfra #523, gemerged op 2026-12-09) | De service `nexusfleet-runner` in het compose-profiel `fleet`, en `FLEET_RUNNER_URL` voor de orchestrator | De knop "Nieuwe node" draait `Add-NexusNode` via de runner (K22, prototype) |
| 2026-12-05 | `0618739` (NexusInfra #523, gemerged op 2026-12-09) | Het formulier "New node" installeert de machine via NexusFleet als de feature `fleet-install` aan staat | De knop "Nieuwe node" draait `Add-NexusNode` via de runner (K22, prototype) |
| 2026-12-05 | `0430fd8` (NexusInfra #523, gemerged op 2026-12-09) | Documentatie: een node installeren vanuit het panel met NexusFleet | De knop "Nieuwe node" draait `Add-NexusNode` via de runner (K22, prototype) |
| 2026-12-05 | `444cbcc` (NexusInfra #523, gemerged op 2026-12-09) | Het formulier volgt een installatie stap voor stap (de stap van nu, de verstreken tijd, de `Fix:` apart) en pakt een lopende installatie weer op na verbergen of herladen | De knop "Nieuwe node" draait `Add-NexusNode` via de runner (K22, prototype) |
| 2026-12-06 | `06c0242` (NexusInfra #523, gemerged op 2026-12-09) | `POST /nodes/install` neemt het wachtwoord (en eventueel het sudo-wachtwoord) van een vers geïnstalleerde machine aan en geeft het alleen aan de runner door | Een verse Ubuntu meteen toevoegen vanuit het panel: NexusFleet zet de machine klaar met dat wachtwoord (K24, #221) |
| 2026-12-06 | `2757ccb` (NexusInfra #523, gemerged op 2026-12-09) | Het formulier "New node" kiest hoe de installer binnenkomt: de sleutel plakken, of het wachtwoord van de gebruiker van een verse machine | Een verse Ubuntu meteen toevoegen vanuit het panel (K24, #221) |
| 2026-12-09 | `43b8609` (NexusInfra #523, gemerged op 2026-12-09) | De routes `/nodes/install` vragen de platformrechten `nodes.manage` (dev verving `requirePlatformAdmin` door een rollentabel) | Na het samenvoegen met dev bestond de oude bewaker niet meer; een node installeren maakt een node, dus hetzelfde recht als `POST /nodes` (K22) |
| 2026-12-10 | `c7e9491` (NexusInfra #578) | `GET /config` geeft het publieke adres van het panel (`panelUrl`, uit `PANEL_URL`) | NexusFleet op de NexusInfra-server verbindt op localhost; met dit adres vertelt het de nodes waar de broker en de agent link zijn, in plaats van "localhost" (K25) |
| 2026-12-14 | `2fc4f02` (NexusInfra #584) | De bundles geven `NODE_EXTRA_CA_CERTS` door aan de orchestrator en koppelen een map `certs/` alleen-lezen op `/certs` (andere map met `EXTRA_CA_CERTS_DIR`); zonder instelling verandert er niets | De orchestrator moet de eigen CA van NexusFleet vertrouwen om de agent via de proxy over `https://` te bereiken, zonder override-bestand (K34) |
| 2026-12-16 | `8b9e4f6` (NexusInfra #602) | Een eigen agent-token per node: `POST /nodes/:id/agent-token` (eenmalig `nxa_…`, opnieuw = vervangen), `DELETE` zet de node terug op het gedeelde token, `agentToken` in `GET /nodes`, en de agent aanvaardt met `AGENT_TOKEN` alleen dat token | Wie één node overneemt, heeft niet langer het token van alle agents (K35, het gedeelde `INTERNAL_API_TOKEN`). NexusFleet gebruikt het nog niet |
| 2026-12-17 | `a8fd697` (NexusInfra #605) | Documentatie: wat een agent van de broker nodig heeft (wachtrijen, exchanges, routing keys, de rechten per node) | De feiten waarop NexusFleet steunt om met `rabbitmqctl` een eigen broker-gebruiker per node te maken (K35, optie A) |
| 2026-12-30 | `b05ab9a` (NexusInfra #606) | Een agent werkt ook zonder rechten om de gedeelde exchanges te maken: weigert de broker dat, dan kijkt hij alleen of ze bestaan | Een overgenomen node kon `finvault.events` verwijderen en zo alle nodes stilleggen (NexusInfra #603, K51) |
| 2026-12-30 | `998c81a` (NexusInfra #607) | Opdrachten en meldingen dragen de naam van de node in hun routing key (`infra.server.start.<node>`), elke agent heeft een eigen queue `nexusinfra.node-commands.<node>`, en `GET /config` noemt `node-routing`. Oudere agents blijven werken | Een node zag de opdrachten voor alle nodes en kon in hun naam berichten sturen (NexusInfra #604). Nu kan NexusFleet de rechten per node begrenzen (K51) |
| 2026-12-30 | `b985c44` (NexusInfra #609) | Een CA per node: `PUT /nodes/:id/agent-ca` (en `DELETE`), `agentCa` in `GET /nodes`, en `agent-ca` in `GET /config`. NexusInfra aanvaardt voor die node dan alleen een certificaat van die CA | TLS naar de agent kan nu vanzelf aan, zonder bestand op de server en zonder herstart (K54). Goedgekeurd door Tom op 2026-12-30 |
