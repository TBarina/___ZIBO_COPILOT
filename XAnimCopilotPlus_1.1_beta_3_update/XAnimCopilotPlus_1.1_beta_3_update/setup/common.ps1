# XAnimCopilot+ installer: shared functions. Windows PowerShell 5.1 reads a script as ANSI unless it
# starts with a UTF-8 BOM: build_release.py adds it to every .ps1 of the package (the accents need it).

# one language: English, the package's language (the French texts stay for XACP_LANG=fr; to follow
# Windows' language again: (Get-UICulture).TwoLetterISOLanguageName -eq "fr").
# (PowerShell names ignore case: this flag must not be called $FR, L's $fr parameter would hide it)
$XacpFrench = ($env:XACP_LANG -eq "fr")

function L([string]$fr, [string]$en) { if ($XacpFrench -or -not $en) { return $fr } else { return $en } }

function Say([string]$fr, [string]$en) { Write-Host ("  " + (L $fr $en)) }

function Title([string]$t) {
    Write-Host ""
    Write-Host ("== " + $t) -ForegroundColor Cyan
}

function Ok([string]$t) { Write-Host ("  OK  " + $t) -ForegroundColor Green }

# (no Join-Path on a candidate: it throws on a drive letter PowerShell does not know - a missing D:..G:,
#  a Linux ext4 or locked volume - and with $ErrorActionPreference = "Stop" the whole installer died;
#  reported on the forum by Dizzy8125. Such a candidate is simply not X-Plane.)
function Test-XPlane([string]$p) {
    if (-not $p) { return $false }
    try {
        $r = $p.TrimEnd('\')
        return ((Test-Path -LiteralPath ($r + "\Resources\plugins")) -and (Test-Path -LiteralPath ($r + "\Aircraft")))
    } catch { return $false }
}

# X-Plane 12's folder: the path given, else X-Plane's own record of its installs, else usual places,
# else asked. Several found: the user chooses.
function Find-XPlane([string]$given) {
    if (Test-XPlane $given) { return (Resolve-Path -LiteralPath $given).Path.TrimEnd('\') }
    $cands = @()
    $rec = Join-Path $env:LOCALAPPDATA "x-plane_install_12.txt"
    if (Test-Path -LiteralPath $rec) {
        # (UTF-8: a folder with accents or Cyrillic letters came out garbled with PowerShell 5.1's default)
        $cands += Get-Content -LiteralPath $rec -Encoding UTF8 | Where-Object { $_.Trim() } | ForEach-Object { $_.Trim().Replace('/', '\').TrimEnd('\') }
    }
    foreach ($d in "C", "D", "E", "F", "G") {
        $cands += "${d}:\X-Plane 12"
        $cands += "${d}:\SteamLibrary\steamapps\common\X-Plane 12"
        $cands += "${d}:\Program Files (x86)\Steam\steamapps\common\X-Plane 12"
    }
    $found = @($cands | Where-Object { Test-XPlane $_ } | ForEach-Object { (Resolve-Path -LiteralPath $_).Path.TrimEnd('\') } | Select-Object -Unique)
    if ($found.Count -eq 1) { return $found[0] }
    if ($found.Count -gt 1) {
        Say "Plusieurs X-Plane 12 trouvés :" "Several X-Plane 12 found:"
        for ($i = 0; $i -lt $found.Count; $i++) { Write-Host ("    " + ($i + 1) + ") " + $found[$i]) }
        $n = Read-Host ("  " + (L "Numéro" "Number"))
        if ($n -match '^\d+$' -and [int]$n -ge 1 -and [int]$n -le $found.Count) { return $found[[int]$n - 1] }
        return $null
    }
    $p = Read-Host ("  " + (L "Dossier de X-Plane 12 (ex. : D:\X-Plane 12)" "X-Plane 12 folder (e.g. D:\X-Plane 12)"))
    if (Test-XPlane $p.Trim('"')) { return (Resolve-Path -LiteralPath $p.Trim('"')).Path.TrimEnd('\') }
    return $null
}

# the Level Up 737NG: an aircraft folder with 737_80NG.acf, its xlua scripts and its objects
function Find-LevelUp([string]$xp, [string]$given) {
    if ($given) {
        try {
            if (Test-Path -LiteralPath ($given.TrimEnd('\') + "\737_80NG.acf")) { return (Resolve-Path -LiteralPath $given).Path.TrimEnd('\') }
        } catch {}
    }
    $acfs = @(Get-ChildItem -LiteralPath (Join-Path $xp "Aircraft") -Recurse -Depth 3 -Filter "737_80NG.acf" -ErrorAction SilentlyContinue)
    $dirs = @($acfs | ForEach-Object { $_.Directory.FullName } | Where-Object {
        (Test-Path -LiteralPath (Join-Path $_ "plugins\xlua\scripts")) -and (Test-Path -LiteralPath (Join-Path $_ "objects")) } | Select-Object -Unique)
    if ($dirs.Count -eq 1) { return $dirs[0] }
    if ($dirs.Count -gt 1) {
        Say "Plusieurs 737NG Level Up trouvés :" "Several Level Up 737NG found:"
        for ($i = 0; $i -lt $dirs.Count; $i++) { Write-Host ("    " + ($i + 1) + ") " + $dirs[$i]) }
        $n = Read-Host ("  " + (L "Numéro" "Number"))
        if ($n -match '^\d+$' -and [int]$n -ge 1 -and [int]$n -le $dirs.Count) { return $dirs[[int]$n - 1] }
    }
    return $null
}

# every 737 of the Zibo family (the Level Up 737NG: 737_80NG.acf; the Zibo 737-800 mod: its zibomod
# plugin), each with its xlua scripts and objects: the copilot goes into each one
function Find-737s([string]$xp, [string]$given) {
    $dirs = @()
    if ($given) {
        try { if (Test-Path -LiteralPath ($given.TrimEnd('\') + "\plugins\xlua\scripts")) { $dirs += (Resolve-Path -LiteralPath $given).Path.TrimEnd('\') } } catch {}
    }
    $dirs += @(Get-ChildItem -LiteralPath (Join-Path $xp "Aircraft") -Recurse -Depth 3 -Filter "*.acf" -ErrorAction SilentlyContinue |
               ForEach-Object { $_.Directory.FullName } | Select-Object -Unique | Where-Object {
                   (Test-Path -LiteralPath (Join-Path $_ "plugins\xlua\scripts")) -and (Test-Path -LiteralPath (Join-Path $_ "objects")) -and
                   ((Test-Path -LiteralPath (Join-Path $_ "737_80NG.acf")) -or (Test-Path -LiteralPath (Join-Path $_ "plugins\zibomod"))) })
    @($dirs | Select-Object -Unique)
}

# the aircraft's .acf has a place for a copilot figure (objects\jdcopilot.obj)?
function Has-CopilotSlot([string]$ac) {
    foreach ($f in @(Get-ChildItem -LiteralPath $ac -Filter "*.acf" -File -ErrorAction SilentlyContinue)) {
        if (Select-String -LiteralPath $f.FullName -Pattern "jdcopilot.obj" -SimpleMatch -Quiet) { return $true }
    }
    return $false
}

# the ToLiss A320s (the 3D copilot goes into their own copilot slot, objects\jdcopilot.obj): every
# folder with a320.acf, ToLiss's plugin and xlua. A slot already holding another copilot figure
# (JARDesign Co-Pilot...) is left alone by the installer (see install.ps1)
function Find-ToLiss320([string]$xp) {
    @(Get-ChildItem -LiteralPath (Join-Path $xp "Aircraft") -Recurse -Depth 3 -Filter "a320.acf" -ErrorAction SilentlyContinue |
      ForEach-Object { $_.Directory.FullName } | Where-Object {
        (Test-Path -LiteralPath (Join-Path $_ "plugins\xlua\scripts")) -and (Test-Path -LiteralPath (Join-Path $_ "objects")) -and
        (@(Get-ChildItem -LiteralPath (Join-Path $_ "plugins") -Directory -Filter "AirbusFBW*" -ErrorAction SilentlyContinue).Count -gt 0) } |
      Select-Object -Unique)
}

# the version of the installation in place (its newest manifest not undone), or $null
function Installed-Version([string]$xp) {
    $root = Join-Path $xp "XAnimCopilotPlus_backup"
    if (-not (Test-Path -LiteralPath $root)) { return $null }
    $b = Get-ChildItem -LiteralPath $root -Directory |
         Where-Object { $_.Name -notlike "*_undone" -and (Test-Path -LiteralPath (Join-Path $_.FullName "manifest.txt")) } |
         Sort-Object Name | Select-Object -Last 1
    if (-not $b) { return $null }
    return (Get-Content -LiteralPath (Join-Path $b.FullName "manifest.txt") -Encoding UTF8 | Where-Object { $_ -like "VERSION|*" } |
            ForEach-Object { $_.Substring(8) } | Select-Object -First 1)
}
