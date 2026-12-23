# Restore points and undo. Dot-sourced by Core.psm1.

function Get-RestoreResult([int]$Before, [int]$After, $LastTime, [datetime]$Now) {
    if ($After -gt $Before) { return 'Created' }
    # Windows makes at most one restore point a day; a recent one still protects.
    if ($LastTime -and ($Now - $LastTime).TotalHours -lt 24) { return 'Recent' }
    'Unavailable'
}

function New-SafetyPoint([string]$Reason) {
    try {
        $last = { Get-ComputerRestorePoint -ErrorAction Stop | Sort-Object SequenceNumber | Select-Object -Last 1 }
        $before = & $last
        Checkpoint-Computer -Description "Win 11 Tools: $Reason" -RestorePointType MODIFY_SETTINGS -ErrorAction Stop -WarningAction SilentlyContinue
        $after = & $last
        $time = $null
        if ($after) { $time = [Management.ManagementDateTimeConverter]::ToDateTime($after.CreationTime) }
        $result = Get-RestoreResult ([int]$before.SequenceNumber) ([int]$after.SequenceNumber) $time (Get-Date)
    } catch { $result = 'Unavailable' }
    Write-ActionLog "Restore point before '$Reason': $result"
    $result
}

function Get-BackupFolder { Join-Path $env:LOCALAPPDATA 'Win11Tools\backups' }

function Get-Backups([string]$Folder = (Get-BackupFolder)) {
    Get-ChildItem -LiteralPath $Folder -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match '^(\d{8}-\d{6})-\d{3}-(.+)\.(reg|xml)$' } |
        Sort-Object Name -Descending | ForEach-Object {
            $null = $_.Name -match '^(\d{8}-\d{6})-\d{3}-(.+)\.(reg|xml)$'
            $type = 'Registry'; if ($Matches[3] -eq 'xml') { $type = 'Scheduled task' }
            $when = [datetime]::ParseExact($Matches[1], 'yyyyMMdd-HHmmss', [Globalization.CultureInfo]::InvariantCulture)
            [pscustomobject]@{ When = $when.ToString('yyyy-MM-dd HH:mm', [Globalization.CultureInfo]::InvariantCulture); Type = $type; Name = $Matches[2]; File = $_.FullName }
        }
}

function Get-TaskIdentity([string]$Xml) {
    $uri = [string]([xml]$Xml).Task.RegistrationInfo.URI
    $cut = $uri.LastIndexOf('\')
    if ($cut -lt 0) { throw 'The task backup has no task name' }
    [pscustomobject]@{ Path = $uri.Substring(0, $cut + 1); Name = $uri.Substring($cut + 1) }
}

function Restore-Backup($Item, [string]$Folder = (Get-BackupFolder)) {
    if ((Split-Path (Get-FullPath $Item.File) -Parent) -ne (Get-FullPath $Folder)) { throw "'$($Item.File)' is not a backup of this tool" }
    if ($Item.Type -eq 'Registry') {
        $ErrorActionPreference = 'Continue'
        & reg.exe import $Item.File 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'Windows could not import the registry backup' }
    } else {
        $xml = Get-Content -LiteralPath $Item.File -Raw
        $task = Get-TaskIdentity $xml
        Register-ScheduledTask -TaskPath $task.Path -TaskName $task.Name -Xml $xml -ErrorAction Stop | Out-Null
    }
    Write-ActionLog "Restored backup $($Item.File)"
}
