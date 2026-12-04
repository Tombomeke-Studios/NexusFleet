# The NexusInfra connector (K15, docs/connectors.md): the platform NexusFleet was built for. Its installation steps are
# the other files in this folder (Register-NexusStep -Connector 'NexusInfra'); the config sections below hold its values.
Register-NexusConnector -Name 'NexusInfra' -Description 'NexusInfra: self-hosted server panel with node agents' `
    -ConfigSection 'Api', 'Agent', 'Broker', 'Health', 'Servers'
