# Window for Win 11 Tools. Start it with Win11Tools.bat (asks for admin).
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, System.Windows.Forms
$module = Join-Path $PSScriptRoot 'Core.psm1'
Import-Module $module -Force

[xml]$xaml = Get-Content -Raw (Join-Path $PSScriptRoot 'ui.xaml')
$window = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
$ui = @{}
foreach ($node in $xaml.SelectNodes('//*')) {
    $name = $node.GetAttribute('Name', 'http://schemas.microsoft.com/winfx/2006/xaml')
    if ($name -and $window.FindName($name)) { $ui[$name] = $window.FindName($name) }
}

function Say($Text) { $ui.Status.Text = "`$ $Text" }
function Confirm($Text) { [Windows.MessageBox]::Show($window, $Text, 'Please confirm', 'YesNo', 'Warning', 'No') -eq 'Yes' }
function ShowError($Text) {
    Say "error: $Text"
    # Automated test run: report and stop instead of waiting at a message box.
    if ($env:WIN11TOOLS_SMOKE) { [Console]::Error.WriteLine("error: $Text"); [Environment]::Exit(1) }
    [Windows.MessageBox]::Show($window, "$Text", 'Something went wrong', 'OK', 'Error') | Out-Null
}

# One background job at a time, so the window never freezes.
$script:job = $null
$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(150)
function Start-Work([string]$Message, [scriptblock]$Work, $Argument, [scriptblock]$Done) {
    if ($script:job) { return }
    $space = [runspacefactory]::CreateRunspace()
    $space.ApartmentState = 'STA'
    $space.Open()
    $ps = [powershell]::Create()
    $ps.Runspace = $space
    $null = $ps.AddScript({
        param($module, $work, $argument)
        $ErrorActionPreference = 'Stop'
        Import-Module $module
        & ([scriptblock]::Create($work)) $argument
    }).AddArgument($module).AddArgument($Work.ToString()).AddArgument($Argument)
    $script:job = @{ Ps = $ps; Space = $space; Handle = $ps.BeginInvoke(); Done = $Done }
    $ui.Tabs.IsEnabled = $false
    Say "$Message ..."
    $timer.Start()
}
$timer.Add_Tick({
    if (-not $script:job -or -not $script:job.Handle.IsCompleted) { return }
    $timer.Stop()
    $finished = $script:job
    $script:job = $null
    $ui.Tabs.IsEnabled = $true
    try {
        $result = @($finished.Ps.EndInvoke($finished.Handle))
        Say 'done'
        & $finished.Done $result
    } catch { ShowError $_.Exception.Message }
    finally { $finished.Ps.Dispose(); $finished.Space.Dispose() }
})

# Makes a restore point, then runs $Action with $Argument.
function Invoke-Protected([string]$Reason, $Argument, [scriptblock]$Action) {
    $script:protected = @{ Argument = $Argument; Action = $Action }
    Start-Work 'creating a restore point' { param($r) New-SafetyPoint $r } $Reason {
        param($r)
        if ($r[-1] -eq 'Unavailable' -and -not (Confirm "Windows could not create a restore point (System Protection may be off).`n`nContinue without it?")) {
            Say 'cancelled'; return
        }
        & $script:protected.Action $script:protected.Argument
    }
}

# --- Speed ---
function Update-Speed {
    Start-Work 'reading system' {
        @{ Stats = Get-SystemStats; Startup = @(Get-StartupApps) }
    } $null {
        param($r)
        $s = $r[0].Stats
        $ui.Stats.Text = "CPU $($s.Cpu)   RAM $($s.Ram)   Disk $($s.Disk)"
        $ui.ProcessGrid.ItemsSource = @($s.Processes)
        $ui.StartupGrid.ItemsSource = @($r[0].Startup)
    }
}
$ui.RefreshSpeed.Add_Click({ Update-Speed })
$ui.ToggleStartup.Add_Click({
    $app = $ui.StartupGrid.SelectedItem
    if (-not $app) { Say 'select a startup app first'; return }
    $word = 'on'; if ($app.Enabled) { $word = 'off' }
    if (-not (Confirm "Turn $word '$($app.Name)' at startup? You can switch it back here.")) { return }
    try { Set-StartupApp $app (-not $app.Enabled); Update-Speed } catch { ShowError $_.Exception.Message }
})

