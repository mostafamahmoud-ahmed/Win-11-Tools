# Win-11-Tools

Speed up and tidy a Windows 11 PC from one dark, terminal-style window. Uses only what Windows 11 already has.

## Run
Download the whole folder, then double-click `Win11Tools.bat` and accept the admin prompt.

## Tabs
| Tab | What it does |
|---|---|
| Speed | CPU, RAM, disk, heaviest processes; turn startup apps off and back on |
| Cleanup | Temp files, Windows Update leftovers, Edge/Chrome/Firefox caches, Recycle Bin: scan, tick, clean |
| Programs | Search installed apps and uninstall them with their own uninstaller |
| Leftovers | After an uninstall: folders, registry keys, shortcuts, services, startup entries and scheduled tasks it left. Tick to remove |
| Network | Checks adapter, IP, router, internet, DNS, web access, proxy and Wi-Fi signal, with advice. Changes nothing; contacts 1.1.1.1 and Microsoft test addresses |
| Large files | The 100 biggest files in a drive or folder; open location or send to Recycle Bin |

Leftovers is not a full restore of the earlier state: it matches names and paths strictly and can miss traces.
Removed folders go to the Recycle Bin; registry keys and tasks are backed up in `%LOCALAPPDATA%\Win11Tools\backups`
(double-click a `.reg` file to restore it).

Cleanup deletes permanently. Every removal is logged in `%LOCALAPPDATA%\Win11Tools\actions.log`.

## Tests
`powershell -ExecutionPolicy Bypass -File tests\Run-Tests.ps1`

Note: the logic is tested with PowerShell 7 on Linux. The window and the Windows-only parts
(startup apps, program list, leftover removal, network check, Recycle Bin, system stats) have not been run on Windows yet.
