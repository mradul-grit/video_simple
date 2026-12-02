# Runs integration_test/enhance_timing_test.dart on the connected phone: the clip and an AI
# picture made from it go in, exports with both pictures come out, and the computer checks they
# show the same frames at the same moments with the same sound.
#   scripts\run-enhance-timing.ps1 -Clip D:\storyforge\enh_bench\wa_e2e.mp4 -Ai D:\storyforge\enh_bench\e2e\ai.mp4
param(
    [Parameter(Mandatory = $true)][string]$Clip,
    [Parameter(Mandatory = $true)][string]$Ai,
    [int]$TimeoutSeconds = 1200
)
$adb = 'D:\AndroidSdk\platform-tools\adb.exe'
$pkg = 'dev.storyforge.storyforge_mobile'
$work = 'D:\storyforge\enh_bench\timing'
$log = "$work\test.log"
$mobile = Join-Path $PSScriptRoot '..\mobile'
New-Item -ItemType Directory -Force $work | Out-Null
Remove-Item "$work\*.mp4", $log -ErrorAction SilentlyContinue
$null = Start-Process -FilePath cmd.exe -WorkingDirectory $mobile -PassThru -WindowStyle Hidden -ArgumentList @(
    '/c', "D:\flutter\bin\flutter.bat test integration_test/enhance_timing_test.dart -d R3CW30GYB4E > $log 2>&1")
function LogText { Get-Content $log -Raw -ErrorAction SilentlyContinue }
function Wait-Log([string]$pattern, [int]$seconds) {
    for ($i = 0; $i -lt $seconds; $i += 3) { if ((LogText) -match $pattern) { return $true }; Start-Sleep -Seconds 3 }
    return $false
}
if (-not (Wait-Log '\+0: AI picture' 1500)) { 'test never started'; Get-Content $log -Tail 20; exit 1 }
for ($i = 0; $i -lt 30; $i++) { if ((cmd /c "$adb shell run-as $pkg id 2>&1") -match 'uid=') { break }; Start-Sleep -Seconds 2 }
& $adb shell "run-as $pkg mkdir -p files/b1/out"
foreach ($pair in @(@($Clip, 'wa.mp4'), @($Ai, 'ai.mp4'))) {
    & $adb push $pair[0] "/data/local/tmp/$($pair[1])" 2>&1 | Out-Null
    & $adb shell "cat /data/local/tmp/$($pair[1]) | run-as $pkg sh -c 'cat > files/b1/$($pair[1])'"
}
& $adb shell "run-as $pkg touch files/b1/ready"
if (Wait-Log 'TIMING_DONE|Some tests failed' $TimeoutSeconds) {
    $names = (cmd /c "$adb shell run-as $pkg ls files/b1/out") -split "`r?`n" | Where-Object { $_ -like '*.mp4' }
    foreach ($f in $names) { cmd /c "$adb exec-out run-as $pkg cat files/b1/out/$f > $work\$f" }
}
& $adb shell "run-as $pkg touch files/b1/pulled"
[void](Wait-Log 'All tests passed|Some tests failed' 180)
Get-Content $log | Select-String -Pattern '^(CUT|PREVIEW|TIMING_DONE)|Expected|Actual|All tests|Some tests|Exception' | ForEach-Object { $_.Line }
# The server's result for the cut, for the server-side comparison.
Copy-Item $Ai "$work\ai.mp4" -Force
# NumPy, OpenCV and FFmpeg live in the benchmark container (tools/enhance_bench), which mounts D:\storyforge\enh_bench.
Copy-Item (Join-Path $PSScriptRoot 'check_enhance_sync.py') 'D:\storyforge\enh_bench\check_enhance_sync.py' -Force
docker start sf-bench | Out-Null
docker exec sf-bench python /bench/check_enhance_sync.py /bench/timing