# --- Cleanup ---
function Update-Cleanup([string]$Message) {
    $script:cleanMessage = $Message
    Start-Work 'measuring junk' {
        foreach ($t in Get-CleanupTargets) {
            $bytes = Measure-CleanupTarget $t
            [pscustomobject]@{ Selected = $false; Name = $t.Name; Bytes = $bytes; Size = Format-Size $bytes; Target = $t }
        }
    } $null {
        param($r)
        $ui.CleanupGrid.ItemsSource = @($r)
        if ($script:cleanMessage) { Say $script:cleanMessage }
    }
}
$ui.ScanCleanup.Add_Click({ Update-Cleanup '' })
$ui.RunCleanup.Add_Click({
    $picked = @($ui.CleanupGrid.ItemsSource | Where-Object { $_.Selected })
    if (-not $picked) { Say 'scan, then tick what to clean'; return }
    $list = ($picked | ForEach-Object { "  $($_.Name): $($_.Size)" }) -join "`n"
    if (-not (Confirm "Permanently delete:`n`n$list`n`nContinue?")) { return }
    Start-Work 'cleaning' {
        param($targets)
        [long]$freed = 0; $failed = 0
        foreach ($t in $targets) { $r = Clear-CleanupTarget $t; $freed += $r.Freed; $failed += $r.Failed }
        "freed $(Format-Size $freed), skipped $failed files in use"
    } @($picked | ForEach-Object { $_.Target }) {
        param($r)
        Update-Cleanup $r[0]
    }
})

# --- Programs ---
$script:programs = @()
function Show-Programs {
    $text = $ui.Search.Text
    $ui.ProgramGrid.ItemsSource = @($script:programs | Where-Object { ([string]$_.Name).IndexOf($text, [StringComparison]::OrdinalIgnoreCase) -ge 0 })
}
function Update-Programs([string]$Message) {
    $script:programMessage = $Message
    Start-Work 'listing programs' { Get-InstalledPrograms } $null {
        param($r)
        $script:programs = @($r)
        Show-Programs
        Say "$($script:programs.Count) programs"
        if ($script:programMessage) { Say $script:programMessage }
    }
}
$ui.LoadPrograms.Add_Click({ Update-Programs })
$ui.Search.Add_TextChanged({ Show-Programs })
$ui.Uninstall.Add_Click({
    $program = $ui.ProgramGrid.SelectedItem
    if (-not $program) { Say 'select a program first'; return }
    if (-not (Confirm "Uninstall '$($program.Name)'?")) { return }
    $script:removed = $program
    Invoke-Protected "uninstall $($program.Name)" $program {
        param($program)
        Start-Work "uninstalling $($program.Name) (follow its own window)" {
            param($p)
            Uninstall-Program $p
            Find-Leftovers $p
        } $program {
            param($r)
            Show-Leftovers $r[-1]
            Update-Programs $script:leftoverMessage
        }
    }
})

# --- Leftovers ---
$script:removed = $null
function Show-Leftovers($Result) {
    $name = $script:removed.Name
    $ui.LeftoverGrid.ItemsSource = @($Result.Items)
    if ($Result.Installed) {
        $script:leftoverMessage = "$name is still installed. Finish its uninstaller, then use Scan again on the Leftovers tab."
    } elseif (@($Result.Items).Count) {
        $script:leftoverMessage = "$name left $(@($Result.Items).Count) items. Tick the ones to remove."
        $ui.Tabs.SelectedItem = $ui.LeftoverTab
    } else {
        $script:leftoverMessage = "$name removed. No leftovers found."
    }
    $ui.LeftoverTitle.Text = $script:leftoverMessage
}
$ui.RescanLeftovers.Add_Click({
    if (-not $script:removed) { Say 'uninstall a program first'; return }
    Start-Work 'looking for leftovers' { param($p) Find-Leftovers $p } $script:removed {
        param($r)
        Show-Leftovers $r[-1]
        Say $script:leftoverMessage
    }
})
$ui.RemoveLeftovers.Add_Click({
    $picked = @($ui.LeftoverGrid.ItemsSource | Where-Object { $_.Selected })
    if (-not $picked) { Say 'tick what to remove'; return }
    $list = ($picked | Select-Object -First 15 | ForEach-Object { "  $($_.Type): $($_.Path) $($_.Name)" }) -join "`n"
    if ($picked.Count -gt 15) { $list += "`n  ... and $($picked.Count - 15) more" }
    if (-not (Confirm "Remove these?`n`n$list`n`nFolders may hold your settings or saved files. They go to the Recycle Bin; registry entries are backed up first.")) { return }
    Invoke-Protected 'remove leftovers' $picked {
        param($picked)
        Start-Work 'removing leftovers' {
            param($items)
            # Stop services and tasks first so their files are free to remove.
            $order = 'Service', 'Scheduled task', 'Startup value', 'Shortcut', 'Folder', 'Registry key'
            foreach ($i in $items | Sort-Object { [array]::IndexOf($order, $_.Type) }) {
                $problem = ''
                try { Remove-Leftover $i } catch { $problem = $_.Exception.Message }
                [pscustomobject]@{ Key = "$($i.Type)|$($i.Path)|$($i.Name)"; Problem = $problem }
            }
        } $picked {
            param($r)
            $done = @($r | Where-Object { -not $_.Problem } | ForEach-Object { $_.Key })
            $ui.LeftoverGrid.ItemsSource = @($ui.LeftoverGrid.ItemsSource | Where-Object { $done -notcontains "$($_.Type)|$($_.Path)|$($_.Name)" })
            $failed = @($r | Where-Object { $_.Problem })
            Say "removed $($done.Count), failed $($failed.Count)"
            if ($failed) { ShowError (($failed | Select-Object -First 5 | ForEach-Object { $_.Problem }) -join "`n") }
        }
    }
})

