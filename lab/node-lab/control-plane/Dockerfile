# The control plane's machine as NexusFleet reaches it over ssh, for a broker user per node (K45): an OpenSSH server, a
# user "fleet" that logs in with the lab key and may use sudo without a password, and the Docker client. The lab's
# Docker socket is mounted in (docker-compose.yml), so "sudo -n docker exec <broker> rabbitmqctl ..." here reaches the
# lab's broker container, as it would on a NexusInfra server. "fleet" is not in the group docker: the path NexusFleet
# takes is the sudo -n fallback. Only in the lab: a socket mounted into a container is root on the machine.
FROM ubuntu:24.04@sha256:fe81560990fae86dc4743202b2cb4d3df98d0bcf949173cecef15ce1127ef852

ARG PUBKEY

RUN apt-get update \
    && apt-get install -y --no-install-recommends openssh-server sudo ca-certificates docker.io docker-compose-v2 \
    && rm -rf /var/lib/apt/lists/* \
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

EXPOSE 22
CMD ["/usr/sbin/sshd", "-D", "-e"]
