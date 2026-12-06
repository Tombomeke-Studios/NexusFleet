# A stand-in for a fresh Ubuntu VM that becomes a NexusInfra node: an OpenSSH server and a user "fleet" that logs in
# with an SSH key only and may use sudo without a password. No Docker: Install-NexusNode installs it (Docker step).
# The container runs privileged (see docker-compose.yml) so the Docker daemon installed later can run inside it.
FROM ubuntu:24.04@sha256:fe81560990fae86dc4743202b2cb4d3df98d0bcf949173cecef15ce1127ef852

ARG PUBKEY

RUN apt-get update \
    && apt-get install -y --no-install-recommends openssh-server sudo ca-certificates iptables \
    && mkdir -p /run/sshd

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

# The lab registry speaks plain HTTP (Start-NodeLab.ps1 -BuildFrom). The Docker that Install-NexusNode installs
# later reads this file, so it may pull the agent image from there. Only in the lab host image, never on a real host.
RUN mkdir -p /etc/docker \
    && echo '{ "insecure-registries": ["172.29.50.30:5000"] }' > /etc/docker/daemon.json

# A freshly installed Ubuntu (K24), only for the panel test (Start-NodeLab.ps1 -WithRunner): user "fresh" logs in with
# a password and may use sudo only with that password (group sudo), like the user Ubuntu's installer makes. Without
# FRESH_PASSWORD the user is not made. Last in sshd_config, because a Match block runs to the end of the file.
ARG FRESH_PASSWORD
RUN if [ -n "$FRESH_PASSWORD" ]; then \
        useradd --create-home --shell /bin/bash --groups sudo fresh \
        && echo "fresh:$FRESH_PASSWORD" | chpasswd \
        && printf 'Match User fresh\n    PasswordAuthentication yes\n' >> /etc/ssh/sshd_config; \
    fi

EXPOSE 22
CMD ["/usr/sbin/sshd", "-D", "-e"]
