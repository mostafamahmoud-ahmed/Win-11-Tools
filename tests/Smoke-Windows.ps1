# Runs the Windows-only parts for real. Changes only its own test entries. Needs admin.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
Import-Module (Join-Path $root 'src/Core.psm1') -Force
$script:failed = 0
function Step($Name, [scriptblock]$Body) {
    try { $out = & $Body; Write-Host "ok   $Name  $out" }
    catch { $script:failed++; Write-Host "FAIL $Name : $_`n$($_.ScriptStackTrace)" }
}

Step 'installed programs' { $p = @(Get-InstalledPrograms); if (-not $p) { throw 'none found' }; "$($p.Count) found" }
Step 'system stats' { $s = Get-SystemStats; "CPU $($s.Cpu), RAM $($s.Ram), disk $($s.Disk)" }
Step 'cleanup sizes' { (Get-CleanupTargets | ForEach-Object { "$($_.Name)=$(Format-Size (Measure-CleanupTarget $_))" }) -join '; ' }
Step 'large files' { "$(@(Get-LargeFiles $env:TEMP -Top 5).Count) listed" }
Step 'network check' { (Get-NetworkReport (Get-NetworkFacts) | ForEach-Object { "$($_.Check)=$($_.Status)" }) -join '; ' }
Step 'leftover scan of a made-up program' {
    $fake = [pscustomobject]@{ Name = 'W11TSmoke'; Publisher = ''; InstallLocation = ''; Icon = ''; Command = ''; Kind = 'Desktop'; Id = 'W11TSmoke-id' }
    New-Item -Path 'HKCU:\SOFTWARE\W11TSmoke' -Force | Out-Null
    Set-ItemProperty 'HKCU:\SOFTWARE\W11TSmoke' -Name Value -Value 'keep me'
    $r = Find-Leftovers $fake
    $key = @($r.Items | Where-Object { $_.Path -eq 'HKCU:\SOFTWARE\W11TSmoke' })
    if ($key.Count -ne 1) { throw "registry key not found among $(@($r.Items).Count) items" }
    Remove-Leftover $key[0]
    if (Test-Path 'HKCU:\SOFTWARE\W11TSmoke') { throw 'key not removed' }
    $backup = @(Get-Backups | Where-Object { $_.Name -like '*W11TSmoke' })[0]
    Restore-Backup $backup
    if ((Get-ItemProperty 'HKCU:\SOFTWARE\W11TSmoke').Value -ne 'keep me') { throw 'restore failed' }
    Remove-Item 'HKCU:\SOFTWARE\W11TSmoke' -Recurse
    'removed and restored'
}
Step 'startup app off and on' {
    $run = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'
    if (-not (Test-Path $run)) { New-Item -Path $run -Force | Out-Null }
    Set-ItemProperty $run -Name W11TSmoke -Value 'cmd.exe /c exit'
    try {
        $find = { Get-StartupApps | Where-Object { $_.Name -eq 'W11TSmoke' } }
        Set-StartupApp (& $find) $false; if ((& $find).Enabled) { throw 'still on' }
        Set-StartupApp (& $find) $true; if (-not (& $find).Enabled) { throw 'still off' }
    } finally {
        Remove-ItemProperty $run -Name W11TSmoke
        Remove-ItemProperty 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run' -Name W11TSmoke -ErrorAction SilentlyContinue
    }
}
Step 'restore point does not crash' { New-SafetyPoint 'smoke test' }
Step 'window opens and loads' {
    $env:WIN11TOOLS_SMOKE = '1'
    $env:WIN11TOOLS_LANG = 'en'
    $env:WIN11TOOLS_SHOT = Join-Path $root 'shots'
    New-Item -ItemType Directory -Path $env:WIN11TOOLS_SHOT -Force | Out-Null
    $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File (Join-Path $root 'src\Win11Tools.ps1') 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0 -or $out -notmatch 'window ok') { throw $out }
    $out.Trim()
}
Step 'window opens in Arabic' {
    $env:WIN11TOOLS_LANG = 'ar'
    $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File (Join-Path $root 'src\Win11Tools.ps1') 2>&1 | Out-String
    Remove-Item Env:\WIN11TOOLS_LANG
    if ($LASTEXITCODE -ne 0 -or $out -notmatch 'window ok') { throw $out }
}
Step 'health score' { $h = Get-HealthScore (Get-HealthFacts); "$($h.Score)/100" }
Step 'folder sizes and duplicates' { "$(@(Get-FolderSizes $env:TEMP).Count) folders, $(@(Get-DuplicateFiles $env:TEMP).Count) duplicate files" }
Step 'install snapshot notices a new key' {
    $before = Get-Snapshot
    New-Item -Path 'HKCU:\SOFTWARE\W11TTrack' -Force | Out-Null
    try {
        $new = @(Compare-Snapshot $before (Get-Snapshot))
        if (-not ($new | Where-Object { $_.Path -eq 'HKCU:\SOFTWARE\W11TTrack' })) { throw "missed; got $($new.Count) items" }
        "$($before.Count) entries, $($new.Count) new"
    } finally { Remove-Item 'HKCU:\SOFTWARE\W11TTrack' }
}
Step 'weekly auto-clean on and off' {
    Set-AutoClean $true
    if (-not (Test-AutoClean)) { throw 'task not created' }
    Set-AutoClean $false
    if (Test-AutoClean) { throw 'task not removed' }
}
Step 'winget table' { if (Get-Command winget.exe -ErrorAction SilentlyContinue) { "$(@(Get-AppUpdates).Count) updates" } else { 'winget not on this machine' } }
if ($script:failed) { Write-Host "$script:failed failed"; exit 1 }
Write-Host 'all passed'
