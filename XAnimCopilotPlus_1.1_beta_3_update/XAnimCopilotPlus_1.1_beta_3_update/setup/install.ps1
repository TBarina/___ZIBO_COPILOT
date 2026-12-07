# XAnimCopilot+ - installer and updater (run by INSTALL.bat). Saved as UTF-8 with BOM by
# build_release.py (Windows PowerShell 5.1 needs it for the accents).
#   -XPlane <folder>   X-Plane 12 (else found / asked)
#   -Aircraft <folder> the Level Up 737NG (else found / asked)
#   -NoPause           no "press Enter" at the end (test bench)
#   -LicenseKey <key>  A320 payware package: activate with this key (else asked; -NoPause: not asked)
# Nothing else to install: the voice engine comes with its own Python (XAnimCopilot_Voice\python).
# An update package (setup\update.txt = the full version it goes on) carries only the files that
# changed: it needs a full installation in place, whose voice engine and settings it keeps.
# The A320 payware package (setup\payware.txt, build_release.py --a320-payware): the A320 copilot only,
# no 737 looked for, its manifest says PRODUCT|a320 (its UNINSTALL.bat undoes only it), licence asked
# at the end (xacp_license.py: the key and a random instance name are all that is sent).
param([string]$XPlane = "", [string]$Aircraft = "", [switch]$NoPause, [string]$LicenseKey = "")

$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "common.ps1")
$Pkg = Split-Path -Parent $PSScriptRoot
$Version = "?"
if (Test-Path -LiteralPath (Join-Path $Pkg "VERSION.txt")) { $Version = (Get-Content -LiteralPath (Join-Path $Pkg "VERSION.txt") | Select-Object -First 1).Trim() }
$UpdateOf = $null
if (Test-Path -LiteralPath (Join-Path $PSScriptRoot "update.txt")) {
    $UpdateOf = (Get-Content -LiteralPath (Join-Path $PSScriptRoot "update.txt") | Select-Object -First 1).Trim()
}
$Log = Join-Path $Pkg "install_log.txt"
try { Start-Transcript -LiteralPath $Log -Force | Out-Null } catch {}

function Finish([int]$code) {
    try { Stop-Transcript | Out-Null } catch {}
    if (-not $NoPause) { Write-Host ""; Read-Host ("  " + (L "Appuyez sur Entrée pour fermer" "Press Enter to close")) | Out-Null }
    exit $code
}
function Fail([string]$fr, [string]$en) {
    Write-Host ""
    Write-Host ("  " + (L "ERREUR : " "ERROR: ") + (L $fr $en)) -ForegroundColor Red
    Write-Host ("  " + (L "Journal : " "Log: ") + $Log) -ForegroundColor DarkGray
    Finish 1
}

Write-Host ""
if ($UpdateOf) { $what = L "mise à jour" "update" } else { $what = "installation" }
$Payware = Test-Path -LiteralPath (Join-Path $PSScriptRoot "payware.txt")
if ($Payware) { $ProductName = "XAnimCopilot+ A320" } else { $ProductName = "XAnimCopilot+" }
Write-Host ("  " + $ProductName + " " + $Version + " - " + $what) -ForegroundColor White
# (a package without the A320 module: the 737 copilot only - 1.1 shipped so, the A320 came later)
$Has320 = Test-Path -LiteralPath (Join-Path $Pkg "files\FlyWithLua\XAnimCopilot_A320.lua")
if ($Payware) {
    Write-Host ("  " + (L "Copilote vocal pour l'A320neo ToLiss (testé : V1.3.2)" "Voice first officer for the ToLiss A320neo (tested: V1.3.2)")) -ForegroundColor DarkGray
} elseif ($Has320) {
    Write-Host ("  " + (L "Copilote vocal pour le 737NG Level Up et les A319 / A320 / A321 ToLiss" "Voice first officer for the Level Up 737NG and the ToLiss A319 / A320 / A321")) -ForegroundColor DarkGray
} else {
    Write-Host ("  " + (L "Copilote vocal pour le 737 Level Up / Zibo" "Voice first officer for the Level Up / Zibo 737")) -ForegroundColor DarkGray
}

