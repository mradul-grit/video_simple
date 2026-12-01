# Runs one integration test on the connected phone and feeds it the two test clips.
#   scripts\run-device-test.ps1 -Test integration_test/save_share_smoke_test.dart -Shot SHARE_SHEET
# The test waits for files/b1/ready (clips copied in). When it prints the -Shot marker the script
# takes a screenshot (D:\storyforge\<marker>.png) and touches files/b1/shot so the test can go on.
param(
    [Parameter(Mandatory = $true)][string]$Test,
    [string[]]$Shot = @(),
    [int]$TimeoutSeconds = 1200
)
$adb = 'D:\AndroidSdk\platform-tools\adb.exe'
$pkg = 'dev.storyforge.storyforge_mobile'
$name = [IO.Path]::GetFileNameWithoutExtension($Test)
$log = "D:\storyforge\$name.log"
$src = '/sdcard/Android/media/com.whatsapp/WhatsApp/Media/WhatsApp Video'
$mobile = Join-Path $PSScriptRoot '..\mobile'

Remove-Item $log -ErrorAction SilentlyContinue
$null = Start-Process -FilePath cmd.exe -WorkingDirectory $mobile -PassThru -WindowStyle Hidden -ArgumentList @(
    '/c', "D:\flutter\bin\flutter.bat test $Test -d R3CW30GYB4E > $log 2>&1")

function LogText { Get-Content $log -Raw -ErrorAction SilentlyContinue }
function Wait-Log([string]$pattern, [int]$seconds) {
    for ($i = 0; $i -lt $seconds; $i += 2) {
        if ((LogText) -match $pattern) { return $true }
        Start-Sleep -Seconds 2
    }
    return $false
}

if (-not (Wait-Log '\+0: [a-z]' 900)) { Write-Output 'test never started'; Get-Content $log -Tail 20; exit 1 }
# Right after install, run-as can report "unknown package" for a few seconds.
for ($i = 0; $i -lt 30; $i++) { if ((cmd /c "$adb shell run-as $pkg id 2>&1") -match 'uid=') { break }; Start-Sleep -Seconds 2 }
# Exports ask for the notification permission (Android 13+); grant it so no dialog blocks the test.
& $adb shell "pm grant $pkg android.permission.POST_NOTIFICATIONS" 2>$null
& $adb shell "run-as $pkg mkdir -p files/b1"
& $adb shell "cat '$src/VID-20261126-WA0015.mp4' | run-as $pkg sh -c 'cat > files/b1/long.mp4'"
& $adb shell "cat '$src/VID-20261126-WA0075.mp4' | run-as $pkg sh -c 'cat > files/b1/short.mp4'"
& $adb shell "run-as $pkg touch files/b1/ready"

foreach ($marker in $Shot) {
    if (Wait-Log "$marker|Some tests failed" 300) {
        Start-Sleep -Seconds 2
        & $adb shell screencap -p /sdcard/sf_shot.png 2>$null
        & $adb pull /sdcard/sf_shot.png "D:\storyforge\$marker.png" 2>&1 | Out-Null
        & $adb shell "run-as $pkg touch files/b1/shot_$marker"
        Write-Output "screenshot D:\storyforge\$marker.png"
    }
}
[void](Wait-Log 'All tests passed|Some tests failed' $TimeoutSeconds)
Get-Content $log | Select-String -Pattern '^[A-Z_]{4,} |Exception|Expected|Actual|All tests|Some tests' | ForEach-Object { $_.Line }
