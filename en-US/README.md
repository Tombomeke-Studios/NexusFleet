# en-US — help that is not tied to one cmdlet

| File | Shown by |
|---|---|
| `about_NexusFleet.help.txt` | `Get-Help about_NexusFleet` |
| `about_NexusFleet_Inventory.help.txt` | `Get-Help about_NexusFleet_Inventory` |
| `about_NexusFleet_Troubleshooting.help.txt` | `Get-Help about_NexusFleet_Troubleshooting` |

The first topic is the overview in the shell. It covers what NexusFleet does, the usual order of the cmdlets, what a
host needs, the configuration, the secrets, the logs, and where to look when something fails. The other two go deeper: the fields of an inventory, and finding out what went wrong.

The help of each cmdlet lives in its own source file (comment-based help in `src/public/`). `Get-Help <cmdlet> -Full`
shows it.

`tests/NexusFleet.Tests.ps1` checks that `Get-Help` finds every topic, that the overview mentions every
exported cmdlet, and that the other two name every inventory field and only error ids that exist. The build (`tools/Build-NexusModule.ps1`) ships this folder with the module.
