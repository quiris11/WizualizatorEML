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

# ── Komunikat o błędzie ──
# Po dwukliku okno PowerShella jest ukryte, więc sam Write-Error byłby niewidoczny.
function Show-Problem([string]$Message) {
    try {
        Add-Type -AssemblyName System.Windows.Forms
        $owner = New-Object System.Windows.Forms.Form -Property @{ TopMost = $true }
        [void][System.Windows.Forms.MessageBox]::Show($owner, $Message, "Wizualizator EML", "OK", "Warning")
        $owner.Dispose()
    } catch {
        Write-Warning "Nie udało się pokazać okienka: $($_.Exception.Message)"
    }
    Write-Error $Message -ErrorAction Continue
}

# Każdy nieprzewidziany błąd (np. plik zablokowany przez inny program) też ma być widoczny
trap {
    Show-Problem "Nie udało się otworzyć wiadomości:`n$EmlFile`n`n$($_.Exception.Message)"
    exit 1
}

# ── Sprawdzenie pliku ──
if (-not (Test-Path -LiteralPath $EmlFile)) {
    Show-Problem "Plik nie istnieje:`n$EmlFile"
    exit 1
}
if (-not (Test-Path -LiteralPath $TEMPLATE)) {
    Show-Problem "Brak pliku programu:`n$TEMPLATE`n`nZainstaluj program ponownie (setup-windows-admin.ps1)."
    exit 1
}

# ── Sprawdzenie rozmiaru ──
$sizeBytes = (Get-Item -LiteralPath $EmlFile -Force).Length
$sizeMB    = $sizeBytes / 1MB
if ($sizeMB -ge $MAX_SIZE_MB) {
    Show-Problem "Wiadomość jest za duża ($([math]::Round($sizeMB, 1)) MB). Limit to $MAX_SIZE_MB MB.`n`n$EmlFile`n`nOtwórz ją w programie pocztowym, np. w Outlooku."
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
