# Plain test runner: no modules needed. Run: pwsh tests/Run-Tests.ps1
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$script:failed = 0
$work = Join-Path ([IO.Path]::GetTempPath()) ('w11t-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work | Out-Null
$env:WIN11TOOLS_LOG = Join-Path $work 'actions.log'
Import-Module (Join-Path $root 'src/Core.psm1') -Force

function Test($Name, [scriptblock]$Body) {
    try { & $Body; Write-Host "ok   $Name" }
    catch { $script:failed++; Write-Host "FAIL $Name : $_" }
}
function Eq($Actual, $Expected) { if ($Actual -ne $Expected) { throw "expected '$Expected', got '$Actual'" } }
function New-File($Path, $Size) {
    [IO.Directory]::CreateDirectory((Split-Path $Path -Parent)) | Out-Null
    [IO.File]::WriteAllBytes($Path, (New-Object byte[] $Size))
}

Test 'Format-Size' {
    Eq (Format-Size 0) '0 B'
    Eq (Format-Size 1536) '1.5 KB'
    Eq (Format-Size 1610612736) '1.5 GB'
}
Test 'unsafe clean paths are refused' {
    $drive = [IO.Path]::GetPathRoot($work)
    foreach ($p in @($null, '', 'Temp', $drive, (Join-Path $drive 'Temp'), $HOME)) {
        if (Test-SafeCleanPath $p) { throw "accepted '$p'" }
    }
    Eq (Test-SafeCleanPath $work) $true
}
Test 'clear removes files, keeps root, handles [ ] names, logs' {
    $d = Join-Path $work 'clean'
    New-File (Join-Path $d 'a.tmp') 10
    New-File (Join-Path $d 'sub [x]/b[1].tmp') 20
    Eq (Measure-Folder $d) 30
    $r = Clear-Folder $d
    Eq $r.Freed 30
    Eq $r.Failed 0
    Eq (Measure-Folder $d) 0
    Eq (Test-Path -LiteralPath $d) $true
    Eq (Test-Path -LiteralPath (Join-Path $d 'sub [x]')) $false
    if (-not (Select-String -LiteralPath $env:WIN11TOOLS_LOG -SimpleMatch $d)) { throw 'not logged' }
}
Test 'clear never follows a link out of the folder' {
    $d = Join-Path $work 'linked'; $outside = Join-Path $work 'outside'
    New-File (Join-Path $outside 'keep.txt') 5
    [IO.Directory]::CreateDirectory($d) | Out-Null
    $type = 'SymbolicLink'; if ($env:OS -eq 'Windows_NT') { $type = 'Junction' }
    New-Item -ItemType $type -Path (Join-Path $d 'link') -Target $outside | Out-Null
    Eq (Measure-Folder $d) 0
    Clear-Folder $d | Out-Null
    Eq (Test-Path -LiteralPath (Join-Path $outside 'keep.txt')) $true
}
Test 'locked or denied file is counted, others still removed' {
    $d = Join-Path $work 'locked'
    New-File (Join-Path $d 'ro/held.tmp') 7
    New-File (Join-Path $d 'free.tmp') 3
    $held = $null
    if ($env:OS -eq 'Windows_NT') { $held = [IO.File]::Open((Join-Path $d 'ro/held.tmp'), 'Open', 'Read', 'None') }
    elseif ((id -u) -ne '0') { chmod 500 (Join-Path $d 'ro') }
    else {
        # root ignores permissions: make the file immutable instead
        chattr +i (Join-Path $d 'ro/held.tmp') 2>$null
        if ($LASTEXITCODE -ne 0) { Write-Host '     (skipped: cannot lock a file here)'; return }
    }
    try { $r = Clear-Folder $d; Eq $r.Failed 1; Eq $r.Freed 3 }
    finally {
        if ($held) { $held.Close() }
        elseif ((id -u) -ne '0') { chmod 700 (Join-Path $d 'ro') }
        else { chattr -i (Join-Path $d 'ro/held.tmp') }
    }
}
Test 'large files: largest first, limited to Top' {
    $d = Join-Path $work 'big'
    New-File (Join-Path $d 'small') 1
    New-File (Join-Path $d 'x/huge [1].bin') 300
    New-File (Join-Path $d 'mid') 200
    $r = @(Get-LargeFiles $d -Top 2)
    Eq $r.Count 2
    Eq $r[0].Bytes 300
    Eq $r[1].Bytes 200
}
Test 'large files: trimming keeps the biggest, links not followed' {
    $d = Join-Path $work 'many'; $outside = Join-Path $work 'many-outside'
    foreach ($i in 1..40) { New-File (Join-Path $d "f$i") $i }
    New-File (Join-Path $outside 'huge') 900
    $type = 'SymbolicLink'; if ($env:OS -eq 'Windows_NT') { $type = 'Junction' }
    New-Item -ItemType $type -Path (Join-Path $d 'link') -Target $outside | Out-Null
    $r = @(Get-LargeFiles $d -Top 2)
    Eq $r[0].Bytes 40
    Eq $r[1].Bytes 39
}
Test 'large files include cloud-synced entries but not links or online-only files' {
    $m = Get-Module Core
    $reparse = [IO.FileAttributes]::ReparsePoint
    function entry($attr, $link) { [pscustomobject]@{ Attributes = $attr; LinkType = $link } }
    Eq (& $m { param($e) Test-SkipEntry $e $true } (entry $reparse $null)) $false
    Eq (& $m { param($e) Test-SkipEntry $e $false } (entry $reparse $null)) $true
    Eq (& $m { param($e) Test-SkipEntry $e $true } (entry $reparse 'Junction')) $true
    Eq (& $m { param($e) Test-SkipEntry $e $true } (entry 0x400400 $null)) $true
}
Test 'uninstall strings' {
    $c = ConvertTo-UninstallCommand '"C:\Program Files\A B\un.exe" /S'
    Eq $c.File 'C:\Program Files\A B\un.exe'; Eq $c.Arguments '/S'
    $c = ConvertTo-UninstallCommand 'C:\Program Files\A B\unins000.exe /silent'
    Eq $c.File 'C:\Program Files\A B\unins000.exe'; Eq $c.Arguments '/silent'
    $c = ConvertTo-UninstallCommand 'MsiExec.exe /I{1234-AB}'
    Eq $c.File 'msiexec.exe'; Eq $c.Arguments '/X{1234-AB}'
    $c = ConvertTo-UninstallCommand 'rundll32 dfshim.dll,ShArpMaintain app'
    Eq $c.File 'rundll32'; Eq $c.Arguments 'dfshim.dll,ShArpMaintain app'
}
Test 'system folders cannot be recycled' {
    $old = $env:SystemRoot; $env:SystemRoot = Join-Path $work 'Windows'
    try {
        Eq (Test-SystemPath (Join-Path $env:SystemRoot 'System32/x.dll')) $true
        Eq (Test-SystemPath (Join-Path $work 'WindowsBackup/x')) $false
    } finally { $env:SystemRoot = $old }
}

# --- window ---
Test 'all scripts parse and are ASCII' {
    foreach ($f in Get-ChildItem (Join-Path $root 'src'), (Join-Path $root 'tests') -Include *.ps1, *.psm1 -Recurse) {
        $errors = $null
        [Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$errors) | Out-Null
        if ($errors) { throw "$($f.Name): $($errors[0].Message)" }
        if ([IO.File]::ReadAllBytes($f.FullName) | Where-Object { $_ -gt 127 }) { throw "$($f.Name): non-ASCII" }
    }
}
Test 'ui.xaml is well formed and has every control the script uses' {
    [xml]$xaml = Get-Content -Raw (Join-Path $root 'src/ui.xaml')
    $names = @($xaml.SelectNodes('//*') | ForEach-Object { $_.GetAttribute('Name', 'http://schemas.microsoft.com/winfx/2006/xaml') } | Where-Object { $_ })
    $used = [regex]::Matches((Get-Content -Raw (Join-Path $root 'src/Win11Tools.ps1')), '\$ui\.(\w+)') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
    if (-not $used) { throw 'script uses no controls' }
    foreach ($u in $used) { if ($names -cnotcontains $u) { throw "missing control $u" } }
}

Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
if ($script:failed) { Write-Host "$script:failed failed"; exit 1 }
Write-Host 'all passed'
