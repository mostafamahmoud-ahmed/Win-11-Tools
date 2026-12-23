# Window for Win 11 Tools. Start it with Win11Tools.bat (asks for admin).
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, System.Windows.Forms
$module = Join-Path $PSScriptRoot 'Core.psm1'
Import-Module $module -Force

[xml]$xaml = Get-Content -Raw (Join-Path $PSScriptRoot 'ui.xaml')
$language = Get-Language
$script:words = Get-Translations $language
function T([string]$Text) { if ($script:words.ContainsKey($Text)) { $script:words[$Text] } else { $Text } }
foreach ($attribute in @(Get-XamlTexts $xaml)) { $attribute.Value = T $attribute.Value }
if ($language -eq 'ar') { $xaml.DocumentElement.SetAttribute('FlowDirection', 'RightToLeft') }
# Own taskbar identity and a dark title bar. Cosmetic, so failures are ignored.
try {
    Add-Type -Namespace W11 -Name Native -MemberDefinition '[DllImport("shell32.dll")] public static extern int SetCurrentProcessExplicitAppUserModelID([MarshalAs(UnmanagedType.LPWStr)] string id); [DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(System.IntPtr hwnd, int attribute, ref int value, int size);'
    $null = [W11.Native]::SetCurrentProcessExplicitAppUserModelID('Win11Tools.App')
} catch { }
$window = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
$window.Icon = [Windows.Media.Imaging.BitmapFrame]::Create([Uri](Join-Path $PSScriptRoot 'app.ico'))
$window.Add_SourceInitialized({
    try {
        $on = 1
        $handle = (New-Object Windows.Interop.WindowInteropHelper $window).Handle
        $null = [W11.Native]::DwmSetWindowAttribute($handle, 20, [ref]$on, 4)
    } catch { }
})
$ui = @{}
foreach ($node in $xaml.SelectNodes('//*')) {
    $name = $node.GetAttribute('Name', 'http://schemas.microsoft.com/winfx/2006/xaml')
    if ($name -and $window.FindName($name)) { $ui[$name] = $window.FindName($name) }
}

$boxOptions = [Windows.MessageBoxOptions]::None
if ($language -eq 'ar') { $boxOptions = [Windows.MessageBoxOptions]'RtlReading, RightAlign' }
function Say($Text) { $ui.Status.Text = "`$ $Text" }
function Confirm($Text) { [Windows.MessageBox]::Show($window, $Text, (T 'Please confirm'), 'YesNo', 'Warning', 'No', $boxOptions) -eq 'Yes' }
function ShowError($Text) {
    Say "error: $Text"
    # Automated test run: report and stop instead of waiting at a message box.
    if ($env:WIN11TOOLS_SMOKE) { [Console]::Error.WriteLine("error: $Text"); [Environment]::Exit(1) }
    [Windows.MessageBox]::Show($window, "$Text", (T 'Something went wrong'), 'OK', 'Error', 'OK', $boxOptions) | Out-Null
}

function Set-Busy([bool]$Busy, [bool]$CanCancel) {
    $ui.Tabs.IsEnabled = -not $Busy
    $ui.LanguageButton.IsEnabled = -not $Busy
    $ui.Progress.Visibility = if ($Busy) { 'Visible' } else { 'Collapsed' }
    $ui.CancelButton.Visibility = if ($Busy -and $CanCancel) { 'Visible' } else { 'Collapsed' }
}
$ui.CancelButton.Add_Click({
    if (-not $script:job) { return }
    $script:job.Cancelled = $true
    $null = $script:job.Ps.BeginStop($null, $null)
})

