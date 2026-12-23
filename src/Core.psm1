# Logic for Win 11 Tools. No UI code here. Windows PowerShell 5.1 compatible.

function Format-Size([long]$Bytes) {
    $units = 'B', 'KB', 'MB', 'GB', 'TB'
    $value = [double]$Bytes; $i = 0
    while ($value -ge 1024 -and $i -lt 4) { $value /= 1024; $i++ }
    $text = [math]::Round($value, 1).ToString([Globalization.CultureInfo]::InvariantCulture)
    "$text $($units[$i])"
}

function Write-ActionLog([string]$Message) {
    $path = $env:WIN11TOOLS_LOG
    if (-not $path) { $path = Join-Path $env:LOCALAPPDATA 'Win11Tools\actions.log' }
    [IO.Directory]::CreateDirectory((Split-Path $path -Parent)) | Out-Null
    Add-Content -LiteralPath $path -Value "$(Get-Date -Format 's')  $Message" -Encoding UTF8
}

function Get-FullPath([string]$Path) {
    [IO.Path]::GetFullPath($Path).TrimEnd([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar)
}

# Refuses anything that could wipe a whole drive, profile or system folder.
function Test-SafeCleanPath([string]$Path) {
    if (-not $Path -or -not [IO.Path]::IsPathRooted($Path)) { return $false }
    $full = Get-FullPath $Path
    $root = [IO.Path]::GetPathRoot([IO.Path]::GetFullPath($Path))
    if ($full.Length -le $root.Length) { return $false }
    $depth = @($full.Substring($root.Length).Split([char[]]'\/', [StringSplitOptions]::RemoveEmptyEntries)).Count
    if ($depth -lt 2) { return $false }
    foreach ($p in $HOME, $env:USERPROFILE, $env:SystemRoot, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData, $env:APPDATA, $env:LOCALAPPDATA) {
        if ($p -and $full -eq (Get-FullPath $p)) { return $false }
    }
    $true
}

function Test-SystemPath([string]$Path) {
    $full = Get-FullPath $Path
    foreach ($p in $env:SystemRoot, $env:ProgramFiles, ${env:ProgramFiles(x86)}) {
        if (-not $p) { continue }
        $base = Get-FullPath $p
        if ($full -eq $base -or $full.StartsWith($base + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    $false
}

# Cleanup skips every reparse point. With -CloudFiles (read-only scans) only real links and
# online-only files are skipped, because OneDrive marks ordinary synced files as reparse points.
function Test-SkipEntry($Entry, [bool]$CloudFiles) {
    if (-not ($Entry.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $false }
    if (-not $CloudFiles) { return $true }
    if ($Entry.LinkType -eq 'Junction' -or $Entry.LinkType -eq 'SymbolicLink') { return $true }
    # 0x400000 = content is only in the cloud, so it uses no disk space
    [bool]([int]$Entry.Attributes -band 0x400000)
}

# Every file and folder below $Path. Links/junctions are never entered; denied folders are skipped.
function Get-TreeEntries([string]$Path, [switch]$CloudFiles) {
    $pending = New-Object System.Collections.Stack
    $pending.Push((New-Object IO.DirectoryInfo $Path))
    while ($pending.Count) {
        $dir = $pending.Pop()
        try { $entries = $dir.GetFileSystemInfos() } catch { continue }
        foreach ($e in $entries) {
            if (Test-SkipEntry $e $CloudFiles) { continue }
            $e
            if ($e -is [IO.DirectoryInfo]) { $pending.Push($e) }
        }
    }
}

function Get-TreeFiles([string]$Path, [switch]$CloudFiles) {
    Get-TreeEntries $Path -CloudFiles:$CloudFiles | Where-Object { $_ -is [IO.FileInfo] }
}

function Measure-Folder([string]$Path) {
    [long]$sum = 0
    foreach ($f in Get-TreeFiles $Path) { $sum += $f.Length }
    $sum
}

# Deletes the contents of a folder, never the folder itself.
function Clear-Folder([string]$Path, [int]$OlderThanDays = 0) {
    $limit = (Get-Date).AddDays(-$OlderThanDays)
    if (-not (Test-SafeCleanPath $Path)) { throw "Refusing to clean unsafe path '$Path'" }
    [long]$freed = 0; $failed = 0
    $entries = @(Get-TreeEntries $Path)
    foreach ($f in $entries) {
        if ($f -isnot [IO.FileInfo] -or ($OlderThanDays -and $f.LastWriteTime -gt $limit)) { continue }
        $size = $f.Length
        try {
            if ($f.IsReadOnly) { $f.IsReadOnly = $false }
            $f.Delete(); $freed += $size
        } catch { $failed++ }
    }
    # Deepest first; non-recursive delete only removes folders that are now empty.
    $dirs = $entries | Where-Object { $_ -is [IO.DirectoryInfo] } | Sort-Object { $_.FullName.Length } -Descending
    if (-not $OlderThanDays) { foreach ($d in $dirs) { try { $d.Delete() } catch { } } }
    Write-ActionLog "Cleaned $Path : freed $(Format-Size $freed), $failed in use or denied"
    [pscustomobject]@{ Freed = $freed; Failed = $failed }
}

function Get-LargeFiles([string]$Path, [int]$Top = 100) {
    $keep = New-Object System.Collections.Generic.List[object]
    [long]$floor = 0
    foreach ($f in Get-TreeFiles $Path -CloudFiles) {
        if ($f.Length -lt $floor) { continue }
        $keep.Add($f)
        if ($keep.Count -ge $Top * 10) {
            $best = @($keep | Sort-Object Length -Descending | Select-Object -First $Top)
            $keep.Clear(); foreach ($b in $best) { $keep.Add($b) }
            $floor = $best[-1].Length
        }
    }
    $keep | Sort-Object Length -Descending | Select-Object -First $Top | ForEach-Object {
        [pscustomobject]@{ Path = $_.FullName; Bytes = $_.Length; Size = Format-Size $_.Length }
    }
}

function Remove-ToRecycleBin([string]$Path) {
    if (Test-SystemPath $Path) { throw "'$Path' belongs to Windows or an installed program" }
    Add-Type -AssemblyName Microsoft.VisualBasic
    # AllDialogs: Windows asks before deleting a file too big for the Recycle Bin.
    [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($Path, 'AllDialogs', 'SendToRecycleBin', 'ThrowException')
    Write-ActionLog "Sent to Recycle Bin: $Path"
}

function Get-CleanupTargets {
    function sub($base, $child) { if ($base) { Join-Path $base $child } }
    function chromium($userData) {
        if ($userData -and (Test-Path -LiteralPath $userData)) {
            Get-ChildItem -LiteralPath $userData -Directory -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -eq 'Default' -or $_.Name -like 'Profile *' } |
                ForEach-Object { Join-Path $_.FullName 'Cache'; Join-Path $_.FullName 'Code Cache' }
        }
    }
    $local = $env:LOCALAPPDATA
    $firefox = sub $local 'Mozilla\Firefox\Profiles'
    $ffCache = @()
    if ($firefox -and (Test-Path -LiteralPath $firefox)) {
        $ffCache = Get-ChildItem -LiteralPath $firefox -Directory | ForEach-Object { Join-Path $_.FullName 'cache2' }
    }
    $list = @(
        @{ Name = 'Your temp files'; Paths = @($env:TEMP) },
        @{ Name = 'Windows temp files'; Paths = @(sub $env:SystemRoot 'Temp') },
        @{ Name = 'Windows Update leftovers'; Paths = @(sub $env:SystemRoot 'SoftwareDistribution\Download') },
        @{ Name = 'Edge cache'; Paths = @(chromium (sub $local 'Microsoft\Edge\User Data')) },
        @{ Name = 'Chrome cache'; Paths = @(chromium (sub $local 'Google\Chrome\User Data')) },
        @{ Name = 'Firefox cache'; Paths = @($ffCache) }
    )
    foreach ($t in $list) {
        $paths = @($t.Paths | Where-Object { (Test-SafeCleanPath $_) -and (Test-Path -LiteralPath $_) })
        if ($paths.Count) { [pscustomobject]@{ Name = $t.Name; Paths = $paths; RecycleBin = $false } }
    }
    [pscustomobject]@{ Name = 'Recycle Bin'; Paths = @(); RecycleBin = $true }
}

function Measure-CleanupTarget($Target) {
    [long]$sum = 0
    if ($Target.RecycleBin) {
        foreach ($i in (New-Object -ComObject Shell.Application).Namespace(10).Items()) { $sum += $i.Size }
    } else {
        foreach ($p in $Target.Paths) { $sum += Measure-Folder $p }
    }
    $sum
}

function Clear-CleanupTarget($Target) {
    [long]$freed = 0; $failed = 0
    if ($Target.RecycleBin) {
        $freed = Measure-CleanupTarget $Target
        Clear-RecycleBin -Force -ErrorAction SilentlyContinue
        Write-ActionLog "Emptied Recycle Bin: $(Format-Size $freed)"
    } else {
        foreach ($p in $Target.Paths) { $r = Clear-Folder $p; $freed += $r.Freed; $failed += $r.Failed }
    }
    [pscustomobject]@{ Freed = $freed; Failed = $failed }
}

function ConvertTo-UninstallCommand([string]$Command) {
    $c = $Command.Trim()
    if ($c -match '^"([^"]+)"\s*(.*)$') { $file = $Matches[1]; $rest = $Matches[2] }
    elseif ($c -match '^(.+?\.(exe|cmd|bat|msi))(\s+(.*))?$') { $file = $Matches[1]; $rest = [string]$Matches[4] }
    else { $file, $rest = $c -split '\s+', 2 }
    if ($file -match '(^|\\)msiexec(\.exe)?$') {
        $file = 'msiexec.exe'
        $rest = $rest -replace '(?i)/I\s*(?=\{)', '/X'
    }
    [pscustomobject]@{ File = $file; Arguments = [string]$rest }
}

function Get-UninstallEntries {
    $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    Get-ItemProperty $keys -ErrorAction SilentlyContinue
}

function Get-InstalledPrograms {
    $desktop = Get-UninstallEntries |
        Where-Object { $_.DisplayName -and $_.UninstallString -and $_.SystemComponent -ne 1 -and -not $_.ParentKeyName } |
        ForEach-Object {
            $bytes = [long]$_.EstimatedSize * 1KB
            $size = ''; if ($bytes) { $size = Format-Size $bytes }
            [pscustomobject]@{ Name = $_.DisplayName; Publisher = $_.Publisher; Bytes = $bytes; Size = $size; Kind = 'Desktop'; Id = $_.PSChildName; Command = $_.UninstallString; InstallLocation = $_.InstallLocation; Icon = $_.DisplayIcon }
        }
    $store = Get-AppxPackage |
        Where-Object { -not $_.IsFramework -and -not $_.NonRemovable -and $_.SignatureKind -ne 'System' } |
        ForEach-Object {
            [pscustomobject]@{ Name = $_.Name; Publisher = ''; Bytes = [long]0; Size = ''; Kind = 'Store'; Id = $_.PackageFullName; Command = ''; InstallLocation = ''; Icon = '' }
        }
    @($desktop) + @($store) | Where-Object { $_ } | Sort-Object Name, Kind, Id -Unique
}

function Uninstall-Program($Program) {
    Write-ActionLog "Uninstall started: $($Program.Name)"
    if ($Program.Kind -eq 'Store') { Remove-AppxPackage -Package $Program.Id -ErrorAction Stop; return }
    $c = ConvertTo-UninstallCommand $Program.Command
    $start = @{ FilePath = $c.File; Wait = $true; ErrorAction = 'Stop' }
    if ($c.Arguments) { $start.ArgumentList = $c.Arguments }
    Start-Process @start
}

# Startup apps are switched the same way Task Manager does it, so it can always be undone.
function Get-StartupApps {
    $cv = 'SOFTWARE\Microsoft\Windows\CurrentVersion'
    $approved = "$cv\Explorer\StartupApproved"
    $found = @()
    $run = @(
        @{ Key = "HKCU:\$cv\Run"; Approved = "HKCU:\$approved\Run" },
        @{ Key = "HKLM:\$cv\Run"; Approved = "HKLM:\$approved\Run" },
        @{ Key = "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run"; Approved = "HKLM:\$approved\Run32" }
    )
    foreach ($r in $run) {
        $item = Get-Item -LiteralPath $r.Key -ErrorAction SilentlyContinue
        if (-not $item) { continue }
        foreach ($n in $item.GetValueNames()) {
            if ($n) { $found += @{ Name = $n; Command = $item.GetValue($n); ApprovedKey = $r.Approved } }
        }
    }
    $folders = @(
        @{ Dir = [Environment]::GetFolderPath('Startup'); Approved = "HKCU:\$approved\StartupFolder" },
        @{ Dir = [Environment]::GetFolderPath('CommonStartup'); Approved = "HKLM:\$approved\StartupFolder" }
    )
    foreach ($f in $folders) {
        Get-ChildItem -LiteralPath $f.Dir -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'desktop.ini' } |
            ForEach-Object { $found += @{ Name = $_.Name; Command = $_.FullName; ApprovedKey = $f.Approved } }
    }
    foreach ($a in $found) {
        $value = $null
        $key = Get-Item -LiteralPath $a.ApprovedKey -ErrorAction SilentlyContinue
        if ($key) { $value = $key.GetValue($a.Name) }
        $enabled = (-not $value) -or ($value[0] % 2 -eq 0)
        $state = 'On'; if (-not $enabled) { $state = 'Off' }
        $advice = Get-StartupAdvice $a.Name $a.Command
        [pscustomobject]@{ Name = $a.Name; State = $state; Advice = "$($advice.Verdict): $($advice.Why)"; Command = $a.Command; Enabled = $enabled; ApprovedKey = $a.ApprovedKey }
    }
}

function Set-StartupApp($App, [bool]$Enabled) {
    $value = New-Object byte[] 12
    if ($Enabled) { $value[0] = 2 }
    else {
        $value[0] = 3
        [BitConverter]::GetBytes((Get-Date).ToFileTime()).CopyTo($value, 4)
    }
    if (-not (Test-Path -LiteralPath $App.ApprovedKey)) { New-Item -Path $App.ApprovedKey -Force | Out-Null }
    Set-ItemProperty -LiteralPath $App.ApprovedKey -Name $App.Name -Value $value -Type Binary -ErrorAction Stop
    Write-ActionLog "Startup app '$($App.Name)' enabled=$Enabled"
}

function Get-SystemStats {
    $os = Get-CimInstance Win32_OperatingSystem
    $cpu = (Get-CimInstance Win32_Processor | Measure-Object LoadPercentage -Average).Average
    $disk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$($env:SystemDrive)'"
    $top = Get-Process | Sort-Object WorkingSet64 -Descending | Select-Object -First 15 | ForEach-Object {
        [pscustomobject]@{ Name = $_.ProcessName; Id = $_.Id; Bytes = $_.WorkingSet64; Memory = Format-Size $_.WorkingSet64; CpuSeconds = [math]::Round([double]$_.CPU, 1) }
    }
    [pscustomobject]@{
        Cpu = "$([int]$cpu)%"
        Ram = "$(Format-Size (($os.TotalVisibleMemorySize - $os.FreePhysicalMemory) * 1KB)) of $(Format-Size ($os.TotalVisibleMemorySize * 1KB))"
        Disk = "$(Format-Size $disk.FreeSpace) free of $(Format-Size $disk.Size)"
        Processes = @($top)
    }
}

. (Join-Path $PSScriptRoot 'Leftovers.ps1')
. (Join-Path $PSScriptRoot 'Network.ps1')
. (Join-Path $PSScriptRoot 'Safety.ps1')
foreach ($part in 'Health', 'Extras', 'Tracking', 'Language') { . (Join-Path $PSScriptRoot "$part.ps1") }
