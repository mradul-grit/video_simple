# Runs the B4 on-device check: starts the integration test, feeds it clips, screenshots the preview
# while it plays, then pulls the exported file and probes it with ffprobe (in the worker container).
$adb = 'D:\AndroidSdk\platform-tools\adb.exe'
$pkg = 'dev.storyforge.storyforge_mobile'
$log = 'D:\storyforge\b4_smoke.log'
$src = '/sdcard/Android/media/com.whatsapp/WhatsApp/Media/WhatsApp Video'
$mobile = Join-Path $PSScriptRoot '..\mobile'

Remove-Item $log -ErrorAction SilentlyContinue
$job = Start-Process -FilePath cmd.exe -WorkingDirectory $mobile -PassThru -WindowStyle Hidden -ArgumentList @(
    '/c', "D:\flutter\bin\flutter.bat test integration_test/plan_engine_smoke_test.dart -d R3CW30GYB4E > $log 2>&1")

function Wait-Log([string]$pattern, [int]$seconds) {
    for ($i = 0; $i -lt $seconds; $i += 2) {
        if ((Get-Content $log -Raw -ErrorAction SilentlyContinue) -match $pattern) { return $true }
        Start-Sleep -Seconds 2
    }
    return $false
}

if (-not (Wait-Log 'plan engine' 600)) { Write-Output 'test never started'; exit 1 }
& $adb shell "run-as $pkg mkdir -p files/b1"
& $adb shell "cat '$src/VID-20261126-WA0015.mp4' | run-as $pkg sh -c 'cat > files/b1/long.mp4'"
& $adb shell "cat '$src/VID-20261126-WA0075.mp4' | run-as $pkg sh -c 'cat > files/b1/short.mp4'"
& $adb shell "run-as $pkg touch files/b1/ready"

if (Wait-Log 'PREVIEW_PLAYING' 120) {
    & $adb shell screencap -p /sdcard/b4_preview.png 2>$null
    & $adb pull /sdcard/b4_preview.png D:\storyforge\b4_preview.png 2>&1 | Out-Null
    Write-Output 'screenshot taken'
}
if (Wait-Log 'EXPORT_DONE|Some tests failed' 900) {
    cmd /c "$adb exec-out run-as $pkg cat files/b1/out/export.mp4 > D:\storyforge\b4_export.mp4"
    & $adb shell "run-as $pkg touch files/b1/pulled"
}
[void](Wait-Log 'All tests passed|Some tests failed' 300)
Get-Content $log | Select-String -Pattern 'PLAN|PREVIEW|EXPORT|Exception|Expected|Actual|All tests|Some tests|PlatformException' | ForEach-Object { $_.Line }

Write-Output ("export file: {0} bytes" -f (Get-Item D:\storyforge\b4_export.mp4).Length)
Push-Location (Join-Path $PSScriptRoot '..')
docker compose cp D:\storyforge\b4_export.mp4 worker:/tmp/b4.mp4 2>&1 | Out-Null
docker compose exec -T worker ffprobe -v error -show_entries "stream=codec_name,profile,width,height,r_frame_rate,nb_frames,sample_rate,channels,duration:format=duration,size" -of compact /tmp/b4.mp4
docker compose exec -T worker ffmpeg -v error -y -ss 9 -i /tmp/b4.mp4 -frames:v 1 /tmp/b4_f1.jpg
docker compose exec -T worker ffmpeg -v error -y -ss 24 -i /tmp/b4.mp4 -frames:v 1 /tmp/b4_f2.jpg
docker compose cp worker:/tmp/b4_f1.jpg D:\storyforge\b4_f1.jpg 2>&1 | Out-Null
docker compose cp worker:/tmp/b4_f2.jpg D:\storyforge\b4_f2.jpg 2>&1 | Out-Null
Pop-Location
