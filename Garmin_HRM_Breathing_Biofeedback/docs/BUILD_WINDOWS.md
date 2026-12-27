# Building, Testing, and Sideloading on Windows (Forerunner 965)

## Prerequisites
- **Garmin Connect IQ SDK 9.2.0+** (`%APPDATA%\Garmin\ConnectIQ\Sdks\...`) with `fr965` device definitions installed.
- Signing key at `C:\Users\daves\developer_key`.
- Node.js (for `tools/check_biofeedback.js`) and Python 3 + Pillow (if regenerating `resources/fonts/icons24.*`).

## 1. Run Static Audit & FR965 Unit Tests
```powershell
Set-Location C:\Garmin_HRM_Breathing_Biofeedback
node .\tools\check_biofeedback.js

$sdk = (Get-ChildItem "$env:APPDATA\Garmin\ConnectIQ\Sdks" -Directory | Sort-Object Name -Descending | Select-Object -First 1).FullName
& "$sdk\bin\monkeyc.bat" -f .\monkey-tests.jungle -d fr965 -o .\bin\Breath_HRM_Tests.prg -y C:\Users\daves\developer_key --unit-test -w
Start-Process "$sdk\bin\simulator.exe" -WindowStyle Minimized
Start-Sleep -Seconds 3
& "$sdk\bin\monkeydo.bat" .\bin\Breath_HRM_Tests.prg fr965 /t
Stop-Process -Name simulator -Force
Remove-Item .\bin\Breath_HRM_Tests.prg -Force
```

## 2. Build Release `.prg`
```powershell
& "$sdk\bin\monkeyc.bat" -f .\monkey.jungle -d fr965 -o .\bin\Garmin_HRM_Breathing_Biofeedback.prg -y C:\Users\daves\developer_key -r -O 2p -w
Copy-Item .\bin\Garmin_HRM_Breathing_Biofeedback.prg .\source\Garmin_HRM_Breathing_Biofeedback.prg -Force
```

## 3. Sideload to Forerunner 965
1. Connect the Forerunner 965 via USB.
2. Copy `C:\Garmin_HRM_Breathing_Biofeedback\bin\Garmin_HRM_Breathing_Biofeedback.prg` into `GARMIN\APPS\` on the watch.
3. Unplug the watch — **Breath HRM** appears in your Activities / Apps list alongside **Walk / Hike HRM** and **SkyRing**.
