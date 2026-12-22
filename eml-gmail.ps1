#Requires -Version 5.1
# eml-gmail.ps1 — otwiera plik .eml / .msg jako lokalny podgląd HTML
#
# Instalacja:
#   powershell -ExecutionPolicy Bypass -File setup-windows-admin.ps1
#
# Użycie:
#   powershell -File eml-gmail.ps1 C:\Pobrane\wiadomosc.eml
#   powershell -File eml-gmail.ps1 C:\Pobrane\wiadomosc.msg

param(
    [Parameter(Mandatory=$true, Position=0)]
    [string]$EmlFile
)

$TEMPLATE    = Join-Path $PSScriptRoot "index.html"
$MAX_SIZE_MB = 50

# ── Sprawdzenie pliku ──
if (-not (Test-Path -LiteralPath $EmlFile)) {
    Write-Error "Błąd: plik nie istnieje: $EmlFile"
    exit 1
}
if (-not (Test-Path -LiteralPath $TEMPLATE)) {
    Write-Error "Błąd: brak szablonu: $TEMPLATE`nUruchom: setup-windows-admin.ps1"
    exit 1
}

# ── Sprawdzenie rozmiaru ──
$sizeBytes = (Get-Item -LiteralPath $EmlFile -Force).Length
$sizeMB    = $sizeBytes / 1MB
if ($sizeMB -ge $MAX_SIZE_MB) {
    Write-Error "Błąd: plik za duży ($([math]::Round($sizeMB, 1)) MB). Limit: $MAX_SIZE_MB MB."
    exit 1
}

Write-Host "Rozmiar pliku: $sizeBytes B"

# ── Kodowanie Base64 (wbudowane w PowerShell — bez Pythona) ──
$bytes = [System.IO.File]::ReadAllBytes((Resolve-Path -LiteralPath $EmlFile).ProviderPath)
$b64   = [System.Convert]::ToBase64String($bytes)
Write-Host "base64: $($b64.Length) znaków"

# ── Wstrzykiwanie danych do szablonu HTML ──
# ConvertTo-Json zapewnia bezpieczne escapowanie: \, ", \n, </script itp.
$filename = [System.IO.Path]::GetFileName($EmlFile) | ConvertTo-Json
$b64Json  = $b64 | ConvertTo-Json
$html     = [System.IO.File]::ReadAllText($TEMPLATE, [System.Text.Encoding]::UTF8)
$inject   = "<script>window.EMBEDDED_EML=$b64Json;window.EMBEDDED_EML_NAME=$filename;</script>"
# Użyj LastIndexOf — DOMPurify zawiera '</head>' w stringu JS.
$headIdx  = $html.LastIndexOf('</head>')
$html     = $html.Substring(0, $headIdx) + "$inject`n</head>" + $html.Substring($headIdx + 7)

# ── Usunięcie pozostałości po wcześniejszych uruchomieniach ──
Get-ChildItem -Path ([System.IO.Path]::GetTempPath()) -Filter "eml-gmail-*.html" -File -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -match '^eml-gmail-\d+\.html$' -and $_.LastWriteTime -lt (Get-Date).AddMinutes(-1) } |
    Remove-Item -Force -ErrorAction SilentlyContinue

# ── Zapis tymczasowego pliku HTML ──
$tmpFile = [System.IO.Path]::Combine([System.IO.Path]::GetTempPath(), "eml-gmail-$PID.html")
[System.IO.File]::WriteAllText($tmpFile, $html, [System.Text.Encoding]::UTF8)

Write-Host "Otwieranie przeglądarki..."
Start-Process $tmpFile

# ── Usunięcie pliku tymczasowego ──
# Skrypt musi doczekać do końca: zadanie w tle (Start-Job) ginie razem z nim.
Start-Sleep -Seconds 10
Remove-Item -LiteralPath $tmpFile -Force -ErrorAction SilentlyContinue
