# Records what an installer adds, by comparing the PC before and after. Dot-sourced by Core.psm1.

function Get-Snapshot {
    $list = New-Object System.Collections.Generic.List[string]
    foreach ($base in Get-ProgramBases) {
        foreach ($one in Get-ChildItem -LiteralPath $base -Directory -Force -ErrorAction SilentlyContinue) {
            $list.Add("Folder|$($one.FullName)|")
            if ($one.LinkType) { continue }
            foreach ($two in Get-ChildItem -LiteralPath $one.FullName -Directory -Force -ErrorAction SilentlyContinue) { $list.Add("Folder|$($two.FullName)|") }
        }
    }
    foreach ($root in 'HKCU:\SOFTWARE', 'HKLM:\SOFTWARE', 'HKLM:\SOFTWARE\WOW6432Node') {
        foreach ($one in Get-ChildItem -LiteralPath $root -ErrorAction SilentlyContinue) {
            $list.Add("Registry key|$root\$($one.PSChildName)|")
            foreach ($name in $(try { $one.GetSubKeyNames() } catch { })) { $list.Add("Registry key|$root\$($one.PSChildName)\$name|") }
        }
        $run = "$root\Microsoft\Windows\CurrentVersion\Run"
        $item = Get-Item -LiteralPath $run -ErrorAction SilentlyContinue
        if ($item) { foreach ($n in $item.GetValueNames()) { if ($n) { $list.Add("Startup value|$run|$n") } } }
    }
    foreach ($special in 'Programs', 'CommonPrograms', 'Desktop', 'CommonDesktopDirectory') {
        $dir = [Environment]::GetFolderPath($special)
        if ($dir) { foreach ($f in Get-TreeFiles $dir) { if ($f.Extension -eq '.lnk') { $list.Add("Shortcut|$($f.FullName)|") } } }
    }
    foreach ($s in Get-CimInstance Win32_Service) { $list.Add("Service|$($s.PathName)|$($s.Name)") }
    foreach ($t in Get-ScheduledTask) { if ($t.TaskPath -notlike '\Microsoft\*') { $list.Add("Scheduled task|$($t.TaskPath)|$($t.TaskName)") } }
    $list
}

# Never record shared places: other programs and Windows write there all the time.
function Test-TrackedItem([string]$Type, [string]$Path) {
    if ($Type -eq 'Folder') { return Test-SafeLeftoverFolder $Path }
    if ($Type -eq 'Registry key') {
        $parts = $Path -split '\\' | Select-Object -Skip 2
        if ($parts -and $parts[0] -eq 'WOW6432Node') { $parts = $parts | Select-Object -Skip 1 }
        if (-not $parts) { return $false }
        foreach ($p in $parts) { if ($script:SharedNames -contains $p) { return $false } }
    }
    $true
}

function Compare-Snapshot($Before, $After) {
    $old = New-Object System.Collections.Generic.HashSet[string] ([StringComparer]::OrdinalIgnoreCase)
    foreach ($b in $Before) { $null = $old.Add($b) }
    $new = @($After | Where-Object { -not $old.Contains($_) } | ForEach-Object {
        $type, $path, $name = $_ -split '\|', 3
        if (Test-TrackedItem $type $path) { New-Leftover $type $path $name }
    })
    # A new folder or key already covers everything inside it.
    $new | Where-Object {
        $item = $_
        $item.Type -notin 'Folder', 'Registry key' -or -not ($new | Where-Object {
            $_.Type -eq $item.Type -and ($item.Path.StartsWith($_.Path + '\') -or $item.Path.StartsWith($_.Path + '/'))
        })
    }
}

function Get-TrackFolder { Join-Path $env:LOCALAPPDATA 'Win11Tools\installs' }

function Install-Tracked([string]$Installer) {
    $before = Get-Snapshot
    $start = @{ FilePath = $Installer; Wait = $true; ErrorAction = 'Stop' }
    if ($Installer -like '*.msi') { $start.FilePath = 'msiexec.exe'; $start.ArgumentList = "/i `"$Installer`"" }
    Start-Process @start
    $items = @(Compare-Snapshot $before (Get-Snapshot) | Select-Object Type, Path, Name)
    $dir = Get-TrackFolder
    [IO.Directory]::CreateDirectory($dir) | Out-Null
    $file = Join-Path $dir "$(Get-Date -Format 'yyyyMMdd-HHmmss') $([IO.Path]::GetFileNameWithoutExtension($Installer)).json"
    ConvertTo-Json -InputObject $items | Set-Content -LiteralPath $file -Encoding UTF8
    Write-ActionLog "Tracked install $Installer : $($items.Count) items"
    $items.Count
}

function Get-TrackedInstalls {
    Get-ChildItem -LiteralPath (Get-TrackFolder) -Filter *.json -ErrorAction SilentlyContinue | Sort-Object Name -Descending |
        ForEach-Object { [pscustomobject]@{ Name = $_.BaseName; File = $_.FullName } }
}

# What of a tracked install is still on the PC. The file is re-checked, not trusted.
function Get-TrackedItems([string]$File) {
    foreach ($i in (Get-Content -LiteralPath $File -Raw | ConvertFrom-Json)) {
        if (-not (Test-TrackedItem $i.Type $i.Path)) { continue }
        if ($i.Type -in 'Folder', 'Registry key', 'Shortcut' -and -not (Test-Path -LiteralPath $i.Path)) { continue }
        $bytes = 0; if ($i.Type -eq 'Folder') { $bytes = Measure-Folder $i.Path }
        New-Leftover $i.Type $i.Path $i.Name $bytes
    }
}
