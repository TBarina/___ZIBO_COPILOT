# XAnimCopilot+ - uninstaller (run by UNINSTALL.bat). Saved as UTF-8 with BOM by build_release.py.
# Puts back everything the installations changed: every manifest.txt in XAnimCopilotPlus_backup that
# was not undone yet, the newest first (an update installed over a beta is undone, then the beta).
# Two products share XAnimCopilotPlus_backup: the free one (737; manifests with no PRODUCT line) and the
# A320 payware one (PRODUCT|a320, its UNINSTALL.bat passes -Product a320). Each uninstaller undoes only its
# own; the shared voice folder is removed whole only when no other installation is still in place.
#   -KeepLicence   (A320) do not release this computer's licence activation
param([string]$XPlane = "", [switch]$Yes, [switch]$NoPause, [string]$Product = "", [switch]$KeepLicence)

$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "common.ps1")
function Product-Of([string]$dir) {
    $p = Get-Content -LiteralPath (Join-Path $dir "manifest.txt") -Encoding UTF8 | Where-Object { $_ -like "PRODUCT|*" } | Select-Object -First 1
    if ($p) { return $p.Substring(8) } else { return "" }
}

function Finish([int]$code) {
    if (-not $NoPause) { Write-Host ""; Read-Host ("  " + (L "Appuyez sur Entrée pour fermer" "Press Enter to close")) | Out-Null }
    exit $code
}

Write-Host ""
if ($Product -eq "a320") { $ProductName = "XAnimCopilot+ A320" } else { $ProductName = "XAnimCopilot+" }
Write-Host ("  " + $ProductName + " - " + (L "désinstallation" "uninstall")) -ForegroundColor White
if (Get-Process -Name "X-Plane" -ErrorAction SilentlyContinue) {
    Write-Host ("  " + (L "X-Plane est ouvert : fermez-le d'abord." "X-Plane is running: close it first.")) -ForegroundColor Red
    Finish 1
}
$XP = Find-XPlane $XPlane
if (-not $XP) { Write-Host ("  " + (L "X-Plane 12 introuvable." "X-Plane 12 not found.")) -ForegroundColor Red; Finish 1 }
$root = Join-Path $XP "XAnimCopilotPlus_backup"
$todo = @()
$others = @()                               # (the other product's installations still in place)
if (Test-Path -LiteralPath $root) {
    $live = @(Get-ChildItem -LiteralPath $root -Directory |
              Where-Object { $_.Name -notlike "*_undone" -and (Test-Path -LiteralPath (Join-Path $_.FullName "manifest.txt")) } |
              Sort-Object Name -Descending)
    $todo = @($live | Where-Object { (Product-Of $_.FullName) -eq $Product })
    $others = @($live | Where-Object { (Product-Of $_.FullName) -ne $Product })
}
if ($todo.Count -eq 0) { Write-Host ("  " + (L "Rien à désinstaller." "Nothing to uninstall.")) -ForegroundColor Yellow; Finish 0 }
foreach ($b in $todo) {
    $ver = Get-Content -LiteralPath (Join-Path $b.FullName "manifest.txt") -Encoding UTF8 | Where-Object { $_ -like "VERSION|*" } | ForEach-Object { $_.Substring(8) } | Select-Object -First 1
    $when = $b.Name
    try { $when = [datetime]::ParseExact($b.Name.Substring(0, 15), "yyyyMMdd_HHmmss", $null).ToString("yyyy-MM-dd HH:mm") } catch {}
    Say ("XAnimCopilot+ " + $ver + ", installé le " + $when) ("XAnimCopilot+ " + $ver + ", installed on " + $when)
}
if (-not $Yes) {
    $r = Read-Host ("  " + (L "Tout remettre comme avant ? (O/N)" "Put everything back as it was? (Y/N)"))
    if ($r -notmatch '^[OoYy]') { Say "Rien n'a été changé." "Nothing was changed."; Finish 0 }
}

# the A320 licence: this computer's activation released first (the key can then go to another computer);
# no internet: kept, said (support can release it)
$VoiceDir = Join-Path $XP "XAnimCopilot_Voice"
if ($Product -eq "a320" -and -not $KeepLicence -and (Test-Path -LiteralPath (Join-Path $VoiceDir "license_a320.json"))) {
    $PyC = Join-Path $VoiceDir "python\python.exe"
    if (-not (Test-Path -LiteralPath $PyC)) { $PyC = Join-Path $VoiceDir "venv\Scripts\python.exe" }
    if (Test-Path -LiteralPath $PyC) {
        $ErrorActionPreference = "Continue"
        $out = & $PyC -I (Join-Path $VoiceDir "xacp_license.py") deactivate --dir $VoiceDir
        $okL = ($LASTEXITCODE -eq 0)
        $ErrorActionPreference = "Stop"
        if ($okL) { Ok ("" + $out) } else { Write-Host ("  ! " + $out) -ForegroundColor Yellow }
    }
}

$n = 0
foreach ($b in $todo) {
    # (UTF-8, as written: read with PowerShell 5.1's default, a path with accents or Cyrillic letters came
    #  out garbled and its files were neither put back nor removed)
    $lines = @(Get-Content -LiteralPath (Join-Path $b.FullName "manifest.txt") -Encoding UTF8)
    # in reverse order: the last change undone first
    for ($i = $lines.Count - 1; $i -ge 0; $i--) {
        $p = $lines[$i].Split('|')
        try {
            switch ($p[0]) {
                "ADD"    { if (Test-Path -LiteralPath $p[1]) { Remove-Item -LiteralPath $p[1] -Force; $n++ } }
                # (the voice folder: kept whole while the other product still uses it)
                "ADDDIR" { if ($others.Count -gt 0) { Say ("Gardé (utilisé par l'autre copilote) : " + $p[1]) ("Kept (the other copilot uses it): " + $p[1]) }
                           elseif (Test-Path -LiteralPath $p[1]) { Remove-Item -LiteralPath $p[1] -Recurse -Force; $n++ } }
                "BAK"    { if (Test-Path -LiteralPath $p[2]) { Copy-Item -LiteralPath $p[2] -Destination $p[1] -Force; $n++ } }
                "MOVE"   { if (Test-Path -LiteralPath $p[2]) { Move-Item -LiteralPath $p[2] -Destination $p[1] -Force; $n++ } }
                # a folder this installation created: removed if it is empty now (an empty xlua script
                # folder would make the Level Up's xlua complain); folders that were there before stay
                "MKDIR"  { if ((Test-Path -LiteralPath $p[1]) -and -not (Get-ChildItem -LiteralPath $p[1] -Force)) { Remove-Item -LiteralPath $p[1] -Force } }
            }
        } catch {
            Write-Host ("  ! " + $lines[$i] + " : " + $_.Exception.Message) -ForegroundColor Yellow
        }
    }
    Rename-Item -LiteralPath $b.FullName -NewName ($b.Name + "_undone")
}
# (the A320 licence state the engine / installer wrote: removed with the product. The activation file is
#  removed only by a successful release above: offline, it stays so that it can still be released later)
if ($Product -eq "a320") {
    $fp = Join-Path $VoiceDir "license_a320.txt"
    if (Test-Path -LiteralPath $fp) { try { Remove-Item -LiteralPath $fp -Force } catch {} }
}
Ok ("" + $n + (L " changements défaits" " changes undone"))
Say ($ProductName + " est désinstallé : tout est comme avant.") ($ProductName + " is uninstalled: everything is as it was.")
Finish 0
