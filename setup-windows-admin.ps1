#Requires -Version 5.1
#Requires -RunAsAdministrator
# setup-windows-admin.ps1 - instaluje Wizualizator EML dla WSZYSTKICH uzytkownikow
#
# Uzycie (PowerShell jako Administrator):
#   Set-ExecutionPolicy -Scope Process Bypass
#   .\setup-windows-admin.ps1

$ErrorActionPreference = "Stop"

# -- 32-bitowy PowerShell (np. Intune/SCCM) widzi inne katalogi i rejestr: przejdz na 64-bitowy --
if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) {
    & "$env:SystemRoot\SysNative\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath
    exit $LASTEXITCODE
}

# New-Item -Force na istniejacym kluczu rejestru KASUJE jego zawartosc - tworz tylko brakujace
function Confirm-RegKey([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { New-Item -Force -Path $Path | Out-Null }
}

$SCRIPT_SRC        = "$PSScriptRoot\eml-gmail.ps1"
$TEMPLATE_SRC      = "$PSScriptRoot\EML-Gmail.html"
$UNINSTALLER_SRC   = "$PSScriptRoot\uninstall-windows-admin.ps1"
$INSTALL_DIR       = "$env:ProgramFiles\eml-gmail"
$TEMPLATE_DST      = "$INSTALL_DIR\index.html"
$SCRIPT_DST        = "$INSTALL_DIR\eml-gmail.ps1"
$BAT_DST           = "$INSTALL_DIR\eml-gmail.bat"
$UNINSTALLER_DST   = "$INSTALL_DIR\uninstall.ps1"
$LAUNCHER_DST      = "$INSTALL_DIR\uninstall-launcher.bat"
$PROG_ID           = "EML.Viewer"
$ASSOC_XML         = "$INSTALL_DIR\default-associations.xml"
$CAPS_KEY          = "Software\eml-gmail\Capabilities"
$POLICY_KEY        = "HKLM:\Software\Policies\Microsoft\Windows\System"
$POLICY_NAME       = "DefaultAssociationsConfiguration"
$LAUNCH_EXE        = "$INSTALL_DIR\WizualizatorEML.exe"
$ICON_SRC          = "$PSScriptRoot\icons\icon.ico"
$ICON_DST          = "$INSTALL_DIR\icon.ico"
$iconPath          = "$env:SystemRoot\System32\shell32.dll,70"   # zapasowa, gdy brak icon.ico

# -- Sprawdzenie plikow zrodlowych --
if (-not (Test-Path $SCRIPT_SRC))   { Write-Error "Blad: brak $SCRIPT_SRC";   exit 1 }
if (-not (Test-Path $TEMPLATE_SRC)) { Write-Error "Blad: brak $TEMPLATE_SRC"; exit 1 }

# -- Instalacja plikow --
Write-Host "Instalacja plikow -> $INSTALL_DIR"
New-Item -ItemType Directory -Force -Path $INSTALL_DIR | Out-Null
Copy-Item $TEMPLATE_SRC $TEMPLATE_DST -Force
Copy-Item $SCRIPT_SRC   $SCRIPT_DST   -Force
Write-Host "  OK Szablon HTML zainstalowany"
Write-Host "  OK Skrypt PowerShell zainstalowany"

if (Test-Path $UNINSTALLER_SRC) {
    Copy-Item $UNINSTALLER_SRC $UNINSTALLER_DST -Force
    Write-Host "  OK Dezinstalator zainstalowany"
} else {
    Write-Warning "  UWAGA: brak $UNINSTALLER_SRC - dezinstalator nie zostal skopiowany"
}

if (Test-Path $ICON_SRC) {
    Copy-Item $ICON_SRC $ICON_DST -Force
    Write-Host "  OK Ikona zainstalowana"
} else {
    Write-Warning "  UWAGA: brak $ICON_SRC - zostanie ikona systemowa"
}
if (Test-Path $ICON_DST) { $iconPath = $ICON_DST }

# Zdejmij znacznik "pobrane z internetu", ktory moze blokowac uruchamianie
Get-ChildItem -LiteralPath $INSTALL_DIR -File | Unblock-File

# -- Launcher dezinstalatora (prosba o UAC + widoczne okno) --
$launcherContent = "@echo off`r`npowershell.exe -NoProfile -ExecutionPolicy Bypass -Command " +
    "`"Start-Process powershell.exe -Verb RunAs " +
    "-ArgumentList '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File \`"%~dp0uninstall.ps1\`"'`"`r`n"
[System.IO.File]::WriteAllText($LAUNCHER_DST, $launcherContent, [System.Text.Encoding]::ASCII)
Write-Host "  OK Launcher dezinstalatora zainstalowany"

# -- Wrapper .bat --
$psExe = (Get-Command powershell.exe).Source
$batContent = "@echo off`r`n`"$psExe`" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$SCRIPT_DST`" %*`r`n"
[System.IO.File]::WriteAllText($BAT_DST, $batContent, [System.Text.Encoding]::ASCII)
Write-Host "  OK Wrapper eml-gmail.bat zainstalowany"

# -- Program startowy bez okna (po dwukliku powershell.exe pokazuje na chwile czarne okno) --
# Budowany na miejscu kompilatorem wbudowanym w Windows. Gdy sie nie uda, zostaje powershell.exe.
$launcherSrc = @'
using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Windows.Forms;

[assembly: AssemblyTitle("Wizualizator EML")]
[assembly: AssemblyProduct("Wizualizator EML")]
[assembly: AssemblyCompany("Robert B\u0142aut")]
[assembly: AssemblyVersion("1.2.0.0")]

static class Launcher {
    [DllImport("user32.dll")]
    static extern bool AllowSetForegroundWindow(int processId);

    [STAThread]
    static void Main(string[] args) {
        if (args.Length == 0) {
            MessageBox.Show("Otw\u00F3rz plik .eml lub .msg dwuklikiem.", "Wizualizator EML");
            return;
        }
        try {
            string shell  = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
            string script = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "eml-gmail.ps1");
            ProcessStartInfo info = new ProcessStartInfo(shell,
                "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File \"" + script + "\" \"" + args[0] + "\"");
            info.UseShellExecute = false;
            info.CreateNoWindow  = true;
            AllowSetForegroundWindow(-1);   // przegladarka ma sie otworzyc na wierzchu
            Process.Start(info);
        } catch (Exception e) {
            MessageBox.Show("Nie uda\u0142o si\u0119 uruchomi\u0107 programu:\n" + e.Message, "Wizualizator EML");
        }
    }
}
'@
$launcherReady = $false
try {
    $tmpExe  = "$INSTALL_DIR\WizualizatorEML-nowy.exe"
    $options = New-Object System.CodeDom.Compiler.CompilerParameters
    $options.GenerateExecutable = $true
    $options.OutputAssembly     = $tmpExe
    $options.CompilerOptions    = "/target:winexe /optimize"
    if (Test-Path $ICON_DST) { $options.CompilerOptions += " /win32icon:`"$ICON_DST`"" }
    [void]$options.ReferencedAssemblies.Add("System.dll")
    [void]$options.ReferencedAssemblies.Add("System.Windows.Forms.dll")
    $result = (New-Object Microsoft.CSharp.CSharpCodeProvider).CompileAssemblyFromSource($options, $launcherSrc)
    if ($result.Errors.HasErrors) { throw [string]$result.Errors[0] }
    Move-Item -LiteralPath $tmpExe -Destination $LAUNCH_EXE -Force
    $launcherReady = $true
    Write-Host "  OK Program startowy bez okna zbudowany"
} catch {
    Write-Warning "  Nie zbudowano programu startowego: $($_.Exception.Message)"
    Write-Warning "  Podglad zadziala, ale po dwukliku mignie czarne okno"
}

# -- Dodanie do PATH systemowego (HKLM) --
# Odczyt bez rozwijania zmiennych, zeby nie zniszczyc wpisow typu %SystemRoot%
$envKey  = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Control\Session Manager\Environment", $true)
$sysPath = [string]$envKey.GetValue("Path", "", [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
if (($sysPath -split ";") -notcontains $INSTALL_DIR) {
    $envKey.SetValue("Path", ($sysPath.TrimEnd(";") + ";" + $INSTALL_DIR), [Microsoft.Win32.RegistryValueKind]::ExpandString)
    # Usuniecie nieistniejacej zmiennej tylko powiadamia system o zmianie srodowiska
    [System.Environment]::SetEnvironmentVariable("EML_GMAIL_REFRESH", $null, [System.EnvironmentVariableTarget]::Machine)
    Write-Host "  OK Dodano $INSTALL_DIR do systemowego PATH"
} else {
    Write-Host "  OK PATH systemowy juz zawiera katalog instalacji"
}
$envKey.Close()

# -- Rejestracja skojarzenia w HKLM --
Write-Host "Rejestracja skojarzen w HKLM..."
$openCmd = "`"$psExe`" -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$SCRIPT_DST`" `"%1`""
if ($launcherReady) { $openCmd = "`"$LAUNCH_EXE`" `"%1`"" }
$regBase = "HKLM:\Software\Classes"

foreach ($ext in @(".eml", ".msg")) {
    # Upewnij sie, ze klucz rozszerzenia istnieje (nie nadpisuj Default jesli juz jest)
    Confirm-RegKey "$regBase\$ext"

    # Rejestruj tylko w OpenWithProgids - nie zmieniaj domyslnego handlera
    Confirm-RegKey "$regBase\$ext\OpenWithProgids"
    Set-ItemProperty -Path "$regBase\$ext\OpenWithProgids" -Name $PROG_ID -Value "" -Type String
    Write-Host "  OK Dodano $PROG_ID do OpenWithProgids dla $ext (domyslny handler zachowany)"
}

# -- Rejestracja ProgID EML.Viewer --
Confirm-RegKey "$regBase\$PROG_ID"
Set-ItemProperty -Path "$regBase\$PROG_ID" -Name "(Default)"       -Value "Wizualizator EML"
Confirm-RegKey "$regBase\$PROG_ID\DefaultIcon"
Set-ItemProperty -Path "$regBase\$PROG_ID\DefaultIcon" -Name "(Default)" -Value $iconPath
Confirm-RegKey "$regBase\$PROG_ID\shell\open\command"
Set-ItemProperty -Path "$regBase\$PROG_ID\shell\open\command" -Name "(Default)" -Value $openCmd

# Opis programu dla ustawien "Aplikacje domyslne"
Confirm-RegKey "HKLM:\$CAPS_KEY\FileAssociations"
Set-ItemProperty -Path "HKLM:\$CAPS_KEY" -Name "ApplicationName"        -Value "Wizualizator EML"
Set-ItemProperty -Path "HKLM:\$CAPS_KEY" -Name "ApplicationDescription" -Value "Lokalny podglad plikow .eml i .msg"
foreach ($ext in @(".eml", ".msg")) {
    Set-ItemProperty -Path "HKLM:\$CAPS_KEY\FileAssociations" -Name $ext -Value $PROG_ID
}
Confirm-RegKey "HKLM:\Software\RegisteredApplications"
Set-ItemProperty -Path "HKLM:\Software\RegisteredApplications" -Name "WizualizatorEML" `
    -Value $CAPS_KEY
Write-Host "  OK ProgID $PROG_ID zarejestrowany (.eml i .msg w OpenWithProgids)"

# -- Wymuszenie .eml jako domyslnego (zasada systemu, stosowana przy kazdym logowaniu) --
# Nie zmieniamy domyslnego handlera w HKLM\Software\Classes - to uruchamialo naprawe Office.
Write-Host "Wymuszanie otwierania .eml w Wizualizatorze..."
$assocContent = @"
<?xml version="1.0" encoding="UTF-8"?>
<DefaultAssociations>
    <Association Identifier=".eml" ProgId="$PROG_ID" ApplicationName="Wizualizator EML" />
</DefaultAssociations>
"@
[System.IO.File]::WriteAllText($ASSOC_XML, $assocContent, [System.Text.Encoding]::ASCII)
Confirm-RegKey $POLICY_KEY
$currentPolicy = (Get-ItemProperty -Path $POLICY_KEY -Name $POLICY_NAME -ErrorAction SilentlyContinue).$POLICY_NAME
if ($currentPolicy -and $currentPolicy -ne $ASSOC_XML) {
    Write-Warning "  Ten komputer ma juz zasade domyslnych aplikacji: $currentPolicy"
    Write-Warning "  Nie nadpisuje jej. Dopisz do tamtego pliku wiersz Association z $ASSOC_XML"
} else {
    Set-ItemProperty -Path $POLICY_KEY -Name $POLICY_NAME -Value $ASSOC_XML -Type String
    Write-Host "  OK Zasada ustawiona - zadziala po ponownym zalogowaniu uzytkownika"
}
if (-not (Get-CimInstance Win32_ComputerSystem).PartOfDomain) {
    Write-Warning "  Komputer nie jest w domenie - Windows moze zignorowac te zasade."
    Write-Warning "  Wtedy kazdy uzytkownik wybiera raz: PPM na .eml > Otworz za pomoca > Wizualizator EML > Zawsze"
}

# -- Rejestracja w Dodaj/Usun Programy (ARP) --
Write-Host "Rejestracja w Dodaj/Usun Programy..."
$arpKey = "HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\WizualizatorEML"
Confirm-RegKey $arpKey
Set-ItemProperty -Path $arpKey -Name "DisplayName"          -Value "Wizualizator EML"
Set-ItemProperty -Path $arpKey -Name "DisplayVersion"       -Value "1.2"
Set-ItemProperty -Path $arpKey -Name "Publisher"            -Value "Robert B$([char]0x0142)aut"
Set-ItemProperty -Path $arpKey -Name "InstallDate"          -Value (Get-Date -Format "yyyyMMdd")
Set-ItemProperty -Path $arpKey -Name "InstallLocation"      -Value $INSTALL_DIR
Set-ItemProperty -Path $arpKey -Name "DisplayIcon"          -Value $iconPath
Set-ItemProperty -Path $arpKey -Name "NoModify"             -Value 1 -Type DWord
Set-ItemProperty -Path $arpKey -Name "NoRepair"             -Value 1 -Type DWord

# Interaktywny: launcher .bat pyta o UAC i pokazuje okno PowerShell
Set-ItemProperty -Path $arpKey -Name "UninstallString" `
    -Value "`"$LAUNCHER_DST`""

# Cichy: bezposrednie wywolanie ps1 (dla RMM/Intune uruchamianych jako SYSTEM)
Set-ItemProperty -Path $arpKey -Name "QuietUninstallString" `
    -Value "powershell.exe -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$UNINSTALLER_DST`""

Write-Host "  OK Zarejestrowano w Dodaj/Usun Programy"

# -- Usuniecie starych instalacji "dla jednego uzytkownika" (marzec 2026) --
# Ich wpis w rejestrze uzytkownika ma pierwszenstwo przed HKLM i uruchamialby stara wersje.
function Remove-OldUserFiles([string]$Dir) {
    $item = Get-Item -LiteralPath $Dir -Force -ErrorAction SilentlyContinue
    if (-not $item) { return $false }
    # Katalog nalezy do uzytkownika: nie wchodz w dowiazania, kasuj tylko znane pliki
    if ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) { throw "$Dir jest dowiazaniem - pomijam" }
    foreach ($name in @("index.html", "eml-gmail.ps1", "eml-gmail.bat")) {
        $file = Join-Path $Dir $name
        if (Test-Path -LiteralPath $file) { Remove-Item -LiteralPath $file -Force -ErrorAction Stop }
    }
    if (-not (Get-ChildItem -LiteralPath $Dir -Force)) { Remove-Item -LiteralPath $Dir -Force -ErrorAction Stop }
    return $true
}

function Remove-OldUserKey([string]$HiveName) {
    $classes = [Microsoft.Win32.Registry]::Users.OpenSubKey($HiveName, $true)
    if (-not $classes) { throw "brak dostepu do rejestru uzytkownika" }
    try {
        $cmdKey = $classes.OpenSubKey("$PROG_ID\shell\open\command")
        if (-not $cmdKey) { return $false }
        $command = [string]$cmdKey.GetValue("")
        $cmdKey.Close()
        if ($command -notlike "*\AppData\Local\eml-gmail\*") { return $false }
        $classes.DeleteSubKeyTree($PROG_ID)
        return $true
    } finally { $classes.Close() }
}

function Remove-OldUserInstalls {
    $ErrorActionPreference = "Continue"   # klopot z jednym kontem nie przerywa instalacji
    $found = 0
    $list = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList")
    foreach ($sid in $list.GetSubKeyNames()) {
        if ($sid -notmatch '^S-1-(5-21|12-1)-[\d-]+$') { continue }   # tylko konta ludzi
        $entry = $list.OpenSubKey($sid)
        $userDir = [string]$entry.GetValue("ProfileImagePath")
        $entry.Close()
        if (-not $userDir -or -not (Test-Path -LiteralPath $userDir)) { continue }

        $hive = "${sid}_Classes"
        $mounted = $false
        try {
            $open = [Microsoft.Win32.Registry]::Users.OpenSubKey($hive)
            if ($open) {
                $open.Close()
            } else {
                # Uzytkownik niezalogowany: podlacz na chwile jego plik rejestru
                $dat = Join-Path $userDir "AppData\Local\Microsoft\Windows\UsrClass.dat"
                if (Test-Path -LiteralPath $dat) {
                    $hive = "EmlGmailCleanup"
                    & reg.exe load "HKU\$hive" $dat 2>&1 | Out-Null
                    if ($LASTEXITCODE -ne 0) { throw "nie mozna odczytac rejestru uzytkownika" }
                    $mounted = $true
                } else { $hive = $null }
            }
            $keyRemoved = $false
            if ($hive) { $keyRemoved = Remove-OldUserKey $hive }
            # Pliki dopiero po wpisie: inaczej dwuklik wskazywalby na nieistniejacy skrypt
            $filesRemoved = Remove-OldUserFiles (Join-Path $userDir "AppData\Local\eml-gmail")
            if ($keyRemoved -or $filesRemoved) {
                $found++
                Write-Host "  OK Usunieto stara wersje: $userDir"
            }
        } catch {
            Write-Warning "  Nie sprawdzono lub nie usunieto starej wersji: $userDir ($($_.Exception.Message))"
        } finally {
            if ($mounted) {
                [GC]::Collect(); [GC]::WaitForPendingFinalizers()
                & reg.exe unload "HKU\EmlGmailCleanup" 2>&1 | Out-Null
                if ($LASTEXITCODE -ne 0) { Write-Warning "  Nie odlaczono rejestru: $userDir (zwolni sie po restarcie)" }
            }
        }
    }
    $list.Close()
    if ($found -eq 0) { Write-Host "  OK Nie usunieto zadnej starej wersji (brak lub ostrzezenia powyzej)" }
}

Write-Host "Szukanie starych wersji na kontach uzytkownikow..."
try { Remove-OldUserInstalls } catch { Write-Warning "  Sprzatanie starych wersji nie powiodlo sie: $($_.Exception.Message)" }

# -- Powiadomienie Explorera --
Add-Type -MemberDefinition '[DllImport("shell32.dll")] public static extern void SHChangeNotify(int e, uint f, IntPtr a, IntPtr b);' -Name WinAPI -Namespace Shell32 -ErrorAction SilentlyContinue
[Shell32.WinAPI]::SHChangeNotify(0x08000000, 0x0000, [IntPtr]::Zero, [IntPtr]::Zero)
Write-Host "  OK Explorer powiadomiony o zmianie skojarzen"

Write-Host ""
Write-Host "Instalacja zakonczona!"
Write-Host "  Skrypt        : $SCRIPT_DST"
Write-Host "  Szablon       : $TEMPLATE_DST"
Write-Host "  Dezinstalator : $UNINSTALLER_DST"
Write-Host "  Launcher UAC  : $LAUNCHER_DST"