# One background job at a time, so the window never freezes.
$script:job = $null
$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(150)
function Start-Work([string]$Message, [scriptblock]$Work, $Argument, [scriptblock]$Done, [switch]$CanCancel) {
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
    $script:job = @{ Ps = $ps; Space = $space; Handle = $ps.BeginInvoke(); Done = $Done; Cancelled = $false }
    Set-Busy $true ([bool]$CanCancel)
    Say "$Message ..."
    $timer.Start()
}
$timer.Add_Tick({
    if (-not $script:job -or -not $script:job.Handle.IsCompleted) { return }
    $timer.Stop()
    $finished = $script:job
    $script:job = $null
    Set-Busy $false $false
    try {
        if ($finished.Cancelled) { Say (T 'cancelled') }
        else {
            $result = @($finished.Ps.EndInvoke($finished.Handle))
            Say (T 'done')
            & $finished.Done $result
        }
    } catch { ShowError $_.Exception.Message }
    finally { $finished.Ps.Dispose(); $finished.Space.Dispose() }
})

# Makes a restore point, then runs $Action with $Argument.
function Invoke-Protected([string]$Reason, $Argument, [scriptblock]$Action) {
    $script:protected = @{ Argument = $Argument; Action = $Action }
    Start-Work (T 'creating a restore point') { param($r) New-SafetyPoint $r } $Reason {
        param($r)
        if ($r[-1] -eq 'Unavailable' -and -not (Confirm (T 'Windows could not create a restore point. Continue without it?'))) {
            Say (T 'cancelled'); return
        }
        & $script:protected.Action $script:protected.Argument
    }
}

# --- Speed ---
function Update-Speed {
    Start-Work (T 'reading system') {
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
    if (-not $app) { Say (T 'select a startup app first'); return }
    $question = T 'Turn on ''{0}'' at startup?'
    if ($app.Enabled) { $question = T 'Turn off ''{0}'' at startup? You can switch it back here.' }
    if (-not (Confirm ($question -f $app.Name))) { return }
    try { Set-StartupApp $app (-not $app.Enabled); Update-Speed } catch { ShowError $_.Exception.Message }
})

