# src/connectors — one folder per platform

NexusFleet's engine does not depend on the platform; everything that does lives here (K15,
[docs/connectors.md](../../docs/connectors.md)). Each folder registers one connector (`Connector.ps1` calls
`Register-NexusConnector`) and holds that platform's installation steps (`Register-NexusStep -Connector`). The config
key `Platform` chooses the connector of a run. The loader reads every `*.ps1` in these folders.

| Folder | Platform |
|---|---|
| [`NexusInfra/`](NexusInfra/README.md) | NexusInfra: node record, node agent, heartbeats, the agent link |
| [`Portainer/`](Portainer/README.md) | Portainer CE 2.x: the Portainer agent, an agent environment, its status (K27) |
