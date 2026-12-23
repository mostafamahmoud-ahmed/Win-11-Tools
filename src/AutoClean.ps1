# Run weekly by the scheduled task: deletes your temp files older than 7 days.
Import-Module (Join-Path $PSScriptRoot 'Core.psm1')
if (Test-SafeCleanPath $env:TEMP) { Clear-Folder $env:TEMP -OlderThanDays 7 | Out-Null }
