# PC health score and report. Dot-sourced by Core.psm1.

function Get-HealthScore($Facts) {
    $items = @()
    function item($check, $points, $found, $advice) {
        if (-not $points) { $advice = '' }
        [pscustomobject]@{ Check = $check; Points = $points; Found = $found; Advice = $advice }
    }
    $p = 0; if ($Facts.DiskFreePercent -lt 10) { $p = 25 } elseif ($Facts.DiskFreePercent -lt 20) { $p = 10 }
    $items += item 'Free disk space' $p "$($Facts.DiskFreePercent)% free" 'Use Cleanup and Large files.'
    $p = 0; if ($Facts.JunkBytes -gt 5GB) { $p = 15 } elseif ($Facts.JunkBytes -gt 1GB) { $p = 8 }
    $items += item 'Junk files' $p (Format-Size $Facts.JunkBytes) 'Run Cleanup.'
    $p = 0; if ($Facts.StartupCount -gt 15) { $p = 15 } elseif ($Facts.StartupCount -gt 8) { $p = 8 }
    $items += item 'Startup apps' $p "$($Facts.StartupCount) turned on" 'Turn off apps you do not need on the Speed tab.'
    $p = 0; if ($Facts.RamUsedPercent -gt 85) { $p = 15 } elseif ($Facts.RamUsedPercent -gt 75) { $p = 5 }
    $items += item 'Memory in use' $p "$($Facts.RamUsedPercent)%" 'Close heavy apps, or add RAM.'
    $bad = @($Facts.BadDisks)
    $p = 0; $found = 'Healthy'; if ($bad.Count) { $p = 40; $found = $bad -join ', ' }
    $items += item 'Disk health' $p $found 'Back up your files now and replace the disk.'
    $p = 0; if ($Facts.UptimeDays -gt 14) { $p = 5 }
    $items += item 'Days since restart' $p "$($Facts.UptimeDays)" 'Restart the PC.'
    $p = 0; $found = 'No'; if ($Facts.RebootPending) { $p = 5; $found = 'Yes' }
    $items += item 'Restart waiting' $p $found 'Restart to finish updates.'
    $score = 100
    foreach ($i in $items) { $score -= $i.Points }
    [pscustomobject]@{ Score = [math]::Max(0, $score); Items = $items }
}

# WPF dash lengths are counted in stroke widths.
function Get-RingDash([int]$Score, [double]$Diameter, [double]$Thickness) {
    [math]::Min(100, [math]::Max(0, $Score)) / 100 * [math]::PI * ($Diameter - $Thickness) / $Thickness
}

function Get-HealthFacts {
    $os = Get-CimInstance Win32_OperatingSystem
    $disk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$($env:SystemDrive)'"
    [long]$junk = 0
    foreach ($t in Get-CleanupTargets) { $junk += Measure-CleanupTarget $t }
    $bad = @(Get-PhysicalDisk -ErrorAction SilentlyContinue | Where-Object { $_.HealthStatus -ne 'Healthy' } |
        ForEach-Object { "$($_.FriendlyName): $($_.HealthStatus)" })
    @{
        Computer = $env:COMPUTERNAME
        System = "$($os.Caption -replace '^Microsoft ', ''), build $($os.BuildNumber)"
        CpuPercent = [int](Get-CimInstance Win32_Processor | Measure-Object LoadPercentage -Average).Average
        RamUsed = Format-Size (($os.TotalVisibleMemorySize - $os.FreePhysicalMemory) * 1KB)
        RamTotal = Format-Size ($os.TotalVisibleMemorySize * 1KB)
        DiskFree = Format-Size $disk.FreeSpace
        DiskSize = Format-Size $disk.Size
        DiskFreePercent = [int](100 * $disk.FreeSpace / $disk.Size)
        JunkBytes = $junk
        StartupCount = @(Get-StartupApps | Where-Object { $_.Enabled }).Count
        RamUsedPercent = [int](100 - 100 * $os.FreePhysicalMemory / $os.TotalVisibleMemorySize)
        BadDisks = $bad
        UptimeDays = [int]((Get-Date) - $os.LastBootUpTime).TotalDays
        RebootPending = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')
    }
}

function ConvertTo-HealthHtml($Health, [string]$Computer) {
    function enc($s) { [Net.WebUtility]::HtmlEncode([string]$s) }
    $rows = foreach ($i in $Health.Items) { "<tr><td>$(enc $i.Check)</td><td>$(enc $i.Found)</td><td>-$($i.Points)</td><td>$(enc $i.Advice)</td></tr>" }
    @"
<!DOCTYPE html><html><head><meta charset="utf-8"><title>PC health</title>
<style>body{font-family:monospace;background:#300A24;color:#eee;padding:24px}td,th{border:1px solid #5E2750;padding:6px 12px;text-align:left}table{border-collapse:collapse}h1{color:#8AE234}</style></head><body>
<h1>$(enc $Computer): $($Health.Score) / 100</h1><p>$(Get-Date -Format 'yyyy-MM-dd HH:mm')</p>
<table><tr><th>Check</th><th>Found</th><th>Points</th><th>Advice</th></tr>$($rows -join '')</table></body></html>
"@
}

# Returns the previous score (or $null) and remembers the new one.
function Save-HealthScore([int]$Score) {
    $file = Join-Path $env:LOCALAPPDATA 'Win11Tools\health.log'
    [IO.Directory]::CreateDirectory((Split-Path $file -Parent)) | Out-Null
    $previous = $null
    $last = Get-Content -LiteralPath $file -ErrorAction SilentlyContinue | Select-Object -Last 1
    if ($last -match '\s(\d+)$') { $previous = [int]$Matches[1] }
    Add-Content -LiteralPath $file -Value "$(Get-Date -Format 's') $Score"
    $previous
}
