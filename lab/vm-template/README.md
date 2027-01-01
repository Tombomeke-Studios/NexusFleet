# lab/vm-template — lab VMs in VirtualBox

Real VMs for the demo, next to the Docker [node lab](../node-lab/README.md): one Ubuntu Server template, and linked
clones of it. Not part of the module; the scripts are linted. What a VM must offer NexusFleet is in
[demo/README.md](../demo/README.md#2-each-vm).

| File | What |
|---|---|
| `prepare-template.sh` | Run once, as root, on a fresh Ubuntu Server VM: updates, user `fleet` (SSH key only, sudo without a password), no password or root login over SSH, DHCP on every `en*` card (not tied to the template's MAC address), a first-boot service that gives every clone its own SSH host keys and a hostname `node-<4 characters of the machine-id>`, the IP on the console's login screen, clean-up, power off |
| `New-NexusLabVm.ps1` | On the Windows host: linked clones of the template's snapshot, memory per VM, start, find each IP through its MAC address, and a snapshot `fresh` once ssh answers |

## Steps

1. Create a VM with Ubuntu Server 24.04 (minimal install, OpenSSH server on). Network: **Bridged**, so the control
   plane and your machine reach it directly. On a Windows host with Hyper-V on (Docker Desktop), give each VM
   **1 vCPU**: VirtualBox on top of Hyper-V gives soft lockups with more.
2. Copy your lab key's public half to the VM and run, on the VM:

   ```bash
   sudo bash prepare-template.sh ~/nexusfleet_lab.pub
   ```

   The VM powers off. Name it `nexus-template` and take a snapshot `basis`. Do not start it again.
3. On Windows, in PowerShell 7:

   ```powershell
   ./lab/vm-template/New-NexusLabVm.ps1 -Count 3 -Subnet 192.168.0
   ```

   It returns each VM with its IP. Restore the snapshot `fresh` before every demo run,
   and set the clock right after it: `sudo systemctl restart chrony` on the VM ([why](../demo/README.md)).
4. Add them as nodes, for example with `Start-NexusFleetSetup`, or `Add-NexusNode -Address <ip> -User fleet -KeyFile
   ~/.ssh/nexusfleet_lab`. For the third MVP criterion, add an address where nothing listens (`node-broken`): its
   preflight fails while the others continue.

## Why these choices

- **The hostname comes from the machine-id**, which systemd creates at a clone's first boot before any service runs. An
  earlier version read the MAC address and ran before the network card existed.
- **DHCP on every `en*` card**: the installer's netplan matched the template's MAC address, so a clone got no IP.
- **`\4{enp0s3}` on the login screen**: `\4` alone shows the hostname's (loopback) address. `enp0s3` is VirtualBox's
  first card; change it for another hypervisor.
- **No Docker or PowerShell in the template**: `Install-NexusNode` installs Docker itself, and NexusFleet only needs ssh.
