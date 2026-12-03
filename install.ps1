# Installs the Cursor Stamina Bar mod into an existing UE4SS installation of Queen's Domain.
# Usage:  powershell -ExecutionPolicy Bypass -File install.ps1 [-GameDir <path>] [-ResetConfig]
# The game folder is taken from -GameDir, then from local.psd1 (copy local.psd1.example),
# then from the Steam libraries.
param(
    [string]$GameDir,
    [switch]$ResetConfig
)
$ErrorActionPreference = "Stop"
$exeRel = "QueensDomain\Binaries\Win64\QueensDomain-Win64-Shipping.exe"

function Find-SteamGame {
    $steam = $null
    foreach ($key in "HKCU:\Software\Valve\Steam", "HKLM:\SOFTWARE\WOW6432Node\Valve\Steam") {
        try {
            $p = Get-ItemProperty $key -ErrorAction Stop
            if ($p.SteamPath) { $steam = $p.SteamPath; break }
            if ($p.InstallPath) { $steam = $p.InstallPath; break }
        } catch {}
    }
    if (-not $steam) { return $null }
    $libs = @($steam)
    $vdf = Join-Path $steam "steamapps\libraryfolders.vdf"
    if (Test-Path $vdf) {
        foreach ($m in [regex]::Matches((Get-Content $vdf -Raw), '"path"\s+"([^"]+)"')) {
            $libs += $m.Groups[1].Value -replace '\\\\', '\'
        }
    }
    foreach ($lib in $libs) {
        $dir = Join-Path $lib "steamapps\common\QueensDomain"
        if (Test-Path (Join-Path $dir $exeRel)) { return $dir }
    }
    return $null
}

if (-not $GameDir) {
    $local = Join-Path $PSScriptRoot "local.psd1"
    if (Test-Path $local) { $GameDir = (Import-PowerShellDataFile $local).GameDir }
}
if (-not $GameDir) { $GameDir = Find-SteamGame }
if (-not $GameDir -or -not (Test-Path (Join-Path $GameDir $exeRel))) {
    throw "Game not found. Pass -GameDir with the Queen's Domain folder or set it in local.psd1."
}

$win64 = Join-Path $GameDir "QueensDomain\Binaries\Win64"
# UE4SS 3.x and later keeps mods in Win64\ue4ss\Mods, older versions in Win64\Mods.
$mods = @((Join-Path $win64 "ue4ss\Mods"), (Join-Path $win64 "Mods")) | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $mods) {
    throw "UE4SS is not installed in '$win64' (no ue4ss\Mods or Mods folder). Install UE4SS first."
}

$src = Join-Path $PSScriptRoot "CursorStaminaBar"
$dst = Join-Path $mods "CursorStaminaBar"
$cfg = Join-Path $dst "Scripts\config.lua"
$keepCfg = (Test-Path $cfg) -and -not $ResetConfig
if ($keepCfg) { $saved = Get-Content $cfg -Raw -Encoding UTF8 }

New-Item -ItemType Directory -Force (Join-Path $dst "Scripts") | Out-Null
Copy-Item (Join-Path $src "enabled.txt") $dst -Force
Copy-Item (Join-Path $src "Scripts\*") (Join-Path $dst "Scripts") -Force
if ($keepCfg) {
    [System.IO.File]::WriteAllText($cfg, $saved, (New-Object System.Text.UTF8Encoding($false)))
    Write-Host "Kept your existing config.lua (use -ResetConfig to overwrite it)."
}
Write-Host "Installed to $dst"
