# Removes Win 11 Tools. Logs and backups stay, because they are your way to undo changes.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Setup.ps1')
Add-Type -AssemblyName PresentationFramework
function Show($Text, $Buttons = 'OK') { [Windows.MessageBox]::Show($Text, 'Win 11 Tools setup', $Buttons) }

$admin = (New-Object Security.Principal.WindowsPrincipal ([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole('Administrators')
if (-not $admin) {
    # Windows "Installed apps" starts this without admin rights.
    Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    exit
}
try {
    if ((Show "Uninstall Win 11 Tools?`n`nLogs and backups in %LOCALAPPDATA%\Win11Tools are kept." 'YesNo') -ne 'Yes') { exit }
    $paths = Get-InstallPaths
    Set-Location $env:TEMP
    foreach ($s in $paths.Shortcuts) { if (Test-Path -LiteralPath $s) { Remove-Item -LiteralPath $s -Force } }
    if (Test-Path -LiteralPath (Join-Path $paths.Folder 'Win11Tools.bat')) { Remove-Item -LiteralPath $paths.Folder -Recurse -Force }
    if (Test-Path -LiteralPath $paths.Key) { Remove-Item -LiteralPath $paths.Key -Recurse -Force }
    Show 'Win 11 Tools was removed.' | Out-Null
} catch { Show "Uninstall failed: $($_.Exception.Message)" | Out-Null; exit 1 }
