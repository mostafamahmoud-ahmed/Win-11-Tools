# Startup advice, folder sizes, duplicates, auto-clean, app updates, network fixes. Dot-sourced by Core.psm1.

function Get-StartupAdvice([string]$Name, [string]$Command) {
    $text = "$Name $Command"
    $rules = @(
        @{ Match = 'SecurityHealth|Windows Defender|antivirus|Sophos|Kaspersky|ESET|McAfee'; Verdict = 'Keep'; Why = 'Security software' },
        @{ Match = 'RtkAud|Realtek|igfx|NvBackend|SynTP|ETDCtrl|Elan|hotkey'; Verdict = 'Keep'; Why = 'Sound, graphics or touchpad driver' },
        @{ Match = 'OneDrive|Dropbox|GoogleDrive'; Verdict = 'Your choice'; Why = 'Needed to keep files in sync' },
        @{ Match = 'Spotify|Steam|Discord|Teams|Skype|Zoom|EpicGames|Adobe|iTunes|Telegram|WhatsApp|MicrosoftEdgeAutoLaunch|Update'; Verdict = 'Safe to turn off'; Why = 'Opens when you start it yourself' }
    )
    foreach ($r in $rules) { if ($text -match $r.Match) { return [pscustomobject]@{ Verdict = $r.Verdict; Why = $r.Why } } }
    [pscustomobject]@{ Verdict = 'Check first'; Why = 'Not a known app' }
}

# Size of each folder directly inside $Path.
function Get-FolderSizes([string]$Path) {
    Get-ChildItem -LiteralPath $Path -Directory -Force -ErrorAction SilentlyContinue |
        Where-Object { -not ($_.LinkType -eq 'Junction' -or $_.LinkType -eq 'SymbolicLink') } |
        ForEach-Object {
            [long]$sum = 0
            foreach ($f in Get-TreeFiles $_.FullName -CloudFiles) { $sum += $f.Length }
            [pscustomobject]@{ Path = $_.FullName; Bytes = $sum; Size = Format-Size $sum; Group = '' }
        } | Sort-Object Bytes -Descending
}

# Files with identical content. Only files of equal size are read.
function Get-DuplicateFiles([string]$Path, [long]$MinBytes = 1MB) {
    $sameSize = Get-TreeFiles $Path -CloudFiles | Where-Object { $_.Length -ge $MinBytes } |
        Group-Object Length | Where-Object { $_.Count -gt 1 } | Sort-Object { [long]$_.Name } -Descending
    $group = 0
    foreach ($s in $sameSize) {
        $hashed = foreach ($f in $s.Group) {
            try { [pscustomobject]@{ File = $f; Hash = (Get-FileHash -LiteralPath $f.FullName -ErrorAction Stop).Hash } } catch { }
        }
        foreach ($same in $hashed | Group-Object Hash | Where-Object { $_.Count -gt 1 }) {
            $group++
            foreach ($h in $same.Group) {
                [pscustomobject]@{ Path = $h.File.FullName; Bytes = $h.File.Length; Size = Format-Size $h.File.Length; Group = "$group" }
            }
        }
    }
}

# Weekly clean of your own temp files. Runs without admin rights, so a changed script cannot gain any.
function Test-AutoClean { [bool](Get-ScheduledTask -TaskName 'Win11Tools AutoClean' -ErrorAction SilentlyContinue) }

function Set-AutoClean([bool]$Enabled) {
    $name = 'Win11Tools AutoClean'
    if (-not $Enabled) {
        Unregister-ScheduledTask -TaskName $name -Confirm:$false -ErrorAction Stop
    } else {
        $script = Join-Path $PSScriptRoot 'AutoClean.ps1'
        $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$script`""
        $trigger = New-ScheduledTaskTrigger -Weekly -DaysOfWeek Sunday -At 12:00
        $user = New-ScheduledTaskPrincipal -UserId ([Security.Principal.WindowsIdentity]::GetCurrent().Name) -LogonType Interactive -RunLevel Limited
        $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable
        Register-ScheduledTask -TaskName $name -Action $action -Trigger $trigger -Principal $user -Settings $settings -Force -ErrorAction Stop | Out-Null
    }
    Write-ActionLog "Weekly auto-clean enabled=$Enabled"
}

# winget prints a fixed-width table; column starts come from the header above the dashes.
function ConvertFrom-WingetTable([string[]]$Lines) {
    for ($d = 1; $d -lt $Lines.Count; $d++) { if ($Lines[$d] -match '^-{10,}\s*$') { break } }
    if ($d -ge $Lines.Count) { return }
    $header = $Lines[$d - 1] -replace '^.*\r', ''
    $at = @([regex]::Matches($header, '\S+') | ForEach-Object { $_.Index })
    if ($at.Count -lt 4) { return }
    for ($i = $d + 1; $i -lt $Lines.Count; $i++) {
        $line = $Lines[$i]
        if ($line.Length -le $at[3] -or $line[$at[1] - 1] -ne ' ') { break }
        $cell = { param($n) $end = $line.Length; if ($n + 1 -lt $at.Count) { $end = [math]::Min($at[$n + 1], $line.Length) }; $line.Substring($at[$n], $end - $at[$n]).Trim() }
        $id = & $cell 1
        # A shortened id (ends with an ellipsis) cannot be updated safely.
        if ($id.Contains([string][char]0x2026)) { $id = '' }
        [pscustomobject]@{ Name = & $cell 0; Id = $id; Version = & $cell 2; Available = & $cell 3 }
    }
}

function Get-AppUpdates {
    if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) { throw 'winget is not on this PC. Install "App Installer" from the Microsoft Store.' }
    [Console]::OutputEncoding = [Text.Encoding]::UTF8
    $lines = @(& winget.exe upgrade --accept-source-agreements --disable-interactivity 2>$null)
    ConvertFrom-WingetTable $lines
}

# Shown in its own window so licence questions reach the user.
function Update-App([string]$Id) {
    if ($Id -notmatch '^[\w.+-]+$') { throw 'This app has no usable id' }
    Write-ActionLog "Update started: $Id"
    Start-Process winget.exe -ArgumentList "upgrade --id $Id --exact" -Wait -ErrorAction Stop
}

function Repair-Network([string]$Fix) {
    $ErrorActionPreference = 'Continue'
    switch ($Fix) {
        'dns' { & ipconfig.exe /flushdns | Out-Null }
        'ip' { & ipconfig.exe /release | Out-Null; & ipconfig.exe /renew | Out-Null }
        'winsock' { & netsh.exe winsock reset | Out-Null }
        default { throw "Unknown fix $Fix" }
    }
    if ($LASTEXITCODE -ne 0) { throw "Windows reported error $LASTEXITCODE" }
    Write-ActionLog "Network fix: $Fix"
}
