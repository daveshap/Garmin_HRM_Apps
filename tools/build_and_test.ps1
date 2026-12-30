param(
    [string]$App = "all",
    [switch]$SkipTests,
    [switch]$SkipRelease,
    [switch]$SkipAudit
)

$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent $PSScriptRoot
$sdkBin = "$env:APPDATA\Garmin\ConnectIQ\Sdks\connectiq-sdk-win-9.2.0-2026-06-09-92a1605b2\bin"
$monkeyc = Join-Path $sdkBin "monkeyc.bat"
$monkeydo = Join-Path $sdkBin "monkeydo.bat"
$simExe = Join-Path $sdkBin "simulator.exe"
$key = "C:\Users\daves\developer_key"
$tmpDir = Join-Path $env:TEMP "garmin_hrm_test_prgs"

if (!(Test-Path $monkeyc)) { throw "Connect IQ SDK 9.2.0 not found at $sdkBin" }
if (!(Test-Path $key)) { throw "Developer key not found at $key" }

$allApps = @(
    @{ Key = "walk";        Dir = "Garmin_HRM_Walk_Hike";             Prg = "Garmin_HRM_Walk_Hike.prg" },
    @{ Key = "4x4";         Dir = "Garmin_HRM_4x4";                   Prg = "Garmin_HRM_4x4.prg" },
    @{ Key = "biofeedback"; Dir = "Garmin_HRM_Breathing_Biofeedback"; Prg = "Garmin_HRM_Breathing_Biofeedback.prg" },
    @{ Key = "mobility";    Dir = "Garmin_HRM_Mobility";              Prg = "Garmin_HRM_Mobility.prg" },
    @{ Key = "cycling";     Dir = "Garmin_HRM_Cycling";               Prg = "Garmin_HRM_Cycling.prg" }
)

if ($App -ne "all") {
    $selected = $allApps | Where-Object { $_.Key -eq $App -or $_.Dir -eq $App }
    if (-not $selected) { throw "Unknown -App '$App'. Valid values: all, walk, 4x4, biofeedback, mobility, cycling" }
} else {
    $selected = $allApps
}

if (!$SkipRelease) {
    foreach ($a in $selected) {
        $appDir = Join-Path $root $a.Dir
        $binDir = Join-Path $appDir "bin"
        if (!(Test-Path $binDir)) { New-Item -ItemType Directory -Path $binDir | Out-Null }
        $outPrg = Join-Path $binDir $a.Prg
        $jungle = Join-Path $appDir "monkey.jungle"

        Write-Host "=== Release Build (-r -O 2p -w): $($a.Dir) ==="
        $buildOut = & $monkeyc -f $jungle -d fr965 -y $key -r -O 2p -w -o $outPrg 2>&1 | Out-String
        if ($LASTEXITCODE -ne 0) {
            Write-Host $buildOut
            throw "Release build failed for $($a.Dir)"
        }
        if ($buildOut -match "WARNING:") {
            Write-Host $buildOut
            throw "Release build emitted compiler warnings for $($a.Dir)"
        }
        $sz = (Get-Item $outPrg).Length
        $sha = (Get-FileHash $outPrg -Algorithm SHA256).Hash.Substring(0, 12)
        Write-Host "  OK: $sz bytes | SHA-256 $sha"
    }
}

if (!$SkipTests) {
    if (!(Test-Path $tmpDir)) { New-Item -ItemType Directory -Path $tmpDir | Out-Null }
    $compiledTests = @()
    foreach ($a in $selected) {
        $appDir = Join-Path $root $a.Dir
        $testJungle = Join-Path $appDir "monkey-tests.jungle"
        $testPrg = Join-Path $tmpDir ("test_" + $a.Prg)
        Write-Host "=== Test Compile: $($a.Dir) ==="
        $tOut = & $monkeyc -f $testJungle -d fr965 -y $key --unit-test -o $testPrg 2>&1 | Out-String
        if ($LASTEXITCODE -ne 0) {
            Write-Host $tOut
            throw "Test compile failed for $($a.Dir)"
        }
        $compiledTests += @{ Dir = $a.Dir; Prg = $testPrg }
    }

    try {
        Get-Process simulator -ErrorAction SilentlyContinue | Stop-Process -Force
        Start-Sleep -Milliseconds 600
        Start-Process -FilePath $simExe -WindowStyle Minimized | Out-Null
        Start-Sleep -Seconds 3

        $totalPassed = 0
        foreach ($ct in $compiledTests) {
            Write-Host "=== FR965 Simulator Tests: $($ct.Dir) ==="
            $out = & $monkeydo $ct.Prg fr965 /t 2>&1 | Out-String
            if ($out -notmatch "PASSED \(passed=(\d+), failed=0, errors=0\)") {
                Write-Host $out
                throw "Unit tests FAILED for $($ct.Dir)"
            }
            $n = [int]$Matches[1]
            $totalPassed += $n
            Write-Host "  PASSED ($n/$n)"
        }
        Write-Host "=== ALL SIMULATOR UNIT TESTS PASSED ($totalPassed total) ==="
    } finally {
        Get-Process simulator -ErrorAction SilentlyContinue | Stop-Process -Force
        Remove-Item (Join-Path $tmpDir "test_*.prg*") -Force -ErrorAction SilentlyContinue
    }
}

if (!$SkipAudit) {
    Write-Host "=== Running Monorepo Static & Binary Audit ==="
    node (Join-Path $root "tools\check_all.js")
    if ($LASTEXITCODE -ne 0) { throw "check_all.js audit failed" }
}

Write-Host "`nALL REQUESTED STEPS PASSED."
