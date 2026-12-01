# Runs integration_test/media_overlay_smoke_test.dart on the connected phone.
# Pushes the test files (a long clip, a red video with a 440 Hz tone, a blue-then-green GIF),
# waits for the exports, pulls them and measures the sound on this computer with ffmpeg.
param([int]$TimeoutSeconds = 1500, [switch]$NoGrant)
$adb = 'D:\AndroidSdk\platform-tools\adb.exe'
$pkg = 'dev.storyforge.storyforge_mobile'
$work = 'D:\storyforge\media_test'
$log = "$work\test.log"
$src = '/sdcard/Android/media/com.whatsapp/WhatsApp/Media/WhatsApp Video'
$mobile = Join-Path $PSScriptRoot '..\mobile'
New-Item -ItemType Directory -Force $work | Out-Null
Remove-Item $log, "$work\mA.mp4", "$work\mB.mp4" -ErrorAction SilentlyContinue

$ffmpeg = (Get-Command ffmpeg).Source
& $ffmpeg -hide_banner -loglevel error -y -f lavfi -i "color=c=red:s=640x360:d=5:r=30" -f lavfi -i "sine=frequency=440:duration=5" -shortest -c:v libx264 -pix_fmt yuv420p -c:a aac "$work\red.mp4"
& $ffmpeg -hide_banner -loglevel error -y -f lavfi -i "color=c=blue:s=320x240:d=1:r=10" -f lavfi -i "color=c=green:s=320x240:d=1:r=10" -filter_complex "[0:v][1:v]concat=n=2:v=1[v]" -map "[v]" "$work\bg.gif"

$null = Start-Process -FilePath cmd.exe -WorkingDirectory $mobile -PassThru -WindowStyle Hidden -ArgumentList @(
    '/c', "D:\flutter\bin\flutter.bat test integration_test/media_overlay_smoke_test.dart -d R3CW30GYB4E > $log 2>&1")
function LogText { Get-Content $log -Raw -ErrorAction SilentlyContinue }
function Wait-Log([string]$pattern, [int]$seconds) {
    for ($i = 0; $i -lt $seconds; $i += 2) { if ((LogText) -match $pattern) { return $true }; Start-Sleep -Seconds 2 }
    return $false
}
if (-not (Wait-Log '\+0: [a-z]' 900)) { 'test never started'; Get-Content $log -Tail 20; exit 1 }
# Right after install, run-as can report "unknown package" for a few seconds.
for ($i = 0; $i -lt 30; $i++) { if ((cmd /c "$adb shell run-as $pkg id 2>&1") -match 'uid=') { break }; Start-Sleep -Seconds 2 }
# Exports ask for the notification permission (Android 13+); grant it so no dialog blocks the test.
if (-not $NoGrant) { & $adb shell "pm grant $pkg android.permission.POST_NOTIFICATIONS" 2>$null }
& $adb shell "run-as $pkg mkdir -p files/b1"
& $adb shell "cat '$src/VID-20261126-WA0015.mp4' | run-as $pkg sh -c 'cat > files/b1/long.mp4'"
foreach ($f in 'red.mp4', 'bg.gif') {
    & $adb push "$work\$f" "/data/local/tmp/$f" | Out-Null
    & $adb shell "cat /data/local/tmp/$f | run-as $pkg sh -c 'cat > files/b1/$f'"
}
& $adb shell "run-as $pkg touch files/b1/ready"

if ($NoGrant) {
    # The real permission dialog: screenshot it, tap Allow, then record the export notification.
    for ($i = 0; $i -lt 90; $i++) {
        $w = cmd /c "$adb shell dumpsys window windows 2>&1" | Select-String 'GrantPermissionsActivity'
        if ($w) { break }; Start-Sleep -Seconds 2
    }
    Start-Sleep -Seconds 1
    & $adb shell screencap -p /sdcard/sf_perm.png; & $adb pull /sdcard/sf_perm.png "$work\permission_dialog.png" 2>&1 | Out-Null
    & $adb shell uiautomator dump /sdcard/sf_ui.xml 2>&1 | Out-Null
    $xml = (cmd /c "$adb shell cat /sdcard/sf_ui.xml") -join ''
    $m = [regex]::Match($xml, 'text="Allow"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"')
    if ($m.Success) {
        $x = ([int]$m.Groups[1].Value + [int]$m.Groups[3].Value) / 2
        $y = ([int]$m.Groups[2].Value + [int]$m.Groups[4].Value) / 2
        & $adb shell input tap $x $y
        "PERMISSION dialog shown, tapped Allow at $x,$y"
    } else { 'PERMISSION dialog not found' }
    for ($i = 0; $i -lt 60; $i++) {
        $n = cmd /c "$adb shell dumpsys notification --noredact 2>&1" | Select-String 'Exporting your video|you can leave the app'
        if ($n) { 'NOTIFICATION ' + (($n | Select-Object -First 2 | ForEach-Object { $_.Line.Trim() }) -join ' | '); break }
        Start-Sleep -Seconds 1
    }
    & $adb shell cmd statusbar expand-notifications; Start-Sleep -Seconds 1
    & $adb shell screencap -p /sdcard/sf_notif.png; & $adb pull /sdcard/sf_notif.png "$work\export_notification.png" 2>&1 | Out-Null
    & $adb shell cmd statusbar collapse
}
if (Wait-Log 'EXPORTS_DONE|Some tests failed' $TimeoutSeconds) {
    foreach ($f in 'mA.mp4', 'mB.mp4') {
        cmd /c "$adb exec-out run-as $pkg cat files/b1/out/$f > $work\$f"
    }
}
& $adb shell "run-as $pkg touch files/b1/pulled"
[void](Wait-Log 'All tests passed|Some tests failed' 120)
Get-Content $log | Select-String -Pattern '^(PROBE|PREVIEW|PIXELS|EXPORTS_DONE)|Expected|Actual|reason|All tests|Some tests|Exception' | ForEach-Object { $_.Line }

function Level($file, $from, $len) {
    if (-not (Test-Path $file)) { return 'missing' }
    $o = & $ffmpeg -hide_banner -ss $from -t $len -i $file -vn -af volumedetect -f null - 2>&1 | Select-String 'mean_volume'
    if ($o) { ($o.Line -replace '.*mean_volume:\s*', '').Trim() } else { 'no audio' }
}
"AUDIO A (speech 0%, overlay sound on):  overlay 2.5-5.5 s = $(Level "$work\mA.mp4" 2.5 3)   after 7-13 s = $(Level "$work\mA.mp4" 7 6)"
"AUDIO B (speech 0%, overlay muted):     overlay 2.5-5.5 s = $(Level "$work\mB.mp4" 2.5 3)   after 7-13 s = $(Level "$work\mB.mp4" 7 6)"
