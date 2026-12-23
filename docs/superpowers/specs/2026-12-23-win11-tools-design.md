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
