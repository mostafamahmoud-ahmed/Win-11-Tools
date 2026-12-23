# Writes a health report without opening the window. For checking many PCs:
# powershell -ExecutionPolicy Bypass -File src\Report.ps1 -Path report.html
param([Parameter(Mandatory = $true)][string]$Path)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'Core.psm1')
ConvertTo-HealthHtml (Get-HealthScore (Get-HealthFacts)) $env:COMPUTERNAME | Set-Content -LiteralPath $Path -Encoding UTF8
