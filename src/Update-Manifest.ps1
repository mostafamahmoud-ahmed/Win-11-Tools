# Developer step: rewrite files.sha256 after changing any shipped file.
. (Join-Path $PSScriptRoot 'Setup.ps1')
$root = Split-Path $PSScriptRoot -Parent
Write-Manifest $root (Get-PackageFiles $root)