# --- Cleanup ---
function Update-Cleanup([string]$Message) {
    $script:cleanMessage = $Message
    Start-Work (T 'measuring junk') {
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
    if (-not $picked) { Say (T 'scan, then tick what to clean'); return }
    $list = ($picked | ForEach-Object { "  $($_.Name): $($_.Size)" }) -join "`n"
    if (-not (Confirm ((T 'Permanently delete these?') + "`n`n$list"))) { return }
    Start-Work (T 'cleaning') {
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
    Start-Work (T 'listing programs') { Get-InstalledPrograms } $null {
        param($r)
        $script:programs = @($r)
        Show-Programs
        Say ((T '{0} programs') -f $script:programs.Count)
        if ($script:programMessage) { Say $script:programMessage }
    }
}
$ui.LoadPrograms.Add_Click({ Update-Programs })
$ui.Search.Add_TextChanged({ Show-Programs })
$ui.Uninstall.Add_Click({
    $program = $ui.ProgramGrid.SelectedItem
    if (-not $program) { Say (T 'select a program first'); return }
    if (-not (Confirm ((T 'Uninstall ''{0}''?') -f $program.Name))) { return }
    $script:removed = $program
    Invoke-Protected "uninstall $($program.Name)" $program {
        param($program)
        Start-Work ((T 'uninstalling {0} (follow its own window)') -f $program.Name) {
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
        $script:leftoverMessage = (T '{0} is still installed. Finish its uninstaller, then use Scan again.') -f $name
    } elseif (@($Result.Items).Count) {
        $script:leftoverMessage = (T '{0} left {1} items. Tick the ones to remove.') -f $name, @($Result.Items).Count
        $ui.Tabs.SelectedItem = $ui.LeftoverTab
    } else {
        $script:leftoverMessage = (T '{0} removed. No leftovers found.') -f $name
    }
    $ui.LeftoverTitle.Text = $script:leftoverMessage
}
$ui.RescanLeftovers.Add_Click({
    if (-not $script:removed) { Say (T 'uninstall a program first'); return }
    Start-Work (T 'looking for leftovers') { param($p) Find-Leftovers $p } $script:removed {
        param($r)
        Show-Leftovers $r[-1]
        Say $script:leftoverMessage
    }
})
$ui.RemoveLeftovers.Add_Click({
    $picked = @($ui.LeftoverGrid.ItemsSource | Where-Object { $_.Selected })
    if (-not $picked) { Say (T 'tick what to remove'); return }
    $list = ($picked | Select-Object -First 15 | ForEach-Object { "  $($_.Type): $($_.Path) $($_.Name)" }) -join "`n"
    if ($picked.Count -gt 15) { $list += "`n  ... +$($picked.Count - 15)" }
    if (-not (Confirm ((T 'Remove these? Folders may hold your settings or saved files. They go to the Recycle Bin; registry entries are backed up first.') + "`n`n$list"))) { return }
    Invoke-Protected 'remove leftovers' $picked {
        param($picked)
        Start-Work (T 'removing leftovers') {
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
            Say ((T 'removed {0}, failed {1}') -f $done.Count, $failed.Count)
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
$script:duplicates = $false
function Get-ScanFolder {
    $folder = $ui.Folder.Text.Trim()
    if ($folder -match '^[A-Za-z]:$') { $folder += '\' }
    if ($folder -and (Test-Path -LiteralPath $folder -PathType Container)) { return $folder }
    Say (T 'choose an existing folder')
}
function Start-FileScan([scriptblock]$Work, [bool]$Duplicates) {
    $folder = Get-ScanFolder
    if (-not $folder) { return }
    $script:duplicates = $Duplicates
    Start-Work ((T 'scanning {0} (a whole drive takes minutes)') -f $folder) $Work $folder {
        param($r)
        $ui.LargeGrid.ItemsSource = @($r)
        Say ((T '{0} results') -f $r.Count)
    } -CanCancel
}
$ui.ScanLarge.Add_Click({ Start-FileScan { param($path) Get-LargeFiles $path } $false })
$ui.FolderSizes.Add_Click({ Start-FileScan { param($path) Get-FolderSizes $path } $false })
$ui.FindDuplicates.Add_Click({ Start-FileScan { param($path) Get-DuplicateFiles $path } $true })
$ui.OpenFolder.Add_Click({
    $item = $ui.LargeGrid.SelectedItem
    if (-not $item -or -not (Test-Path -LiteralPath $item.Path -PathType Container)) { Say (T 'run Folder sizes and select a folder'); return }
    $ui.Folder.Text = $item.Path
    Start-FileScan { param($path) Get-FolderSizes $path } $false
})
$ui.OpenLocation.Add_Click({
    $file = $ui.LargeGrid.SelectedItem
    if ($file) { Start-Process explorer.exe -ArgumentList "/select,`"$($file.Path)`"" }
})
$ui.Recycle.Add_Click({
    $file = $ui.LargeGrid.SelectedItem
    if (-not $file) { Say (T 'select a file first'); return }
    if (Test-Path -LiteralPath $file.Path -PathType Container) { Say (T 'folders cannot be removed here; look inside it'); return }
    if (-not (Confirm ((T 'Send to Recycle Bin?') + "`n`n$($file.Path)`n$($file.Size)"))) { return }
    try {
        Remove-ToRecycleBin $file.Path
        $left = @($ui.LargeGrid.ItemsSource | Where-Object { $_.Path -ne $file.Path })
        # The last copy of a duplicate leaves the list, so it cannot be removed by mistake.
        if ($script:duplicates) { $left = @($left | Group-Object Group | Where-Object { $_.Count -gt 1 } | ForEach-Object { $_.Group }) }
        $ui.LargeGrid.ItemsSource = $left
        Say (T 'sent to Recycle Bin (empty it to free the space)')
    } catch { ShowError $_.Exception.Message }
})

# --- Network ---
$ui.CheckNetwork.Add_Click({
    Start-Work (T 'checking network') { Get-NetworkReport (Get-NetworkFacts) } $null {
        param($r)
        $ui.NetworkGrid.ItemsSource = @($r)
        $problems = @($r | Where-Object { $_.Status -eq 'Problem' }).Count
        $warnings = @($r | Where-Object { $_.Status -eq 'Warning' }).Count
        $ui.NetworkSummary.Text = (T '{0} problems, {1} warnings') -f $problems, $warnings
    } -CanCancel
})

# --- Undo ---
function Update-Backups { $ui.BackupGrid.ItemsSource = @(Get-Backups) }
$ui.RefreshBackups.Add_Click({ Update-Backups })
$ui.RestoreBackup.Add_Click({
    $backup = $ui.BackupGrid.SelectedItem
    if (-not $backup) { Say (T 'select a backup first'); return }
    if (-not (Confirm ((T 'Restore this backup?') + "`n`n$($backup.File)"))) { return }
    try { Restore-Backup $backup; Say ((T 'restored {0}') -f $backup.Name) } catch { ShowError $_.Exception.Message }
})
$ui.OpenRecycleBin.Add_Click({ Start-Process explorer.exe 'shell:RecycleBinFolder' })
$ui.OpenRestore.Add_Click({ Start-Process rstrui.exe })
$ui.OpenLog.Add_Click({
    $log = Join-Path $env:LOCALAPPDATA 'Win11Tools\actions.log'
    if (Test-Path -LiteralPath $log) { Start-Process notepad.exe "`"$log`"" } else { Say (T 'nothing logged yet') }
})
$ui.Tabs.Add_SelectionChanged({
    if ($_.Source -ne $ui.Tabs) { return }
    if ($ui.Tabs.SelectedItem -eq $ui.UndoTab) { Update-Backups }
    # The Speed page fills itself the first time it is opened.
    if ($ui.Tabs.SelectedItem -eq $ui.SpeedTab -and -not $ui.ProcessGrid.ItemsSource -and -not $env:WIN11TOOLS_SMOKE) { Update-Speed }
})

. (Join-Path $PSScriptRoot 'Ui.Extras.ps1')

function Save-Screenshot([string]$File) {
    $window.UpdateLayout()
    $content = $window.Content
    $width = [int]$content.ActualWidth + 28; $height = [int]$content.ActualHeight + 28
    $visual = New-Object Windows.Media.DrawingVisual
    $draw = $visual.RenderOpen()
    $draw.DrawRectangle($window.Background, $null, (New-Object Windows.Rect 0, 0, $width, $height))
    $draw.DrawRectangle((New-Object Windows.Media.VisualBrush $content), $null, (New-Object Windows.Rect 14, 14, ($width - 28), ($height - 28)))
    $draw.Close()
    $bitmap = New-Object Windows.Media.Imaging.RenderTargetBitmap $width, $height, 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
    $bitmap.Render($visual)
    $png = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $png.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
    $stream = [IO.File]::Create($File)
    try { $png.Save($stream) } finally { $stream.Close() }
}

$window.Add_ContentRendered({
    Update-Home
    if ($env:WIN11TOOLS_SMOKE) {
        # Close once the first load has finished, after showing every tab.
        $closer = New-Object Windows.Threading.DispatcherTimer
        $closer.Interval = [TimeSpan]::FromSeconds(3)
        $closer.Add_Tick({
            if ($script:job) { return }
            $closer.Stop()
            if ($env:WIN11TOOLS_SHOT) { Save-Screenshot (Join-Path $env:WIN11TOOLS_SHOT "home-$language.png") }
            foreach ($tab in $ui.Tabs.Items) { $ui.Tabs.SelectedItem = $tab; $window.UpdateLayout() }
            if ($env:WIN11TOOLS_SHOT) { $ui.Tabs.SelectedItem = $ui.CleanupTab; Save-Screenshot (Join-Path $env:WIN11TOOLS_SHOT "cleanup-$language.png") }
            Write-Host "window ok, score $($ui.HomeScore.Text)"
            $window.Close()
        })
        $closer.Start()
    }
})
$null = $window.ShowDialog()
