# Arabic interface. Texts live in lang.ar.json (UTF-8); the English text is the key. Dot-sourced by Core.psm1.

function Get-Translations([string]$Language) {
    $table = New-Object System.Collections.Hashtable ([StringComparer]::Ordinal)
    $file = Join-Path $PSScriptRoot "lang.$Language.json"
    if (Test-Path -LiteralPath $file) {
        foreach ($pair in (Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json)) { $table[$pair[0]] = $pair[1] }
    }
    $table
}

# Visible attributes of the window.
function Get-XamlTexts([xml]$Xaml) {
    foreach ($node in $Xaml.SelectNodes('//*')) {
        foreach ($a in @($node.Attributes)) {
            if ($a.Name -in 'Content', 'Header', 'Text', 'ToolTip' -and $a.Value -and $a.Value -notmatch '^\{' -and $a.Value -match '[A-Za-z]{2}') { $a }
        }
    }
}

function Get-LanguageFile { Join-Path $env:LOCALAPPDATA 'Win11Tools\language.txt' }

function Get-Language {
    if ($env:WIN11TOOLS_LANG) { return $env:WIN11TOOLS_LANG }
    $saved = Get-Content -LiteralPath (Get-LanguageFile) -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($saved) { return $saved }
    if ((Get-UICulture).TwoLetterISOLanguageName -eq 'ar') { 'ar' } else { 'en' }
}

function Set-Language([string]$Language) {
    [IO.Directory]::CreateDirectory((Split-Path (Get-LanguageFile) -Parent)) | Out-Null
    Set-Content -LiteralPath (Get-LanguageFile) -Value $Language
}
