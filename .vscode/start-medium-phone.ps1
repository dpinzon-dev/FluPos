$ErrorActionPreference = 'Stop'
$avd = 'Medium_Phone'
$port = 5554
$serial = "emulator-$port"
$sdk = $env:ANDROID_HOME
if (!$sdk) { $sdk = $env:ANDROID_SDK_ROOT }
if (!$sdk) { $sdk = Join-Path $env:LOCALAPPDATA 'Android/Sdk' }
$adb = Join-Path $sdk 'platform-tools/adb.exe'
$emulator = Join-Path $sdk 'emulator/emulator.exe'
if (!(Test-Path -LiteralPath $adb) -or !(Test-Path -LiteralPath $emulator)) {
    throw 'Configura ANDROID_HOME con la ruta del SDK de Android.'
}

function Get-AvdName($device) {
    $name = & $adb -s $device emu avd name 2>$null | Select-Object -First 1
    if ($LASTEXITCODE -eq 0 -and $name) { return $name.Trim() }
}

$devices = & $adb devices
if (!($devices -match "^$serial\s")) {
    foreach ($line in $devices) {
        if ($line -match '^(emulator-\d+)\s+device\b') {
            $otherSerial = $Matches[1]
            if ((Get-AvdName $otherSerial) -eq $avd) {
                throw "Medium Phone ya se ejecuta como $otherSerial. Cierralo para que VS Code lo abra en el puerto $port."
            }
        }
    }
    if ($avd -notin (& $emulator -list-avds)) {
        throw "No se encontro el emulador $avd en Android Studio."
    }
    Start-Process -FilePath $emulator -ArgumentList @('-avd', $avd, '-port', $port)
}

$deadline = (Get-Date).AddMinutes(3)
do {
    $current = Get-AvdName $serial
    if ($current -and $current -ne $avd) {
        throw "El puerto $port pertenece a $current."
    }
    if ($current -eq $avd -and
        ((& $adb -s $serial shell getprop sys.boot_completed 2>$null) -join '').Trim() -eq '1') {
        Write-Output "Medium Phone listo ($serial)."
        exit 0
    }
    Start-Sleep -Seconds 2
} while ((Get-Date) -lt $deadline)
throw 'Medium Phone no termino de arrancar.'
