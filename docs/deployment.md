# Where NexusFleet runs, and how it reaches your machines

NexusFleet runs in one of two places: **your own computer** (a Windows PC with PowerShell 7, or Linux or macOS), or
**the server NexusInfra runs on**. Your machines can be on the same network as you, in another datacenter, or in a
cloud such as Azure. Every combination works without a VPN. This page says what each combination needs.

## The three connections

A node needs three connections. Each has its own direction, and only the first one involves NexusFleet:

| # | From → to | What | Port |
|---|---|---|---|
| 1 | NexusFleet → the machine | SSH, to install and to check the machine | 22 (or the machine's SSH port) |
| 2 | The machine → the control plane | The agent's heartbeats to the broker; with `reach: outbound` also the agent link | 5672 (broker), 443 or 9400 (link) |
| 3 | The control plane → the machine | The orchestrator calls the agent, **only with `reach: direct`** | 9101 (the agent proxy; 9100 stays closed) |

- Connection 1 goes either straight to the machine, or **through a jump host** when the machine only has a private
  address (below).
- Connection 2 always starts at the machine, so it passes NAT and home routers. The control plane must publish its
  broker on an address the machines reach (`BROKER_BIND` in NexusInfra's `.env`); `Test-NexusHost` checks this from
  every machine.
- Connection 3 is the one that does not work across networks. Use `reach: outbound` for a machine the control plane
  cannot call: its agent connects to the control plane itself and needs no open port ([agent-link.md](agent-link.md)).

## Where NexusFleet runs

### On your own computer

The usual way: a Windows PC with PowerShell 7 in Windows Terminal, or a Linux or macOS machine.

- Your SSH keys stay on that computer (`~/.ssh`, or `C:\Users\<you>\.ssh`), and so does the inventory
  ([your user folder](configuration.md#your-user-folder)).
- Connect with the panel's public address: `Connect-NexusInfra -BaseUrl https://panel.example.com`.
- The agent's values come from NexusInfra's `.env` over SSH (`ControlPlane.Host`), or from `Set-NexusAgentSecret`.

### On the NexusInfra server

Handy when that server sits in the same network as the machines (the same datacenter, the same Azure network): then
it reaches their private addresses without a jump host.

1. Install PowerShell 7.6 on the server ([Microsoft's instructions for Ubuntu](https://learn.microsoft.com/powershell/scripting/install/install-ubuntu)),
   and unzip NexusFleet there or clone the repository.
2. Connect. NexusFleet tells every node where the broker and the agent link are, and takes that address from the
   panel: it must be one the nodes reach, never `localhost` ("this machine" on every computer). Two ways:

   - **`PANEL_URL` set in NexusInfra's `.env`** (the panel's public address, e.g. `https://panel.example.com`;
     NexusInfra after #577): connect on `localhost`, and NexusInfra tells NexusFleet the public address itself.

     ```powershell
     Connect-NexusInfra -BaseUrl http://localhost:9400
     ```

   - Or connect with the public address directly: `Connect-NexusInfra -BaseUrl https://panel.example.com`.

   With neither, NexusFleet refuses before it touches a machine (`Test-NexusHost` fails the Broker check,
   `Install-NexusNode` stops with `NexusFleet.BrokerUrlInvalid` or `NexusFleet.AgentLinkLoopback`), and says what to
   set. You can also set the addresses the nodes use yourself, in `config.psd1` in your user folder
   (`~/.config/nexusfleet` on Linux):

   ```powershell
   @{
       Broker = @{ Host = 'panel.example.com' }
       Agent  = @{ Link = @{ Url = 'wss://panel.example.com/agent-link' } }
   }
   ```

3. Point NexusFleet at the `.env` on this server: the guided setup asks for it (answer `here`), or set
   `ControlPlane.EnvFile`. NexusInfra's installer lets only root read that file; NexusFleet then reads it with
   `sudo -n cat`, so run it as a user that may use `sudo` without a password.
4. Put the SSH key for the machines in `~/.ssh` of your user on this server (mode 600). The key never goes to the
   machines themselves: only its public half does.

The panel's own **New node** button is this setup run by the panel itself: NexusFleet in a container next to the
orchestrator, with a key of its own ([panel-integration.md](panel-integration.md)).

## Where the machines are

| The machine is | `address` in the inventory | SSH (connection 1) | `reach` |
|---|---|---|---|
| On the same network as NexusFleet | its LAN address, e.g. `192.168.0.50` | straight | `direct` when the control plane is on that network too, else `outbound` |
| In another datacenter, with a public address | its public address | straight; allow port 22 from your address only | `outbound` (no inbound port needed) |
| In another datacenter, private addresses only | its private address, as the jump host sees it | through a `jumpHost` | `outbound` |
| In Azure, with a public IP | the public IP | straight; allow port 22 from your address only | `outbound` |
| In Azure, without a public IP | its private IP, e.g. `10.1.0.4` | through a `jumpHost` (a small VM in the same network), or run NexusFleet on a server in that network | `outbound` |

The broker (connection 2) must be reachable from all of them: publish it on the control plane's public address, and
open port 5672 in its firewall (ideally only for the addresses of your machines).

## Azure: what most setups do

Microsoft's own guidance is to not leave SSH open to the whole internet: allow it only from known addresses (a
network security group rule), or give the VMs no public IP at all and reach them through a bastion
([Plan for virtual machine remote access](https://learn.microsoft.com/azure/cloud-adoption-framework/ready/azure-best-practices/plan-for-virtual-machine-remote-access)).
In practice:

- **One key for all your VMs.** When you create a VM, choose *SSH public key* → *Use existing public key* and paste
  your own (`~/.ssh/id_ed25519.pub`; make one with `ssh-keygen -t ed25519` if you have none). ssh finds that key by
  itself, so you need no `-KeyFile` at all. If you let Azure generate a key pair instead, you get a `.pem` file per
  key: keep it on the computer that runs NexusFleet and give it as `keyFile` (or `-KeyFile`) once; NexusFleet records
  it with the host.
- **SSH from your address only.** In the VM's network security group, limit the SSH rule's source to your own public
  IP (or to the NexusInfra server's IP, when NexusFleet runs there).
- **No public IP:** reach the VMs through one small Linux VM with SSH open to your address only, as a `jumpHost`.
  Azure Bastion, Microsoft's managed service, is not an SSH server you can jump through with plain ssh; use a jump VM,
  or run NexusFleet on a server inside the same Azure network.
- **`reach: outbound`**, so the VMs need no inbound port for the agent.

## A jump host

A jump host (bastion) is one machine with SSH open that passes your SSH connection on to machines that only have a
private address. You log in on the jump host with your key; NexusFleet asks it to forward one connection to the real
machine, and the login to that machine still goes end to end, with its own key check. The jump host never sees a
password or a secret, and needs nothing installed: any Linux machine with sshd works (port forwarding is on by
default, `AllowTcpForwarding yes`). Its user needs no `sudo`.

In the inventory, per host or once for all in `defaults`:

```json
{
  "defaults": { "user": "azureuser", "keyFile": "~/.ssh/id_ed25519", "jumpHost": "azureuser@bastion.example.com", "reach": "outbound" },
  "hosts": [
    { "address": "10.1.0.4" },
    { "address": "10.1.0.5" },
    { "address": "20.31.4.5", "jumpHost": "" }
  ]
}
```

- `jumpHost` is `[user@]host[:port]`; the user defaults to the host's own user, the port to 22. An IPv6 address goes
  in brackets: `ops@[2001:db8::1]:22`.
- `jumpKeyFile` is the key for the jump host when it is not the host's `keyFile`.
- `"jumpHost": ""` on a host turns a default jump host off for that host (`20.31.4.5` above is reached straight).
- `address` is the private address **as the jump host reaches it**.

Or without a file:

```powershell
Add-NexusNode -Address 10.1.0.4, 10.1.0.5 -User azureuser -JumpHost bastion.example.com -Reach outbound
```

Every command that talks to the host goes through the jump host: `Test-NexusHost`, `Install-NexusNode`,
`Get-NexusFleetStatus`, `Sync-NexusFleet`, `Remove-NexusNode`, `Update-NexusNode`, and preparing a freshly installed
machine. `Add-NexusNode` records the jump host in your inventory, so the next command uses it without you naming it.

Two private networks may both use `10.0.0.4`. NexusFleet keeps the SSH host key of a host behind a jump host under
`<address>:<port>@<jump host>:<port>` in `known_hosts`, so the two never get mixed up, and two such hosts may be in
one inventory as long as they have different names.

## No VPN

None of this needs a VPN, and NexusFleet does not set one up. The machines reach the control plane on its public
address (connection 2), the control plane reaches them only when they let it (`reach: direct`) or not at all
(`reach: outbound`), and NexusFleet reaches them over SSH, straight or through one jump host.
