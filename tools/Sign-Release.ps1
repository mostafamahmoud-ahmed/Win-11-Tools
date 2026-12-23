# Signs the PowerShell files with your code-signing certificate, then rewrites files.sha256.
param([string]$Thumbprint, [string]$TimestampServer = 'http://timestamp.digicert.com')
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$certs = @(Get-ChildItem Cert:\CurrentUser\My -CodeSigningCert)
if ($Thumbprint) { $certs = @($certs | Where-Object { $_.Thumbprint -eq $Thumbprint }) }
if ($certs.Count -ne 1) { throw "Found $($certs.Count) code-signing certificates. Pass -Thumbprint to pick one." }
foreach ($file in Get-ChildItem (Join-Path $root 'src') -File | Where-Object { $_.Extension -in '.ps1', '.psm1' }) {
    $result = Set-AuthenticodeSignature -FilePath $file.FullName -Certificate $certs[0] -TimestampServer $TimestampServer -HashAlgorithm SHA256
    if ($result.Status -ne 'Valid') { throw "$($file.Name): $($result.StatusMessage)" }
}
& (Join-Path $root 'src\Update-Manifest.ps1')
Write-Host 'Signed and file list updated.'
