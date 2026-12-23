# What an uninstaller leaves behind. Dot-sourced by Core.psm1.
# Matching is deliberately strict: a missed trace is harmless, a wrong delete is not.

$script:SharedSegments = 'Microsoft', 'Windows', 'Common Files', 'Package Cache', 'Packages',
    'InstallShield Installation Information', 'WindowsApps'
$script:SharedNames = $script:SharedSegments + @('Programs', 'Temp', 'Google', 'Intel', 'AMD', 'NVIDIA',
    'NVIDIA Corporation', 'Software', 'Classes', 'Policies', 'WOW6432Node', 'Clients', 'RegisteredApplications')

# "7-Zip 23.01 (x64)" -> "7-Zip"
function Get-NameKey([string]$Name) {
    $n = $Name -replace '\([^)]*\)', ''
    do {
        $before = $n
        $n = $n.Trim() -replace '(?i)\s+(-\s*)?(v?\d+(\.\d+)+|x64|x86|64-bit|32-bit|version)$', ''
    } while ($n -ne $before)
    $n.Trim()
}

function Test-NameUsable([string]$Name) {
    $Name.Length -ge 3 -and $script:SharedNames -notcontains $Name -and $Name.IndexOfAny([char[]]'\/:*?"<>|') -lt 0
}

# True when another installed program uses this as its name or its publisher.
function Test-SharedName([string]$Name, $Others) {
    foreach ($o in $Others) { if ((Get-NameKey $o.Name) -eq $Name -or $o.Publisher -eq $Name) { return $true } }
    $false
}

function Test-Within([string]$Path, [string]$Base) {
    $Path -eq $Base -or $Path.StartsWith($Base + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)
}

function Get-ProgramBases {
    foreach ($n in 'ProgramFiles', 'ProgramFiles(x86)', 'ProgramData', 'APPDATA', 'LOCALAPPDATA') {
        $v = [Environment]::GetEnvironmentVariable($n)
        if ($v) { $v }
    }
    if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'Programs' }
}

function Test-SafeLeftoverFolder([string]$Path) {
    if (-not (Test-SafeCleanPath $Path)) { return $false }
    $full = Get-FullPath $Path
    if ($env:SystemRoot -and (Test-Within $full (Get-FullPath $env:SystemRoot))) { return $false }
    foreach ($s in $full.Split([char[]]'\/')) { if ($script:SharedSegments -contains $s) { return $false } }
    if ($script:SharedNames -contains (Split-Path $full -Leaf)) { return $false }
    $protected = @(Get-ProgramBases) + @($HOME)
    foreach ($d in 'Desktop', 'Documents', 'Downloads', 'Pictures', 'Videos', 'Music') { $protected += Join-Path $HOME $d }
    foreach ($p in $protected) {
        # Refuse the folder itself and anything that contains it.
        if (Test-Within (Get-FullPath $p) $full) { return $false }
    }
    $true
}

# Folders that belong to this program only, whether or not they still exist.
function Get-ProgramFolders($Program, $Others) {
    $key = Get-NameKey $Program.Name
    $publisher = ([string]$Program.Publisher).Trim()
    $found = @()
    $location = ([string]$Program.InstallLocation).Trim().Trim('"')
    if ($location) {
        $leaf = Split-Path $location -Leaf
        $sameVendor = $publisher -and @($Others | Where-Object { $_.Publisher -eq $publisher }).Count
        # A folder not named after the program may be the vendor's shared one.
        if ((Get-NameKey $leaf) -eq $key -or ($leaf -ne $publisher -and -not $sameVendor)) { $found += $location }
    }
    foreach ($command in $Program.Icon, $Program.Command) {
        if (([string]$command) -match '^"?([A-Za-z]:\\[^"]+?|/[^"]+?)\.(exe|ico|dll)') {
            $dir = Split-Path $Matches[1] -Parent
            if ($dir -and (Split-Path $dir -Leaf) -eq $key) { $found += $dir }
        }
    }
    if (Test-NameUsable $key) {
        foreach ($base in Get-ProgramBases) {
            $found += Join-Path $base $key
            if (Test-NameUsable $publisher) { $found += Join-Path (Join-Path $base $publisher) $key }
        }
    }
    $found | Where-Object { Test-SafeLeftoverFolder $_ } | ForEach-Object { Get-FullPath $_ } | Sort-Object -Unique | Where-Object {
        $folder = $_; $shared = Test-SharedName (Split-Path $folder -Leaf) $Others
        foreach ($o in $Others) {
            $their = ([string]$o.InstallLocation).Trim().Trim('"')
            if ($their -and [IO.Path]::IsPathRooted($their)) {
                $their = Get-FullPath $their
                if ((Test-Within $their $folder) -or ((Test-SafeLeftoverFolder $their) -and (Test-Within $folder $their))) { $shared = $true }
            }
        }
        -not $shared
    }
}

