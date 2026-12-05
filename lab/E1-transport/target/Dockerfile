# A stand-in for a fresh Ubuntu VM, for experiment E1: an OpenSSH server and a user "fleet" that logs in
# with an SSH key only and may use sudo without a password (the target-host requirement of NexusFleet).
# Build with WITH_PWSH=true to also install PowerShell and the sshd subsystem PowerShell remoting needs.
FROM ubuntu:24.04@sha256:fe81560990fae86dc4743202b2cb4d3df98d0bcf949173cecef15ce1127ef852

ARG PUBKEY
ARG WITH_PWSH=false

RUN apt-get update \
    && apt-get install -y --no-install-recommends openssh-server sudo ca-certificates curl \
    && rm -rf /var/lib/apt/lists/* \
    && mkdir -p /run/sshd

# Key-only user with passwordless sudo. Password '*' = no password login, but not a locked account.
RUN useradd --create-home --shell /bin/bash fleet \
    && usermod --password '*' fleet \
    && echo 'fleet ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/fleet \
    && chmod 440 /etc/sudoers.d/fleet \
    && mkdir -p /home/fleet/.ssh \
    && echo "$PUBKEY" > /home/fleet/.ssh/authorized_keys \
    && chown -R fleet:fleet /home/fleet/.ssh \
    && chmod 700 /home/fleet/.ssh \
    && chmod 600 /home/fleet/.ssh/authorized_keys \
    && sed -i 's/^#\?PasswordAuthentication .*/PasswordAuthentication no/' /etc/ssh/sshd_config

# Only for PowerShell remoting over SSH: install pwsh and register it as an sshd subsystem.
RUN if [ "$WITH_PWSH" = "true" ]; then \
        curl -fsSL -o /tmp/ms.deb https://packages.microsoft.com/config/ubuntu/24.04/packages-microsoft-prod.deb \
        && dpkg -i /tmp/ms.deb && rm /tmp/ms.deb \
        && apt-get update && apt-get install -y --no-install-recommends powershell \
        && rm -rf /var/lib/apt/lists/* \
        && echo 'Subsystem powershell /usr/bin/pwsh -sshs -NoLogo' >> /etc/ssh/sshd_config; \
    fi

# A freshly installed Ubuntu (K24): user "fresh" logs in with a password and may use sudo only with that password
# (group sudo). Only for the integration test of Invoke-NexusHostBootstrap; the password is a lab value, not a secret.
# Last in sshd_config, because a Match block runs to the end of the file.
RUN useradd --create-home --shell /bin/bash --groups sudo fresh \
    && echo 'fresh:fresh-lab-password' | chpasswd \
    && printf 'Match User fresh\n    PasswordAuthentication yes\n' >> /etc/ssh/sshd_config

EXPOSE 22
CMD ["/usr/sbin/sshd", "-D", "-e"]
