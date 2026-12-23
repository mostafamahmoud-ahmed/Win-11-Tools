# Checks this PC and the package, then installs. Start with Install.bat.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Setup.ps1')
Add-Type -AssemblyName PresentationFramework
$source = Split-Path $PSScriptRoot -Parent
function Show($Text, $Buttons = 'OK', $Icon = 'Information') { [Windows.MessageBox]::Show($Text, 'Win 11 Tools setup', $Buttons, $Icon) }

try {
    $paths = Get-InstallPaths
    if ($source.TrimEnd('\') -eq $paths.Folder) { throw 'This copy is already installed.' }
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $checks = @(Get-InstallChecks @{
        Build = [Environment]::OSVersion.Version.Build
        PowerShell = $PSVersionTable.PSVersion
        Admin = (New-Object Security.Principal.WindowsPrincipal $identity).IsInRole('Administrators')
        FreeBytes = (New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($paths.Folder))).AvailableFreeSpace
        BadFiles = @(Get-BadFiles $source)
    })
    $report = ($checks | ForEach-Object {
        $mark = 'FAIL'; if ($_.Passed) { $mark = 'OK  ' }
        "$mark  $($_.Name)  $($_.Detail)"
    }) -join "`n"
    Write-Host $report
    if (@($checks | Where-Object { -not $_.Passed }).Count) {
        Show "Cannot install:`n`n$report" 'OK' 'Error' | Out-Null
        exit 1
    }
    if ((Show "All checks passed:`n`n$report`n`nInstall to $($paths.Folder)?" 'YesNo' 'Question') -ne 'Yes') { exit 0 }

    # Only listed (checked) files are copied. Old program files go first so none linger.
    $oldSource = Join-Path $paths.Folder 'src'
    if (Test-Path -LiteralPath $oldSource) { Remove-Item -LiteralPath $oldSource -Recurse -Force }
    $files = @(Get-Content -LiteralPath (Join-Path $source 'files.sha256') | ForEach-Object { ($_ -split '  ', 2)[1] }) + 'files.sha256'
    foreach ($f in $files) {
        $target = Join-Path $paths.Folder $f
        New-Item -ItemType Directory -Path (Split-Path $target -Parent) -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $source $f) -Destination $target -Force
    }
    if (@(Get-BadFiles $paths.Folder).Count) { throw 'The copied files do not match. Install again.' }

    $shell = New-Object -ComObject WScript.Shell
    foreach ($s in $paths.Shortcuts) {
        $link = $shell.CreateShortcut($s)
        $link.TargetPath = Join-Path $paths.Folder 'Win11Tools.bat'
        $link.WorkingDirectory = $paths.Folder
        $link.WindowStyle = 7
        $link.IconLocation = Join-Path $paths.Folder 'src\app.ico'
        $link.Save()
    }
    New-Item -Path $paths.Key -Force | Out-Null
    $uninstall = Join-Path $paths.Folder 'src\Uninstall.ps1'
    $values = @{
        DisplayName = 'Win 11 Tools'
        DisplayVersion = '1.0'
        InstallLocation = $paths.Folder
        DisplayIcon = Join-Path $paths.Folder 'src\app.ico'
        UninstallString = "`"powershell.exe`" -NoProfile -ExecutionPolicy Bypass -File `"$uninstall`""
    }
    foreach ($n in $values.Keys) { Set-ItemProperty -LiteralPath $paths.Key -Name $n -Value $values[$n] }
    Show 'Installed. Use the Win 11 Tools shortcut on your desktop.' | Out-Null
} catch {
    Show "Setup failed: $($_.Exception.Message)" 'OK' 'Error' | Out-Null
    exit 1
}
