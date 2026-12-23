# Health, auto-clean, install tracking, network fixes, updates and language. Dot-sourced by Win11Tools.ps1.

# --- Health ---
$script:health = $null
$ui.CheckHealth.Add_Click({
    Start-Work (T 'checking health') {
        $h = Get-HealthScore (Get-HealthFacts)
        @{ Health = $h; Previous = Save-HealthScore $h.Score }
    } $null {
        param($r)
        $script:health = $r[0].Health
        $text = "$($script:health.Score) / 100"
        if ($null -ne $r[0].Previous) { $text += '   ' + ((T 'last time {0}') -f $r[0].Previous) }
        $ui.Score.Text = $text
        $ui.HealthGrid.ItemsSource = @($script:health.Items)
    } -CanCancel
})
$ui.SaveReport.Add_Click({
    if (-not $script:health) { Say (T 'check health first'); return }
    $dialog = New-Object Microsoft.Win32.SaveFileDialog
    $dialog.Filter = 'HTML|*.html'
    $dialog.FileName = "health-$env:COMPUTERNAME-$(Get-Date -Format 'yyyyMMdd').html"
    if (-not $dialog.ShowDialog()) { return }
    try {
        ConvertTo-HealthHtml $script:health $env:COMPUTERNAME | Set-Content -LiteralPath $dialog.FileName -Encoding UTF8
        Start-Process $dialog.FileName
    } catch { ShowError $_.Exception.Message }
})

# --- Weekly auto-clean ---
$ui.AutoClean.Add_Click({
    try {
        $on = Test-AutoClean
        $question = T 'Every Sunday, delete your temp files older than 7 days? Keep this tool in the same folder.'
        if ($on) { $question = T 'Weekly auto-clean is on. Turn it off?' }
        if (-not (Confirm $question)) { return }
        Set-AutoClean (-not $on)
        Say (T 'done')
    } catch { ShowError $_.Exception.Message }
})

# --- Install tracking ---
function Update-Tracked { $ui.TrackedList.ItemsSource = @(Get-TrackedInstalls) }
Update-Tracked
$ui.TrackInstall.Add_Click({
    $dialog = New-Object Microsoft.Win32.OpenFileDialog
    $dialog.Filter = 'Installer|*.exe;*.msi'
    if (-not $dialog.ShowDialog()) { return }
    $signature = Get-AuthenticodeSignature -LiteralPath $dialog.FileName
    $signer = T 'NOT SIGNED'
    if ($signature.Status -eq 'Valid') { $signer = $signature.SignerCertificate.Subject }
    $question = (T 'Run this installer and record what it adds? Close other programs first.') + "`n`n$($dialog.FileName)`n$signer"
    if (-not (Confirm $question)) { return }
    Start-Work (T 'recording the install (follow the installer window)') { param($file) Install-Tracked $file } $dialog.FileName {
        param($r)
        Update-Tracked
        Say ((T 'recorded {0} items') -f $r[-1])
    }
})
$ui.ShowTracked.Add_Click({
    $record = $ui.TrackedList.SelectedItem
    if (-not $record) { Say (T 'choose a recorded install first'); return }
    Start-Work (T 'looking for leftovers') { param($file) Get-TrackedItems $file } $record.File {
        param($r)
        $ui.LeftoverGrid.ItemsSource = @($r)
        $ui.LeftoverTitle.Text = T 'Added by this install and still present. Uninstall the program first. Other apps may have added some of these, so check before ticking.'
    } -CanCancel
})

# --- Network fixes ---
function Start-NetworkFix([string]$Fix, [string]$Question) {
    if (-not (Confirm $Question)) { return }
    Start-Work (T 'fixing network') { param($f) Repair-Network $f } $Fix { param($r) Say (T 'done') }
}
$ui.FlushDns.Add_Click({ Start-NetworkFix 'dns' (T 'Clear the DNS cache?') })
$ui.RenewIp.Add_Click({ Start-NetworkFix 'ip' (T 'Get a new IP address? The network drops for a few seconds. Do not do this over remote desktop.') })
$ui.ResetStack.Add_Click({ Start-NetworkFix 'winsock' (T 'Reset the Windows network stack? Restart the PC afterwards. VPN software may need reinstalling.') })

# --- Updates ---
function Update-AppList {
    Start-Work (T 'checking for updates') { Get-AppUpdates } $null {
        param($r)
        $ui.UpdateGrid.ItemsSource = @($r)
        Say ((T '{0} results') -f $r.Count)
    } -CanCancel
}
$ui.CheckUpdates.Add_Click({
    if (Confirm (T 'This uses Windows winget and accepts its source terms. Continue?')) { Update-AppList }
})
$ui.UpdateApp.Add_Click({
    $app = $ui.UpdateGrid.SelectedItem
    if (-not $app) { Say (T 'select an app first'); return }
    if (-not $app.Id) { Say (T 'update this one with winget yourself; its id is cut off'); return }
    if (-not (Confirm ((T 'Update ''{0}''?') -f $app.Name))) { return }
    Start-Work ((T 'updating {0}') -f $app.Name) { param($id) Update-App $id } $app.Id { param($r) Update-AppList }
})

# --- Language ---
$ui.LanguageButton.Add_Click({
    $next = 'ar'; if ($language -eq 'ar') { $next = 'en' }
    Set-Language $next
    Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -File `"$(Join-Path $PSScriptRoot 'Win11Tools.ps1')`""
    $window.Close()
})