# ---------- 1. where things are ----------
Title "X-Plane 12"
if (Get-Process -Name "X-Plane" -ErrorAction SilentlyContinue) {
    Fail "X-Plane est ouvert : fermez-le, puis relancez INSTALL.bat." "X-Plane is running: close it, then run INSTALL.bat again."
}
$XP = Find-XPlane $XPlane
if (-not $XP) { Fail "X-Plane 12 introuvable." "X-Plane 12 not found." }
Ok $XP
# The 737 is optional now: without it, only the A320 copilot (ToLiss) and the voice engine are installed
if ($Payware) { $ACS = @() } else { $ACS = @(Find-737s $XP $Aircraft) }   # (the A320 product: no 737 touched)
$AC = ""
if ($Payware) {
    $tl = @(Find-ToLiss320 $XP)
    foreach ($a in $tl) { Ok ("ToLiss A320: " + $a) }
    if ($tl.Count -eq 0) {
        Write-Host ("  " + (L "Aucun A320 ToLiss trouvé dans X-Plane 12\Aircraft : le copilote vocal est installé, le copilote 3D le sera en relançant INSTALL.bat après avoir installé l'A320." `
                             "No ToLiss A320 found in X-Plane 12\Aircraft: the voice copilot is installed; for the 3D copilot, run INSTALL.bat again once the A320 is installed.")) -ForegroundColor Yellow
    }
} elseif ($ACS.Count -gt 0) {
    $AC = $ACS[0]
    foreach ($a in $ACS) { Ok ("737: " + $a) }
} elseif (-not $Has320 -and -not $UpdateOf) {
    Fail "Aucun 737 Level Up / Zibo trouvé dans X-Plane 12\Aircraft." "No Level Up / Zibo 737 found in X-Plane 12\Aircraft."
} else {
    Write-Host ("  " + (L "Aucun 737 Level Up / Zibo trouvé : copilote 737 ignoré (copilote A320 ToLiss seulement)." `
                         "No Level Up / Zibo 737 found: 737 copilot skipped (ToLiss A320 copilot only).")) -ForegroundColor Yellow
}
$FWL = Join-Path $XP "Resources\plugins\FlyWithLua"
if (-not (Test-Path -LiteralPath (Join-Path $FWL "win_x64\FlyWithLua.xpl"))) {
    Fail "FlyWithLua NG+ n'est pas installé (Resources\plugins\FlyWithLua). Installez-le (forums.x-plane.org, « FlyWithLua NG+ »), puis relancez INSTALL.bat." `
         "FlyWithLua NG+ is not installed (Resources\plugins\FlyWithLua). Install it (forums.x-plane.org, 'FlyWithLua NG+'), then run INSTALL.bat again."
}
Ok "FlyWithLua NG+"
$VOICE = Join-Path $XP "XAnimCopilot_Voice"
if ($UpdateOf) {
    $Installed = Installed-Version $XP
    if (-not $Installed -or -not (Test-Path -LiteralPath (Join-Path $VOICE "model")) -or -not (Test-Path -LiteralPath (Join-Path $VOICE "xacp_voice.py"))) {
        Fail ("cette mise à jour s'installe par-dessus XAnimCopilot+ " + $UpdateOf + ". Installez d'abord la version complète, puis relancez.") `
             ("this update goes on top of XAnimCopilot+ " + $UpdateOf + ". Install the full version first, then run it again.")
    }
    Ok ((L "version installée : " "installed version: ") + $Installed + "  ->  " + $Version)
}

