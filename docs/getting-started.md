# Getting started: your first node on an Azure VM

One path, start to finish: you rent a Linux VM in Azure and add it to your NexusInfra panel as a node. You type two
commands; the guided setup asks for everything else. You do not write a file, assemble a URL or set up a vault.

Other ways (an inventory file, many hosts, scripts): the [user guide](user-guide.md).

## 1. What you need first

- **A NexusInfra panel** that you administer (v0.4.0 or later; v0.4.1 or later lets the VM connect out, step 2), with
  its address, e.g. `https://panel.example.com`.
- **An API token** from that panel, made by a platform administrator, with the scopes `write` and `admin`.
- **SSH access to the panel's server**, and where NexusInfra's `.env` is on it (the folder where its installer put
  the stack). The node's agent needs three values from that file; the guided setup reads them there itself, so you
  never copy them. (No SSH access? Then you type `RABBITMQ_USER`, `RABBITMQ_PASS` and `INTERNAL_API_TOKEN` instead.)
- **The broker reachable from the VM.** The agent sends its heartbeats to NexusInfra's broker (RabbitMQ, port 5672),
  which NexusInfra publishes on `127.0.0.1` unless told otherwise. When you let the setup encrypt that connection
  (recommended), it is port **5671**, and the files the setup writes publish it. Without encryption, see
  [Before you start](user-guide.md#before-you-start) for `BROKER_BIND`; the guided setup checks it from the VM and
  says what to do when it fails.

## 2. Rent the VM

In the Azure portal, create a virtual machine:

| Setting | Choose |
|---|---|
| Image | Ubuntu Server 24.04 LTS |
| Size | 2 vCPU and 4 GB memory or more (e.g. B2s): Docker and the servers NexusInfra places on it need room |
| Authentication type | SSH public key; user name `azureuser`. Best: *Use existing public key* and paste your own (`~/.ssh/id_ed25519.pub`; make one with `ssh-keygen -t ed25519`), so ssh finds the key by itself. Or let Azure generate a key pair and **download the `.pem` file** |
| Inbound ports | SSH (22) only; afterwards, limit that rule's source to your own IP address in the VM's network security group |

Azure's `azureuser` may already use `sudo` without a password, and NexusFleet installs Docker itself. (A machine of
your own, just installed with Ubuntu and SSH, works too: the guided setup prepares its user with the password, see
[a freshly installed machine](user-guide.md#a-freshly-installed-machine).)

Write down the VM's public IP address. (A VM without a public IP, reached through a jump host, or NexusFleet run on
the NexusInfra server instead of your PC: [deployment.md](deployment.md).) Then choose how the panel talks to the node's agent:

- **outbound** (the safe standard, for a panel on `https://` with NexusInfra 0.4.1 or later): the agent connects to the
  panel itself, encrypted. You open nothing in Azure.
- **direct** (when outbound is not possible): the panel calls the agent. NexusFleet puts Caddy in front of it, which lets
  only your NexusInfra server in. In the VM's network security group, add an inbound rule for TCP **9101**, from the
  NexusInfra server's IP address only. Do not open 9100.

## 3. Prepare your computer

Once:

1. **PowerShell 7.6 or later.** On Windows: `winget install Microsoft.PowerShell`, then open *PowerShell 7* in
   Windows Terminal (not Windows PowerShell 5.1, not Git Bash). On Linux or macOS:
   [install PowerShell](https://aka.ms/powershell).
2. **The ssh client.** Windows 10 and 11, Linux and macOS have it; the guided setup checks it and tells you how to
   install it when it is missing.
3. **NexusFleet.** Download `NexusFleet-<version>.zip` from the
   [releases](https://github.com/Tombomeke-Studios/NexusFleet/releases) and unzip it, or clone the repository.
4. **The key file**, only if Azure generated it. Put the downloaded `.pem` file in `~/.ssh/`. On Windows, ssh refuses a key that other accounts
   may read ("UNPROTECTED PRIVATE KEY FILE"); limit it to yourself:

   ```powershell
   icacls "$HOME\.ssh\azure.pem" /inheritance:r /grant:r "$($env:USERNAME):(R)"
   ```

## 4. Run the guided setup

In PowerShell 7, in the folder where NexusFleet is:

```powershell
Import-Module ./NexusFleet/NexusFleet.psd1     # from the repository: Import-Module ./NexusFleet.psd1
Start-NexusFleetSetup
```

Answer its questions:

| It asks | You answer |
|---|---|
| Address of the panel | `https://panel.example.com` |
| API token | the token from step 1 (typed hidden) |
| Store the token (Windows) | Enter (`yes`): the next session does not ask for it |
| Where is NexusInfra's .env | Enter (`server`) |
| Panel server: address, SSH user, SSH port, SSH private key file | the panel server's address, your user there, Enter for port `22`, and the key file, or Enter with your own key |
| Panel server: path of the .env | e.g. `/home/tom/nexusinfra/.env`. It is read over ssh, and only its place is remembered |
| Address of the machine | the VM's public IP address |
| SSH user, SSH port | `azureuser`, and Enter for `22` |
| SSH private key file | `~/.ssh/azure.pem`, or empty with your own key |
| Node name, Location | Enter for the name; a location such as `azure-westeurope` |
| How does the panel reach the agent | Enter: `outbound` is proposed when your panel can do it |
| Encrypt that traffic | Enter (`yes`) |
| Let NexusFleet do that now | Enter (`yes`): it puts the files on the NexusInfra server; the panel is gone for about a minute. With `no` it shows two commands to run there yourself |
| Add another machine | Enter (`no`) |
| Install now | Enter (`yes`), after you read the plan |
| Save these machines | Enter (`yes`), at the end |

The setup then checks the VM. A failed check comes with a `Fix:` sentence: do what it says, then answer `retry`.
It shows the plan, and after your `yes` it installs Docker and the agent, registers the node and waits until the
panel reports it healthy (a few minutes). At the end it shows the status and offers to save the VM for next time.

The agent's values are read from the `.env` again on every install, so nothing about them is stored on your computer.
On Windows the setup offers to store the API token, in a file in your user folder that only your Windows account can
decrypt, so the next session does not ask for it. On Linux or macOS it offers that only when SecretManagement has a
vault; otherwise the token is used for this run only ([security.md](security.md)).

## 5. Next time

The panel's address and the VM are remembered:

```powershell
Import-Module ./NexusFleet/NexusFleet.psd1
Connect-NexusInfra                              # asks the token when it was not stored
Get-NexusFleetStatus                            # the status of your nodes
```

Another VM, in one line (the agent's values come from the `.env` again):

```powershell
Add-NexusNode -Address 20.31.4.6 -User azureuser -KeyFile ~/.ssh/azure.pem
```

Or run `Start-NexusFleetSetup` again. Something went wrong: [troubleshooting.md](troubleshooting.md).
