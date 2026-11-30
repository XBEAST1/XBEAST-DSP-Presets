# FabFilter LocalService Registry Fix
# Copies the current user's FabFilter settings and license registrations to the
# Windows LocalService profile (SID: S-1-5-19), allowing Equalizer APO's audio engine
# service (audiodg.exe) to load FabFilter VST plugins without silent audio dropouts.
# Automatically elevates to Administrator if not already running in an elevated session.

$ErrorActionPreference = 'Stop'

$sourceKey = 'HKCU\Software\FabFilter'
$targetKey = 'HKU\S-1-5-19\Software\FabFilter'
$sourceRegPath = 'HKEY_CURRENT_USER\Software\FabFilter'
$targetRegPath = 'HKEY_USERS\S-1-5-19\Software\FabFilter'

function Stop-WithMessage {
    param([string]$Message)
    Write-Host "`nERROR: $Message" -ForegroundColor Red
    Write-Host 'No changes were applied.' -ForegroundColor Yellow
    Read-Host 'Press Enter to exit'
    exit 1
}

# Request elevation if running unelevated
$currentIdentity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = [Security.Principal.WindowsPrincipal]::new($currentIdentity)
$isAdmin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

if (-not $isAdmin) {
    if (-not $PSCommandPath) {
        Stop-WithMessage 'Save this script to a .ps1 file and execute it directly so elevation can be requested.'
    }

    try {
        $argsList = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
        Start-Process -FilePath 'powershell.exe' -ArgumentList $argsList -Verb RunAs
        exit
    }
    catch {
        Stop-WithMessage "Administrator elevation request failed: $($_.Exception.Message)"
    }
}

Write-Host 'FabFilter LocalService Registry Setup' -ForegroundColor Cyan
Write-Host 'Applying FabFilter registry configuration to LocalService (S-1-5-19)...' -ForegroundColor Gray

# Verify user registry source exists
& reg.exe query $sourceKey *> $null
if ($LASTEXITCODE -ne 0) {
    Stop-WithMessage "Source registry key not found: $sourceKey`nPlease launch your FabFilter plugin once in your DAW or host to initialize licensing."
}

# Verify LocalService registry hive is mounted
& reg.exe query 'HKU\S-1-5-19' *> $null
if ($LASTEXITCODE -ne 0) {
    Stop-WithMessage 'The LocalService registry hive (S-1-5-19) is inaccessible or not loaded.'
}

# Create isolated working directory in temporary storage
$tempDir = Join-Path ([System.IO.Path]::GetTempPath()) ("FabFilterFix_" + [System.Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tempDir -Force | Out-Null

$userExport = Join-Path $tempDir 'user_export.reg'
$serviceImport = Join-Path $tempDir 'service_import.reg'
$serviceBackup = Join-Path $tempDir 'service_backup.reg'

try {
    # Back up existing target branch in temp storage for rollback if it already exists
    & reg.exe query $targetKey *> $null
    $targetExisted = ($LASTEXITCODE -eq 0)
    if ($targetExisted) {
        & reg.exe export $targetKey $serviceBackup /y *> $null
    }

    # Export current user branch
    & reg.exe export $sourceKey $userExport /y *> $null
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $userExport)) {
        Stop-WithMessage 'Failed to export current user registry branch.'
    }

    # Transform export payload to target LocalService hive
    $regText = [System.IO.File]::ReadAllText($userExport)
    if (-not $regText.Contains($sourceRegPath)) {
        Stop-WithMessage 'Exported file does not contain expected root path. Aborting.'
    }

    $regText = $regText.Replace($sourceRegPath, $targetRegPath)
    [System.IO.File]::WriteAllText(
        $serviceImport,
        $regText,
        [System.Text.UnicodeEncoding]::new($false, $true)
    )

    # Import transformed payload into LocalService
    & reg.exe import $serviceImport *> $null
    if ($LASTEXITCODE -ne 0) {
        if ($targetExisted -and (Test-Path $serviceBackup)) {
            & reg.exe import $serviceBackup *> $null
        }
        Stop-WithMessage 'Registry import failed. Restored original state.'
    }

    # Verify registered plugins under LocalService
    $installedProducts = Get-ChildItem -Path 'Registry::HKEY_USERS\S-1-5-19\Software\FabFilter' -ErrorAction SilentlyContinue
    if ($installedProducts) {
        $names = ($installedProducts | Select-Object -ExpandProperty PSChildName) -join ', '
        Write-Host "`nSUCCESS: Configured LocalService licenses for: $names" -ForegroundColor Green
    }
    else {
        Write-Host "`nSUCCESS: FabFilter registry configuration applied to LocalService." -ForegroundColor Green
    }

    Write-Host 'Restart Windows or the Windows Audio service (audiosrv) to reload Equalizer APO.' -ForegroundColor Gray
}
finally {
    # Clean up all temporary files immediately to leave zero traces or license artifacts
    if (Test-Path $tempDir) {
        Remove-Item -Path $tempDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Read-Host "`nPress Enter to exit"
