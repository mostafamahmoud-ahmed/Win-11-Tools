# Win-11-Tools

Speed up and tidy a Windows 11 PC from one dark, terminal-style window. Uses only what Windows 11 already has.

## Run
Download the whole folder, then:

- **Install:** double-click `Install.bat`. It checks Windows 10 (1809 or newer) or 11, PowerShell 5.1, admin rights, disk space and that every file
  matches `files.sha256`, then copies the tool to Program Files with desktop and Start menu shortcuts.
  Remove it from Settings, Apps, or the Programs tab. Logs and backups are kept.
- **Or run without installing:** double-click `Win11Tools.bat`.

The file check catches damaged or edited files. It is not a digital signature: someone who changes the files can change the list too.

## Tabs
| Page | What it does |
|---|---|
| Home | Health score, PC details and shortcuts to the three usual fixes |
| Health | Score out of 100 with advice, compared with last time; save an HTML report |
| Updates | App updates through Windows `winget` |
| Speed | CPU, RAM, disk, heaviest processes; turn startup apps off and back on |
| Cleanup | Temp files, Windows Update leftovers, Edge/Chrome/Firefox caches, Recycle Bin: scan, tick, clean |
| Programs | Search installed apps and uninstall them with their own uninstaller |
| Leftovers | After an uninstall: folders, registry keys, shortcuts, services, startup entries and scheduled tasks it left. Tick to remove |
| Network | Checks adapter, IP, router, internet, DNS, web access, proxy and Wi-Fi signal, with advice. Changes nothing; contacts 1.1.1.1 and Microsoft test addresses |
| Undo | Restore registry and task backups; open the Recycle Bin, the log and System Restore |
| Large files | The 100 biggest files in a drive or folder; open location or send to Recycle Bin |

Leftovers is not a full restore of the earlier state: it matches names and paths strictly and can miss traces.
Removed folders go to the Recycle Bin; registry keys and tasks are backed up in `%LOCALAPPDATA%\Win11Tools\backups`
(double-click a `.reg` file to restore it).

Before an uninstall or leftover removal the tool makes a Windows restore point, and asks first if it cannot.

Cleanup deletes permanently. Every removal is logged in `%LOCALAPPDATA%\Win11Tools\actions.log`.

## More
- **Arabic:** button at the bottom right. Check results and table values stay in English.
- **Weekly auto-clean:** Cleanup tab; your temp files older than 7 days.
- **Track an install:** Leftovers tab; run an installer through the tool to record what it adds.
- **Report for many PCs:** `powershell -ExecutionPolicy Bypass -File src\Report.ps1 -Path report.html`
- [Privacy](PRIVACY.md)

## Signing
With a code-signing certificate in your store, run `tools\Sign-Release.ps1`. It signs the PowerShell files and
rewrites `files.sha256`. The `.bat` files cannot be signed.

## Tests
`tests\Smoke-Windows.ps1` runs the Windows-only parts and opens the window; GitHub runs it on each push.
After changing a shipped file run `src\Update-Manifest.ps1`, then:

`powershell -ExecutionPolicy Bypass -File tests\Run-Tests.ps1`

Note: automated tests run on a GitHub Windows Server machine. Uninstalling, the Recycle Bin and restore points
still need checking on a real Windows 10 or 11 PC.