function Test-Link([string]$Path) {
    $item = Get-Item -LiteralPath $Path -Force
    [bool]($item.Attributes -band [IO.FileAttributes]::ReparsePoint)
}

function Find-LeftoverFolders($Program, $Others) {
    Get-ProgramFolders $Program $Others |
        Where-Object { (Test-Path -LiteralPath $_ -PathType Container) -and -not (Test-Link $_) }
}

function Test-CommandInside([string]$Command, $Folders) {
    $c = [Environment]::ExpandEnvironmentVariables($Command).Trim().TrimStart('"')
    foreach ($f in $Folders) {
        if ($c.StartsWith($f + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    $false
}

function New-Leftover([string]$Type, [string]$Path, [string]$Name = '', [long]$Bytes = 0) {
    $size = ''; if ($Type -eq 'Folder') { $size = Format-Size $Bytes }
    [pscustomobject]@{ Selected = $false; Type = $Type; Path = $Path; Name = $Name; Bytes = $Bytes; Size = $size }
}

# Returns Installed=$true and nothing else while the program is still there.
function Find-Leftovers($Program) {
    if ($Program.Kind -eq 'Store') { return [pscustomobject]@{ Installed = $false; Items = @() } }
    if (@(Get-InstalledPrograms | Where-Object { $_.Id -eq $Program.Id }).Count) {
        return [pscustomobject]@{ Installed = $true; Items = @() }
    }
    $others = @(Get-UninstallEntries | Where-Object { $_.PSChildName -ne $Program.Id -and $_.DisplayName } |
        ForEach-Object { [pscustomobject]@{ Name = $_.DisplayName; Publisher = $_.Publisher; InstallLocation = $_.InstallLocation } })
    $folders = @(Get-ProgramFolders $Program $others)
    $items = @()
    foreach ($f in Find-LeftoverFolders $Program $others) { $items += New-Leftover 'Folder' $f '' (Measure-Folder $f) }

    $key = Get-NameKey $Program.Name
    $publisher = ([string]$Program.Publisher).Trim()
    $namesake = Test-SharedName $key $others
    foreach ($root in 'HKCU:\SOFTWARE', 'HKLM:\SOFTWARE', 'HKLM:\SOFTWARE\WOW6432Node') {
        $keys = @()
        if (-not $namesake -and (Test-NameUsable $key)) {
            $keys += "$root\$key"
            if (Test-NameUsable $publisher) { $keys += "$root\$publisher\$key" }
        }
        if ($Program.Id -and $Program.Id -notmatch '\\') { $keys += "$root\Microsoft\Windows\CurrentVersion\Uninstall\$($Program.Id)" }
        foreach ($k in $keys) { if (Test-Path -LiteralPath $k) { $items += New-Leftover 'Registry key' $k } }

        $run = "$root\Microsoft\Windows\CurrentVersion\Run"
        $item = Get-Item -LiteralPath $run -ErrorAction SilentlyContinue
        if ($item) {
            foreach ($n in $item.GetValueNames()) {
                if ($n -and (Test-CommandInside $item.GetValue($n) $folders)) { $items += New-Leftover 'Startup value' $run $n }
            }
        }
    }
    $shell = New-Object -ComObject WScript.Shell
    foreach ($special in 'Programs', 'CommonPrograms', 'Desktop', 'CommonDesktopDirectory', 'Startup', 'CommonStartup') {
        $dir = [Environment]::GetFolderPath($special)
        if (-not $dir) { continue }
        foreach ($lnk in Get-TreeFiles $dir | Where-Object { $_.Extension -eq '.lnk' }) {
            if (Test-CommandInside $shell.CreateShortcut($lnk.FullName).TargetPath $folders) { $items += New-Leftover 'Shortcut' $lnk.FullName }
        }
    }
    foreach ($s in Get-CimInstance Win32_Service -ErrorAction SilentlyContinue) {
        if (Test-CommandInside $s.PathName $folders) { $items += New-Leftover 'Service' $s.PathName $s.Name }
    }
    foreach ($t in Get-ScheduledTask -ErrorAction SilentlyContinue) {
        if ($t.TaskPath -like '\Microsoft\*') { continue }
        if (@($t.Actions | Where-Object { Test-CommandInside $_.Execute $folders }).Count) { $items += New-Leftover 'Scheduled task' $t.TaskPath $t.TaskName }
    }
    [pscustomobject]@{ Installed = $false; Items = @($items | Sort-Object Type, Path, Name -Unique) }
}

function Get-BackupPath([string]$Name, [string]$Extension) {
    $dir = Join-Path $env:LOCALAPPDATA 'Win11Tools\backups'
    [IO.Directory]::CreateDirectory($dir) | Out-Null
    $safe = $Name -replace '[^\w.-]', '_'
    if ($safe.Length -gt 80) { $safe = $safe.Substring($safe.Length - 80) }
    Join-Path $dir "$(Get-Date -Format 'yyyyMMdd-HHmmss-fff')-$safe.$Extension"
}

function Backup-RegistryKey([string]$Key) {
    $file = Get-BackupPath $Key 'reg'
    $ErrorActionPreference = 'Continue'
    & reg.exe export ($Key -replace '^(HK\w\w):\\', '$1\') $file /y 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $file)) { throw "Could not back up $Key, so it was not removed" }
}

function Remove-Leftover($Item) {
    Add-Type -AssemblyName Microsoft.VisualBasic
    $recycle = [Microsoft.VisualBasic.FileIO.FileSystem]
    switch ($Item.Type) {
        'Folder' {
            if (-not (Test-SafeLeftoverFolder $Item.Path) -or (Test-Link $Item.Path)) { throw "Refusing to remove $($Item.Path)" }
            $recycle::DeleteDirectory($Item.Path, 'AllDialogs', 'SendToRecycleBin', 'ThrowException')
        }
        'Shortcut' { $recycle::DeleteFile($Item.Path, 'AllDialogs', 'SendToRecycleBin', 'ThrowException') }
        'Registry key' {
            Backup-RegistryKey $Item.Path
            Remove-Item -LiteralPath $Item.Path -Recurse -Force -ErrorAction Stop
        }
        'Startup value' {
            Backup-RegistryKey $Item.Path
            Remove-ItemProperty -LiteralPath $Item.Path -Name $Item.Name -ErrorAction Stop
        }
        'Service' {
            Backup-RegistryKey "HKLM:\SYSTEM\CurrentControlSet\Services\$($Item.Name)"
            Stop-Service -Name $Item.Name -Force -ErrorAction SilentlyContinue
            & sc.exe delete $Item.Name | Out-Null
            if ($LASTEXITCODE -ne 0) { throw "Windows refused to delete service $($Item.Name)" }
        }
        'Scheduled task' {
            Export-ScheduledTask -TaskPath $Item.Path -TaskName $Item.Name -ErrorAction Stop |
                Set-Content -LiteralPath (Get-BackupPath $Item.Name 'xml') -Encoding Unicode
            Unregister-ScheduledTask -TaskPath $Item.Path -TaskName $Item.Name -Confirm:$false -ErrorAction Stop
        }
    }
    Write-ActionLog "Removed leftover $($Item.Type): $($Item.Path) $($Item.Name)"
}
