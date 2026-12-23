# Shared by the installer and uninstaller. Uses nothing else, so it runs before any other file is trusted.

$script:InstallName = 'Win11Tools'

function Get-PackageFiles([string]$Root) {
    'Install.bat', 'Win11Tools.bat', 'README.md', 'PRIVACY.md'
    Get-ChildItem -LiteralPath (Join-Path $Root 'src') -File | Sort-Object Name | ForEach-Object { "src/$($_.Name)" }
}

function Write-Manifest([string]$Root, [string[]]$Files) {
    $lines = foreach ($f in $Files) { "$((Get-FileHash -LiteralPath (Join-Path $Root $f) -Algorithm SHA256).Hash)  $f" }
    Set-Content -LiteralPath (Join-Path $Root 'files.sha256') -Value $lines -Encoding Ascii
}

# Names of files that are missing or differ from files.sha256.
function Get-BadFiles([string]$Root) {
    $list = Join-Path $Root 'files.sha256'
    if (-not (Test-Path -LiteralPath $list)) { return 'files.sha256' }
    foreach ($line in Get-Content -LiteralPath $list) {
        $hash, $name = $line -split '  ', 2
        $path = Join-Path $Root $name
        if (-not (Test-Path -LiteralPath $path) -or (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ne $hash) { $name }
    }
}

function Get-InstallChecks($Facts) {
    function check($name, $passed, $detail) { [pscustomobject]@{ Name = $name; Passed = [bool]$passed; Detail = $detail } }
    check 'Windows 10 (1809+) or 11' ($Facts.Build -ge 17763) "build $($Facts.Build)"
    check 'PowerShell 5.1 or newer' ($Facts.PowerShell -ge [version]'5.1') "version $($Facts.PowerShell)"
    check 'Administrator' $Facts.Admin ''
    check 'Free disk space (50 MB)' ($Facts.FreeBytes -ge 50MB) ''
    $bad = @($Facts.BadFiles)
    check 'Files complete and unchanged' (-not $bad.Count) ($bad -join ', ')
}

function Get-InstallPaths {
    @{
        Folder = Join-Path $env:ProgramFiles $script:InstallName
        Shortcuts = @(
            (Join-Path ([Environment]::GetFolderPath('CommonDesktopDirectory')) 'Win 11 Tools.lnk'),
            (Join-Path ([Environment]::GetFolderPath('CommonPrograms')) 'Win 11 Tools.lnk'))
        Key = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\$($script:InstallName)"
    }
}
