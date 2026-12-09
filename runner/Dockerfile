# The NexusFleet runner (docs/panel-integration.md): PowerShell 7, the ssh client, the module, and the runner script.
# Build from the repository root:  docker build -f runner/Dockerfile -t nexusfleet-runner .
FROM ubuntu:24.04@sha256:fe81560990fae86dc4743202b2cb4d3df98d0bcf949173cecef15ce1127ef852

# PowerShell from Microsoft's own package repository (signed), and the ssh client NexusFleet drives.
RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates curl openssh-client \
    && curl -fsSL https://packages.microsoft.com/config/ubuntu/24.04/packages-microsoft-prod.deb -o /tmp/microsoft.deb \
    && dpkg -i /tmp/microsoft.deb \
    && rm /tmp/microsoft.deb \
    && apt-get update \
    && apt-get install -y --no-install-recommends powershell \
    && rm -rf /var/lib/apt/lists/* \
    && pwsh -NoProfile -Command 'if ($PSVersionTable.PSVersion -lt [version]"7.6") { throw "NexusFleet needs PowerShell 7.6+" }'

# Only the module's own files, the way tools/Build-NexusModule.ps1 ships them.
COPY NexusFleet.psd1 NexusFleet.psm1 NexusFleet.format.ps1xml /opt/nexusfleet/
COPY src /opt/nexusfleet/src
COPY config/nexusinfra.psd1 /opt/nexusfleet/config/nexusinfra.psd1
COPY en-US /opt/nexusfleet/en-US
COPY runner/Start-NexusFleetRunner.ps1 runner/NexusFleetRunner.ps1 /opt/nexusfleet-runner/

# Not root: the runner only needs its volume and the network.
RUN useradd --create-home --uid 10001 runner && mkdir /data && chown runner:runner /data
USER runner
VOLUME /data
EXPOSE 9500
ENTRYPOINT ["pwsh", "-NoLogo", "-NoProfile", "-File", "/opt/nexusfleet-runner/Start-NexusFleetRunner.ps1"]
