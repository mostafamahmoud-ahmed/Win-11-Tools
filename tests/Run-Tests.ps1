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

# --- leftovers ---
$saved = @{}
foreach ($n in 'ProgramFiles', 'ProgramFiles(x86)', 'ProgramData', 'LOCALAPPDATA', 'APPDATA') { $saved[$n] = [Environment]::GetEnvironmentVariable($n) }
$pf = Join-Path $work 'pf'; $pd = Join-Path $work 'pd'; $la = Join-Path $work 'local'; $ra = Join-Path $work 'roaming'
[Environment]::SetEnvironmentVariable('ProgramFiles', $pf)
[Environment]::SetEnvironmentVariable('ProgramFiles(x86)', (Join-Path $work 'pf86'))
$env:ProgramData = $pd; $env:LOCALAPPDATA = $la; $env:APPDATA = $ra
function Prog($name, $publisher = '', $location = '') {
    [pscustomobject]@{ Name = $name; Publisher = $publisher; InstallLocation = $location; Command = ''; Icon = ''; Kind = 'Desktop'; Id = $name }
}

Test 'name key drops versions and architecture' {
    Eq (Get-NameKey '7-Zip 23.01 (x64)') '7-Zip'
    Eq (Get-NameKey 'Python 3.11.2 (64-bit)') 'Python'
    Eq (Get-NameKey 'Foo App v2.0 x64') 'Foo App'
}
Test 'leftover folders: exact name, publisher subfolder, install location' {
    foreach ($d in (Join-Path $pf 'Foo'), (Join-Path $ra 'Acme/Foo'), (Join-Path $work 'apps/custom dir'), (Join-Path $la 'FooBar')) { New-File (Join-Path $d 'x') 1 }
    $r = @(Find-LeftoverFolders (Prog 'Foo 1.2' 'Acme' (Join-Path $work 'apps/custom dir')) @())
    Eq $r.Count 3
    if ($r -contains (Join-Path $la 'FooBar')) { throw 'matched a partial name' }
    if ($r -contains (Join-Path $ra 'Acme')) { throw 'offered the whole publisher folder' }
}
Test 'leftovers never include anything shared with an installed program' {
    New-File (Join-Path $pf 'Bar/x') 1
    New-File (Join-Path $pf 'Suite/Other/x') 1
    Eq @(Find-LeftoverFolders (Prog 'Bar 1.0') @(Prog 'Bar 2.0')).Count 0
    Eq @(Find-LeftoverFolders (Prog 'Suite') @(Prog 'Other' '' (Join-Path $pf 'Suite/Other'))).Count 0
    Eq @(Find-LeftoverFolders (Prog 'Zed' '' (Join-Path $pf 'Suite/Other/sub')) @(Prog 'Other' '' (Join-Path $pf 'Suite/Other'))).Count 0
}
Test 'leftovers never include broad or system folders' {
    foreach ($d in (Join-Path $pf 'Microsoft/x'), (Join-Path $pf 'Common Files/Thing/x'), (Join-Path $pd 'Package Cache/g/x'), (Join-Path $pf 'Acme/x')) { New-File $d 1 }
    $bad = $pf, $pd, $la, (Join-Path $pf 'Microsoft'), (Join-Path $pf 'Common Files/Thing'), (Join-Path $pd 'Package Cache/g'), $HOME
    foreach ($b in $bad) {
        if (@(Find-LeftoverFolders (Prog 'Zed' 'Zed Inc' $b) @()).Count) { throw "offered $b" }
    }
    Eq @(Find-LeftoverFolders (Prog 'Zed' 'Acme' (Join-Path $pf 'Acme')) @()).Count 0
    Eq @(Find-LeftoverFolders (Prog 'Microsoft') @()).Count 0
}
Test 'a vendor folder is not offered while the vendor has other programs' {
    New-File (Join-Path $work 'apps2/Vendor/x') 1
    $loc = Join-Path $work 'apps2/Vendor'
    Eq @(Find-LeftoverFolders (Prog 'Tool' 'Vendor Inc' $loc) @(Prog 'Editor' 'Vendor Inc')).Count 0
    Eq @(Find-LeftoverFolders (Prog 'Tool' 'Vendor Inc' $loc) @()).Count 1
    Eq (Test-SharedName 'Mozilla' @(Prog 'Firefox' 'Mozilla')) $true
}
Test 'a linked folder is not offered' {
    $target = Join-Path $work 'elsewhere'; New-File (Join-Path $target 'x') 1
    $type = 'SymbolicLink'; if ($env:OS -eq 'Windows_NT') { $type = 'Junction' }
    New-Item -ItemType $type -Path (Join-Path $pf 'Linky') -Target $target | Out-Null
    Eq @(Find-LeftoverFolders (Prog 'Linky') @()).Count 0
}
Test 'command lines are matched to folders by path, not by prefix' {
    $f = @(Join-Path $pf 'Foo')
    $exe = Join-Path $pf 'Foo/a b.exe'
    Eq (Test-CommandInside "`"$exe`" -run" $f) $true
    Eq (Test-CommandInside "$exe -run" $f) $true
    Eq (Test-CommandInside (Join-Path $pf 'Foo2/a.exe') $f) $false
    Eq (Test-CommandInside '' $f) $false
    Eq (Test-CommandInside $exe @()) $false
}
foreach ($n in $saved.Keys) { [Environment]::SetEnvironmentVariable($n, $saved[$n]) }

# --- network ---
function Facts($change) {
    $f = @{ Adapter = 'Wi-Fi'; Ip = '192.168.1.5'; Gateway = '192.168.1.1'; GatewayOk = $true; Sent = 10; Received = 10; AverageMs = 20; Dns = $true; Web = 'ok'; Proxy = ''; Signal = 80 }
    foreach ($k in $change.Keys) { $f[$k] = $change[$k] }
    $f
}
function Status($facts, $check) { (Get-NetworkReport $facts | Where-Object { $_.Check -eq $check }).Status }
Test 'healthy network has no problems' {
    Eq @(Get-NetworkReport (Facts @{}) | Where-Object { $_.Status -ne 'OK' }).Count 0
}
Test 'no adapter, no address, self-assigned address' {
    $r = @(Get-NetworkReport (Facts @{ Adapter = '' }))
    Eq $r.Count 1; Eq $r[0].Status 'Problem'
    Eq (Status (Facts @{ Ip = '169.254.3.4' }) 'IP address') 'Problem'
    Eq (Status (Facts @{ Ip = '' }) 'IP address') 'Problem'
}
Test 'blocked ping is only a warning when the web works' {
    Eq (Status (Facts @{ GatewayOk = $false }) 'Router') 'Warning'
    Eq (Status (Facts @{ Received = 0 }) 'Internet ping') 'Warning'
    Eq (Status (Facts @{ Received = 0; Web = 'fail' }) 'Internet ping') 'Problem'
    Eq (Status (Facts @{ GatewayOk = $false; Web = 'fail' }) 'Router') 'Problem'
}
Test 'DNS, sign-in page, loss, slow reply, weak Wi-Fi, proxy' {
    Eq (Status (Facts @{ Dns = $false; Web = 'fail' }) 'Name lookup (DNS)') 'Problem'
    Eq (Status (Facts @{ Web = 'portal' }) 'Web access') 'Problem'
    Eq (Status (Facts @{ Received = 8 }) 'Internet ping') 'Warning'
    Eq (Status (Facts @{ AverageMs = 250 }) 'Internet ping') 'Warning'
    Eq (Status (Facts @{ Signal = 30 }) 'Wi-Fi signal') 'Warning'
    Eq (Status (Facts @{ Proxy = 'host:8080' }) 'Proxy') 'Warning'
    Eq (Status (Facts @{ Signal = $null }) 'Wi-Fi signal') $null
}

# --- installer ---
. (Join-Path $root 'src/Setup.ps1')
Test 'pre-check: Windows 10 or 11, PowerShell 5.1, admin, space, intact files' {
    $good = @{ Build = 22631; PowerShell = [version]'5.1'; Admin = $true; FreeBytes = 1GB; BadFiles = @() }
    Eq @(Get-InstallChecks $good | Where-Object { -not $_.Passed }).Count 0
    Eq @(Get-InstallChecks @{ Build = 19045; PowerShell = [version]'5.1'; Admin = $true; FreeBytes = 1GB; BadFiles = @() } | Where-Object { -not $_.Passed }).Count 0
    foreach ($bad in @{ Build = 14393 }, @{ PowerShell = [version]'4.0' }, @{ Admin = $false }, @{ FreeBytes = 1MB }, @{ BadFiles = @('src/Core.psm1') }) {
        $f = $good.Clone(); foreach ($k in $bad.Keys) { $f[$k] = $bad[$k] }
        Eq @(Get-InstallChecks $f | Where-Object { -not $_.Passed }).Count 1
    }
}
Test 'file check reports changed and missing files and an absent list' {
    $d = Join-Path $work 'pkg'
    New-File (Join-Path $d 'src/a') 5
    New-File (Join-Path $d 'b') 6
    Eq @(Get-BadFiles $d)[0] 'files.sha256'
    Write-Manifest $d @('src/a', 'b')
    Eq @(Get-BadFiles $d).Count 0
    New-File (Join-Path $d 'src/a') 7
    Remove-Item (Join-Path $d 'b')
    Eq ((Get-BadFiles $d) -join ',') 'src/a,b'
}
Test 'shipped file list matches the files (run src/Update-Manifest.ps1 after edits)' {
    Eq ((Get-BadFiles $root) -join ',') ''
    $listed = Get-Content (Join-Path $root 'files.sha256') | ForEach-Object { ($_ -split '  ', 2)[1] }
    foreach ($f in Get-PackageFiles $root) { if ($listed -notcontains $f) { throw "not listed: $f" } }
}

# --- safety ---
Test 'restore point result' {
    $now = Get-Date
    Eq (Get-RestoreResult 4 5 $now $now) 'Created'
    Eq (Get-RestoreResult 0 1 $now $now) 'Created'
    Eq (Get-RestoreResult 5 5 $now.AddHours(-2) $now) 'Recent'
    Eq (Get-RestoreResult 5 5 $now.AddDays(-3) $now) 'Unavailable'
    Eq (Get-RestoreResult 0 0 $null $now) 'Unavailable'
}
Test 'backups are listed newest first; task name is read from its file' {
    $d = Join-Path $work 'backups'
    New-File (Join-Path $d '20260101-101010-001-HKCU__SOFTWARE_Foo.reg') 1
    New-File (Join-Path $d '20260202-101010-001-Updater.xml') 1
    New-File (Join-Path $d 'notes.txt') 1
    $r = @(Get-Backups $d)
    Eq $r.Count 2
    Eq $r[0].Type 'Scheduled task'; Eq $r[0].Name 'Updater'
    Eq $r[1].Type 'Registry'; Eq $r[1].When '2026-01-01 10:10'
    $xml = '<Task xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task"><RegistrationInfo><URI>\Vendor\My Task</URI></RegistrationInfo></Task>'
    $t = Get-TaskIdentity $xml
    Eq $t.Path '\Vendor\'; Eq $t.Name 'My Task'
    Eq (Get-TaskIdentity ($xml -replace '\\Vendor\\', '\')).Path '\'
}
Test 'only files from the backup folder can be restored' {
    $item = [pscustomobject]@{ Type = 'Registry'; File = (Join-Path $work 'evil.reg') }
    try { Restore-Backup $item (Join-Path $work 'backups'); throw 'accepted' }
    catch { if ("$_" -notmatch 'not a backup') { throw } }
}

# --- health, extras, tracking, language ---
Test 'health score drops with each problem and never goes below zero' {
    $good = @{ DiskFreePercent = 50; JunkBytes = 100MB; StartupCount = 4; RamUsedPercent = 50; BadDisks = @(); UptimeDays = 1; RebootPending = $false }
    Eq (Get-HealthScore $good).Score 100
    $bad = @{ DiskFreePercent = 3; JunkBytes = 9GB; StartupCount = 30; RamUsedPercent = 95; BadDisks = @('SSD: Unhealthy'); UptimeDays = 40; RebootPending = $true }
    $r = Get-HealthScore $bad
    Eq $r.Score 0
    Eq @($r.Items | Where-Object { $_.Points -gt 0 }).Count 7
}
Test 'report escapes names' {
    $html = ConvertTo-HealthHtml (Get-HealthScore @{ DiskFreePercent = 50; JunkBytes = 0; StartupCount = 1; RamUsedPercent = 10; BadDisks = @('<b>x'); UptimeDays = 1; RebootPending = $false }) 'PC<1>'
    if ($html -match '<b>x' -or $html -match 'PC<1>') { throw 'not escaped' }
}
Test 'startup advice' {
    Eq (Get-StartupAdvice 'SecurityHealth' 'x').Verdict 'Keep'
    Eq (Get-StartupAdvice 'Spotify' 'x').Verdict 'Safe to turn off'
    Eq (Get-StartupAdvice 'OneDrive' 'x').Verdict 'Your choice'
    Eq (Get-StartupAdvice 'Zorg' 'x').Verdict 'Check first'
}
Test 'folder sizes, largest first' {
    $d = Join-Path $work 'sizes'
    New-File (Join-Path $d 'a/1') 10; New-File (Join-Path $d 'b/c/2') 90; New-File (Join-Path $d 'loose') 5
    $r = @(Get-FolderSizes $d)
    Eq $r.Count 2; Eq $r[0].Bytes 90; Eq (Split-Path $r[1].Path -Leaf) 'a'
}
Test 'duplicates need the same content, not just the same size' {
    $d = Join-Path $work 'dup'
    New-File (Join-Path $d 'a') 2000; New-File (Join-Path $d 'sub/b [1]') 2000
    New-File (Join-Path $d 'c') 2000; [IO.File]::WriteAllText((Join-Path $d 'c'), ('x' * 2000))
    $r = @(Get-DuplicateFiles $d -MinBytes 1000)
    Eq $r.Count 2; Eq $r[0].Group $r[1].Group
}
Test 'auto-clean removes only old files' {
    $d = Join-Path $work 'old'
    New-File (Join-Path $d 'new.tmp') 3; New-File (Join-Path $d 'x/old.tmp') 4
    (Get-Item -LiteralPath (Join-Path $d 'x/old.tmp')).LastWriteTime = (Get-Date).AddDays(-30)
    Eq (Clear-Folder $d -OlderThanDays 7).Freed 4
    Eq (Test-Path -LiteralPath (Join-Path $d 'new.tmp')) $true
}
Test 'winget table is read by column position' {
    $lines = @(
        'Name            Id              Version  Available Source',
        '---------------------------------------------------------',
        '7-Zip 23 (x64)  7zip.7zip       23.01    24.08     winget',
        'Long Name App   Vendor.Trunca~  1.0      2.0       winget',
        '2 upgrades available.') -replace '~', [string][char]0x2026
    $r = @(ConvertFrom-WingetTable $lines)
    Eq $r.Count 2; Eq $r[0].Id '7zip.7zip'; Eq $r[0].Available '24.08'; Eq $r[0].Name '7-Zip 23 (x64)'
    Eq $r[1].Id ''
}
Test 'install tracking keeps what is new and drops shared places' {
    $pfiles = Join-Path $work 'track'
    $old = [Environment]::GetEnvironmentVariable('ProgramFiles')
    [Environment]::SetEnvironmentVariable('ProgramFiles', $pfiles)
    try {
        $before = @("Folder|$(Join-Path $pfiles 'Old')|")
        $after = $before + @(
            "Folder|$(Join-Path $pfiles 'New')|", "Folder|$(Join-Path $pfiles 'New/bin')|", "Folder|$(Join-Path $pfiles 'Microsoft/Thing')|",
            'Registry key|HKLM:\SOFTWARE\Vendor|', 'Registry key|HKLM:\SOFTWARE\Vendor\App|', 'Registry key|HKLM:\SOFTWARE\Microsoft\X|', 'Service|c:\new\s.exe|NewSvc')
        $r = @(Compare-Snapshot $before $after)
        Eq $r.Count 3
        Eq @($r | Where-Object { $_.Type -eq 'Folder' })[0].Path (Join-Path $pfiles 'New')
    } finally { [Environment]::SetEnvironmentVariable('ProgramFiles', $old) }
}
Test 'every visible text has an Arabic translation with the same placeholders' {
    $ar = Get-Translations 'ar'
    [xml]$x = Get-Content -Raw (Join-Path $root 'src/ui.xaml')
    $texts = @(Get-XamlTexts $x | ForEach-Object { $_.Value })
    foreach ($f in Get-ChildItem (Join-Path $root 'src') -Filter *.ps1) {
        $texts += [regex]::Matches((Get-Content -Raw $f.FullName), "\bT '((?:[^']|'')*)'") | ForEach-Object { $_.Groups[1].Value.Replace("''", "'") }
    }
    foreach ($t in $texts) {
        if (-not $ar.ContainsKey($t)) { throw "no Arabic for: $t" }
        $want = ([regex]::Matches($t, '\{\d\}') | ForEach-Object { $_.Value } | Sort-Object) -join ''
        $got = ([regex]::Matches($ar[$t], '\{\d\}') | ForEach-Object { $_.Value } | Sort-Object) -join ''
        Eq $got $want
    }
}

# --- home ---
Test 'score ring dash length follows the score' {
    Eq (Get-RingDash 0 200 16) 0
    Eq ([math]::Round((Get-RingDash 100 200 16), 2)) 36.13
    Eq ([math]::Round((Get-RingDash 50 200 16), 2)) 18.06
    Eq ([math]::Round((Get-RingDash 140 200 16), 2)) 36.13
}
Test 'icon file holds the sizes Windows asks for' {
    $b = [IO.File]::ReadAllBytes((Join-Path $root 'src/app.ico'))
    Eq $b[2] 1
    $sizes = 0..($b[4] - 1) | ForEach-Object { $b[6 + 16 * $_] }
    foreach ($s in 16, 32, 48, 0) { if ($sizes -notcontains $s) { throw "missing size $s" } }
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
    $used = [regex]::Matches(((Get-ChildItem (Join-Path $root 'src') -Filter *.ps1 | Get-Content -Raw) -join "`n"), '\$ui\.(\w+)') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
    if (-not $used) { throw 'script uses no controls' }
    foreach ($u in $used) { if ($names -cnotcontains $u) { throw "missing control $u" } }
}

Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
if ($script:failed) { Write-Host "$script:failed failed"; exit 1 }
Write-Host 'all passed'
