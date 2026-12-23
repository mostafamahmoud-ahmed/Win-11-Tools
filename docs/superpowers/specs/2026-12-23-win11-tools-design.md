# Win 11 Tools: design (approved 2026-12-23)

## Intent
Slow Windows 11 PC. One easy tool to clean junk, remove programs, find large files and speed it up.
Reading of "Speed": faster PC and a responsive tool.

## Approaches
- WPF in Windows PowerShell 5.1 (picked): built into Windows 11, themeable.
- WinForms: harder to theme.
- Web page UI: more moving parts.

## Design
One window, dark terminal-style Ubuntu look, started by double-click, asks for admin, installs nothing.
- Speed: CPU, RAM, disk, heaviest processes; turn startup apps off and back on.
- Cleanup: temp, Windows Update leftovers, browser caches, Recycle Bin; scan sizes, tick, clean.
- Programs: search, sort by size, uninstall with each app's own uninstaller.
- Large files: pick drive or folder, 100 biggest, open location or send to Recycle Bin.

## Rules
- Nothing removed without a tick or selection and a confirmation.
- No registry cleaning.
- Long scans run in the background.

## Calls made by the builder
- Audience question unanswered: assume the owner's own PC. Removals are still logged.

## Constraints
Developed on Linux: the window can only be verified on a Windows 11 PC.

## Addition: leftover scan after uninstall (approved 2026-12-23)

Approaches: leftover scan (picked: works on already installed programs); plus install
tracking by before/after snapshots (closer to the earlier state, future installs only);
System Restore point (also rolls back unrelated changes).

- Runs only once the program has left the installed list (a cancelled uninstall offers nothing).
- Finds folders, registry keys, shortcuts, services, startup values, scheduled tasks.
- Nothing pre-ticked. Folders and shortcuts go to the Recycle Bin; registry and tasks are backed up first.
- Matches exact names or paths only; anything shared with another installed program is left out.
- Changes the "no registry cleaning" rule: only keys of the program just uninstalled.
- Store apps are skipped: Windows removes their data itself.

## Addition: network check (requested 2026-12-23)
A Network tab that diagnoses only: adapter, IP, router, internet ping, DNS, web/sign-in page,
proxy, Wi-Fi signal. Builder's calls: no automatic fixes; ping 1.1.1.1; Windows' own web test page.

## Addition: installer (requested 2026-12-23)
`Install.bat` pre-checks (Windows 10 1809+ or 11, PowerShell 5.1, admin, space, file hashes), installs to Program Files
with shortcuts and an uninstall entry. Not code-signed: hashes detect damage, not deliberate tampering.

## Addition: trust basics (approved 2026-12-23)
Restore point before uninstall and leftover removal; Undo tab for backups; Windows CI run
(Server, not 10/11); signing script (needs the owner's certificate).