# --- Large files ---
$ui.Folder.Text = [string]$env:USERPROFILE
$ui.Browse.Add_Click({
    $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
    if ($dialog.ShowDialog() -eq 'OK') { $ui.Folder.Text = $dialog.SelectedPath }
})
$ui.ScanLarge.Add_Click({
    $folder = $ui.Folder.Text.Trim()
    if ($folder -match '^[A-Za-z]:$') { $folder += '\' }
    if (-not $folder -or -not (Test-Path -LiteralPath $folder -PathType Container)) { Say 'choose an existing folder'; return }
    Start-Work "scanning $folder (a whole drive takes minutes)" {
        param($path)
        Get-LargeFiles $path
    } $folder {
        param($r)
        $ui.LargeGrid.ItemsSource = @($r)
        Say "$($r.Count) largest files"
    }
})
$ui.OpenLocation.Add_Click({
    $file = $ui.LargeGrid.SelectedItem
    if ($file) { Start-Process explorer.exe -ArgumentList "/select,`"$($file.Path)`"" }
})
$ui.Recycle.Add_Click({
    $file = $ui.LargeGrid.SelectedItem
    if (-not $file) { Say 'select a file first'; return }
    if (-not (Confirm "Send to Recycle Bin?`n`n$($file.Path)`n$($file.Size)")) { return }
    try {
        Remove-ToRecycleBin $file.Path
        $ui.LargeGrid.ItemsSource = @($ui.LargeGrid.ItemsSource | Where-Object { $_.Path -ne $file.Path })
        Say 'sent to Recycle Bin (empty it to free the space)'
    } catch { ShowError $_.Exception.Message }
})

# --- Network ---
$ui.CheckNetwork.Add_Click({
    Start-Work 'checking network' { Get-NetworkReport (Get-NetworkFacts) } $null {
        param($r)
        $ui.NetworkGrid.ItemsSource = @($r)
        $problems = @($r | Where-Object { $_.Status -eq 'Problem' }).Count
        $warnings = @($r | Where-Object { $_.Status -eq 'Warning' }).Count
        $ui.NetworkSummary.Text = "$problems problems, $warnings warnings"
    }
})

# --- Undo ---
function Update-Backups { $ui.BackupGrid.ItemsSource = @(Get-Backups) }
$ui.RefreshBackups.Add_Click({ Update-Backups })
$ui.RestoreBackup.Add_Click({
    $backup = $ui.BackupGrid.SelectedItem
    if (-not $backup) { Say 'select a backup first'; return }
    if (-not (Confirm "Restore this $($backup.Type) backup?`n`n$($backup.File)")) { return }
    try { Restore-Backup $backup; Say "restored $($backup.Name)" } catch { ShowError $_.Exception.Message }
})
$ui.OpenRecycleBin.Add_Click({ Start-Process explorer.exe 'shell:RecycleBinFolder' })
$ui.OpenRestore.Add_Click({ Start-Process rstrui.exe })
$ui.OpenLog.Add_Click({
    $log = Join-Path $env:LOCALAPPDATA 'Win11Tools\actions.log'
    if (Test-Path -LiteralPath $log) { Start-Process notepad.exe "`"$log`"" } else { Say 'nothing logged yet' }
})
$ui.Tabs.Add_SelectionChanged({
    if ($_.Source -eq $ui.Tabs -and $ui.Tabs.SelectedItem -eq $ui.UndoTab) { Update-Backups }
})

$window.Add_ContentRendered({
    Update-Speed
    if ($env:WIN11TOOLS_SMOKE) {
        # Close once the first load has finished, after showing every tab.
        $closer = New-Object Windows.Threading.DispatcherTimer
        $closer.Interval = [TimeSpan]::FromSeconds(3)
        $closer.Add_Tick({
            if ($script:job) { return }
            foreach ($tab in $ui.Tabs.Items) { $ui.Tabs.SelectedItem = $tab; $window.UpdateLayout() }
            Write-Host "window ok, $(@($ui.ProcessGrid.ItemsSource).Count) processes listed"
            $window.Close()
        })
        $closer.Start()
    }
})
$null = $window.ShowDialog()