# ---------- 2. copy, every replaced file saved first ----------
if ($UpdateOf) { Title (L "Mise à jour" "Update") } else { Title "Installation" }
$Stamp = Get-Date -Format "yyyyMMdd_HHmmss"
$Bk = Join-Path $XP ("XAnimCopilotPlus_backup\" + $Stamp)
New-Item -ItemType Directory -Force -Path $Bk | Out-Null
$Manifest = New-Object System.Collections.Generic.List[string]
$Manifest.Add("VERSION|" + $Version)
$Manifest.Add("XPLANE|" + $XP)
$Manifest.Add("AIRCRAFT|" + $AC)
if ($Payware) { $Manifest.Add("PRODUCT|a320") }
$Changed = 0

function Save-Manifest { [System.IO.File]::WriteAllLines((Join-Path $Bk "manifest.txt"), $Manifest) }

# a folder (and its missing parents): each one this installation creates is noted, so that the
# uninstaller removes it again (only it: folders that were already there stay)
function Make-Dir([string]$dir) {
    $new = New-Object System.Collections.Generic.List[string]
    $d = $dir
    while ($d -and -not (Test-Path -LiteralPath $d)) { $new.Insert(0, $d); $d = Split-Path -Parent $d }
    foreach ($x in $new) { New-Item -ItemType Directory -Force -Path $x | Out-Null; $Manifest.Add("MKDIR|" + $x) }
}

function Same-File([string]$a, [string]$b) {
    $fa = Get-Item -LiteralPath $a
    $fb = Get-Item -LiteralPath $b
    if ($fa.Length -ne $fb.Length) { return $false }
    if ($fa.Length -gt 5MB) { return $true }                       # (the voice models: same size = same file)
    return (Get-FileHash -LiteralPath $a).Hash -eq (Get-FileHash -LiteralPath $b).Hash
}

# one file: its old version (if any) saved under the backup folder, at the same relative path.
# Returns $true if it was copied ($false: the same file was already there).
function Put([string]$src, [string]$dst) {
    if (Test-Path -LiteralPath $dst) {
        if (Same-File $src $dst) { return $false }
        $rel = $dst.Substring($XP.Length).TrimStart('\')
        $save = Join-Path $Bk ("files\" + $rel)
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $save) | Out-Null
        Copy-Item -LiteralPath $dst -Destination $save -Force
        $Manifest.Add("BAK|" + $dst + "|" + $save)
    } else {
        Make-Dir (Split-Path -Parent $dst)
        $Manifest.Add("ADD|" + $dst)
    }
    Copy-Item -LiteralPath $src -Destination $dst -Force
    $script:Changed++
    return $true
}

# a folder of the package (absent from an update that does not change it): number of files copied
function Put-Tree([string]$srcDir, [string]$dstDir) {
    $n = 0
    if (-not (Test-Path -LiteralPath $srcDir)) { return 0 }
    Get-ChildItem -LiteralPath $srcDir -Recurse -File | ForEach-Object {
        if (Put $_.FullName (Join-Path $dstDir $_.FullName.Substring($srcDir.Length).TrimStart('\'))) { $n++ }
    }
    return $n
}

function Files([int]$n) {
    if ($n -gt 1) { return ("" + $n + (L " fichiers" " files")) }
    return ("" + $n + (L " fichier" " file"))
}

try {
    # the copilot (FlyWithLua script)
    # the copilots (FlyWithLua scripts): the 737's and the A320's (each one runs only on its aircraft)
    $fwlPkg = Join-Path $Pkg "files\FlyWithLua"
    if (Test-Path -LiteralPath $fwlPkg) {
        Get-ChildItem -LiteralPath $fwlPkg -Filter "*.lua" -File | ForEach-Object {
            if (Put $_.FullName (Join-Path $FWL ("Scripts\" + $_.Name))) { Ok ($_.Name + " -> Resources\plugins\FlyWithLua\Scripts") }
        }
    }
    # the 3D copilot (in the Level Up's own place for it: objects\jdcopilot.obj), its body script, checklists
    # (into each 737 found: Level Up and Zibo. A copilot figure of another add-on in the slot: kept,
    #  the checklists and the body script are still installed - the voice copilot works without it)
    $acPkg = Join-Path $Pkg "files\Aircraft"
    foreach ($a in $ACS) {
        $slot = Join-Path $a "objects\jdcopilot.obj"
        $foreign = $false
        if ((Test-Path -LiteralPath $slot) -and (Get-Item -LiteralPath $slot).Length -gt 4096) {
            $head = [System.IO.File]::ReadAllText($slot).Substring(0, 4096)
            if ($head -notmatch "xanimcopilot") { $foreign = $true }
        }
        $n = 0
        if (Test-Path -LiteralPath $acPkg) {
            Get-ChildItem -LiteralPath $acPkg -Recurse -File | ForEach-Object {
                $rel = $_.FullName.Substring($acPkg.Length).TrimStart('\')
                if ($foreign -and $rel -like "objects\*") { return }
                if (Put $_.FullName (Join-Path $a $rel)) { $n++ }
            }
        }
        if ($n -gt 0) { Ok ((L "copilote 3D, gestes, checklists : " "3D copilot, gestures, checklists: ") + (Files $n) + "  (" + (Split-Path -Leaf $a) + ")") }
        if ($foreign) {
            Write-Host ("  " + (L "737 : un autre copilote 3D occupe déjà la place (laissé tel quel, copilote vocal seulement) : " `
                                 "737: another 3D copilot already uses the slot (left as it is, voice copilot only): ") + $a) -ForegroundColor Yellow
        } elseif (-not (Has-CopilotSlot $a)) {
            Write-Host ("  " + (L "737 : cet avion n'a pas de place pour un copilote 3D (copilote vocal seulement) : " `
                                 "737: this aircraft has no place for a 3D copilot (voice copilot only): ") + $a) -ForegroundColor Yellow
        }
        if ($a -ne $AC) { $Manifest.Add("AIRCRAFT2|" + $a) }
    }
    # the A320's 3D copilot: into each ToLiss A320's copilot slot (objects\jdcopilot.obj: ToLiss ships an
    # empty stub there). Another copilot figure already in it (JARDesign Co-Pilot...): left alone, voice only
    $t320 = Join-Path $Pkg "files\ToLissA320"
    if (Test-Path -LiteralPath $t320) {
        foreach ($a in (Find-ToLiss320 $XP)) {
            $slot = Join-Path $a "objects\jdcopilot.obj"
            $foreign = $false
            if ((Test-Path -LiteralPath $slot) -and (Get-Item -LiteralPath $slot).Length -gt 4096) {
                $head = [System.IO.File]::ReadAllText($slot).Substring(0, 4096)
                if ($head -notmatch "xanimcopilot") { $foreign = $true }
            }
            if ($foreign) {
                Write-Host ("  " + (L "A320 : un autre copilote 3D occupe déjà la place (laissé tel quel, copilote vocal seulement) : " `
                                     "A320: another 3D copilot already uses the slot (left as it is, voice copilot only): ") + $a) -ForegroundColor Yellow
                continue
            }
            $n = Put-Tree $t320 $a
            if ($n -gt 0) { Ok ((L "copilote 3D A320 : " "A320 3D copilot: ") + (Files $n) + "  (" + (Split-Path -Leaf $a) + ")") }
            $Manifest.Add("A320|" + $a)
        }
    }
    # the original XAnimCopilot plugin, if installed, is set aside: this copilot drives the model itself
    foreach ($a in $ACS) {
      $XA = Join-Path $a "plugins\XAnimCopilot"
      if (Test-Path -LiteralPath $XA) {
        Get-ChildItem -LiteralPath $XA -Recurse -Filter "*.xpl" -File | Where-Object { $_.FullName -notmatch '\\_plugin_disabled\\' } | ForEach-Object {
            $to = Join-Path $XA ("_plugin_disabled\" + $_.FullName.Substring($XA.Length).TrimStart('\'))
            Make-Dir (Split-Path -Parent $to)
            Move-Item -LiteralPath $_.FullName -Destination $to -Force
            $Manifest.Add("MOVE|" + $_.FullName + "|" + $to)
            Ok ((L "plugin XAnimCopilot d'origine mis de côté : " "original XAnimCopilot plugin set aside: ") + $_.Name)
        }
      }
    }
    # the voice engine (engine, its Python, speech models, voice). A folder this installation creates
    # is removed whole by the uninstaller (with what the engine wrote in it: logs, calibration, reports)
    if (-not $UpdateOf) { Write-Host ("  " + (L "... moteur vocal (environ 700 Mo) ..." "... voice engine (about 700 MB) ...")) -ForegroundColor DarkGray }
    $voiceNew = -not (Test-Path -LiteralPath $VOICE)
    $n = Put-Tree (Join-Path $Pkg "files\XAnimCopilot_Voice") $VOICE
    if ($voiceNew) { $Manifest.Add("ADDDIR|" + $VOICE) }
    if ($n -gt 0) { Ok ((L "moteur vocal : " "voice engine: ") + (Files $n)) }
    if ($UpdateOf -and $Changed -eq 0) { Ok (L "déjà à jour, rien à remplacer" "already up to date, nothing to replace") }
    Save-Manifest
} catch {
    Save-Manifest
    Fail ("copie impossible : " + $_.Exception.Message) ("copy failed: " + $_.Exception.Message)
}

# ---------- 3. the voice engine starts on this PC? (its Python needs Microsoft's C++ runtime, which
# X-Plane needs too: missing only on an unusual PC) ----------
$Py = Join-Path $VOICE "python\python.exe"
if (Test-Path -LiteralPath $Py) {
    Title (L "Moteur vocal" "Voice engine")
    $ErrorActionPreference = "Continue"
    $check = & $Py -c "import vosk, sounddevice, numpy, faster_whisper; print('ok')" 2>$null
    $ErrorActionPreference = "Stop"
    if ("$check" -eq "ok") {
        Ok (L "il démarre sur ce PC" "it runs on this PC")
    } else {
        Write-Host ("  ! " + (L "le moteur vocal ne démarre pas sur ce PC. Installez « Microsoft Visual C++ Redistributable x64 » (https://aka.ms/vs/17/release/vc_redist.x64.exe), puis relancez INSTALL.bat. Sans lui, le copilote marche mais sans la voix." `
                                 "the voice engine does not run on this PC. Install 'Microsoft Visual C++ Redistributable x64' (https://aka.ms/vs/17/release/vc_redist.x64.exe), then run INSTALL.bat again. Without it, the copilot works but without voice.")) -ForegroundColor Yellow
    }
}

# ---------- 3b. the A320 payware package: its licence (once; the copilot then works offline) ----------
$Activated = $true
if ($Payware) {
    Title (L "Licence" "Licence")
    $Lic = Join-Path $VOICE "xacp_license.py"
    $PyC = $Py
    if (-not (Test-Path -LiteralPath $PyC)) { $PyC = Join-Path $VOICE "venv\Scripts\python.exe" }
    $Activated = $false
    if ((Test-Path -LiteralPath $PyC) -and (Test-Path -LiteralPath $Lic)) {
        $ErrorActionPreference = "Continue"
        $msg = & $PyC -I $Lic status --dir $VOICE
        $Activated = ($LASTEXITCODE -eq 0)
        if ($Activated) {
            Ok ("" + $msg)
        } else {
            $tries = 0
            while (-not $Activated -and $tries -lt 3) {
                $k = $LicenseKey
                if (-not $k) {
                    if ($NoPause) { break }
                    $k = Read-Host ("  " + (L "Clé de licence (dans votre e-mail d'achat), ou Entrée pour activer plus tard" `
                                               "Licence key (from your purchase e-mail), or Enter to activate later"))
                }
                $k = "$k".Trim()
                if (-not $k) { break }
                $out = & $PyC -I $Lic activate --dir $VOICE --key $k
                $Activated = ($LASTEXITCODE -eq 0)
                if ($Activated) { Ok ("" + $out) } else { Write-Host ("  ! " + $out) -ForegroundColor Yellow }
                $tries++
                if ($LicenseKey) { break }
            }
        }
        $ErrorActionPreference = "Stop"
    }
    if (-not $Activated) {
        Write-Host ("  " + (L "Pas encore activé : double-cliquez ACTIVATE_A320.bat (dans X-Plane 12\XAnimCopilot_Voice, ou dans ce dossier). Le copilote A320 attend l'activation ; rien d'autre n'est bloqué." `
                             "Not activated yet: double-click ACTIVATE_A320.bat (in X-Plane 12\XAnimCopilot_Voice, or in this folder). The A320 copilot waits for it; nothing else is blocked.")) -ForegroundColor Yellow
    }
}

# ---------- 4. done ----------
Title (L "Terminé" "Done")
if ($Payware -and -not $UpdateOf) {
    Say "XAnimCopilot+ A320 est installé." "XAnimCopilot+ A320 is installed."
    Say "1. Lancez X-Plane avec l'A320neo ToLiss : la barre du copilote apparaît en bas à gauche." "1. Start X-Plane with the ToLiss A320neo: the copilot bar shows at the bottom left."
    Say "2. Réglez une touche (ou un bouton) sur « XAC+ : push-to-talk » (Réglages > Clavier ou Joystick)." "2. Bind a key (or a button) to 'XAC+ : push-to-talk' (Settings > Keyboard or Joystick)."
    Say "3. Barre > INFO > CALIB MIC : 3 phrases pour régler le micro." "3. Bar > INFO > CALIB MIC: 3 phrases to set your microphone."
    Say "Manuel : Docs\USER_MANUAL.pdf   Désinstaller : UNINSTALL.bat" "Manual: Docs\USER_MANUAL.pdf   Uninstall: UNINSTALL.bat"
    Write-Host ("  " + (L "(fichiers remplacés sauvegardés dans " "(replaced files saved in ") + $Bk + ")") -ForegroundColor DarkGray
    Finish 0
}
if ($UpdateOf) {
    Say ("XAnimCopilot+ est à jour (" + $Version + ").") ("XAnimCopilot+ is up to date (" + $Version + ").")
    Say "Vos réglages et votre calibration micro sont gardés." "Your settings and microphone calibration are kept."
} else {
    Say "XAnimCopilot+ est installé." "XAnimCopilot+ is installed."
    if ($Has320) {
        Say "1. Lancez X-Plane avec le 737NG Level Up ou un A319 / A320 / A321 ToLiss : la barre du copilote apparaît en bas à gauche." "1. Start X-Plane with the Level Up 737NG or a ToLiss A319 / A320 / A321: the copilot bar shows at the bottom left."
    } else {
        Say "1. Lancez X-Plane avec le 737 Level Up ou Zibo : la barre du copilote apparaît en bas à gauche." "1. Start X-Plane with the Level Up or Zibo 737: the copilot bar shows at the bottom left."
    }
    Say "2. Réglez une touche (ou un bouton) sur « XAC+ : push-to-talk » (Réglages > Clavier ou Joystick)." "2. Bind a key (or a button) to 'XAC+ : push-to-talk' (Settings > Keyboard or Joystick)."
    if ($AC) { Say "3. 737 : Barre > INFO > CALIB MIC : 3 phrases pour régler le micro." "3. 737: Bar > INFO > CALIB MIC: 3 phrases to set your microphone." }
}
Say "Guide : README.txt   Nouveautés : WHATS_NEW.txt   Désinstaller : UNINSTALL.bat" "Guide: README.txt   What's new: WHATS_NEW.txt   Uninstall: UNINSTALL.bat"
Write-Host ("  " + (L "(fichiers remplacés sauvegardés dans " "(replaced files saved in ") + $Bk + ")") -ForegroundColor DarkGray
Finish 0
