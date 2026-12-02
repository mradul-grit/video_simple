# Phone + dev stack, end to end: integration_test/enhance_cloud_e2e_test.dart, then on this
# computer: the AI export must be frame-aligned with the original export (lip sync) and keep the
# original sound.
#   scripts\run-enhance-e2e.ps1 -Clip D:\storyforge\enh_bench\wa.mp4
param([Parameter(Mandatory = $true)][string]$Clip, [int]$TimeoutSeconds = 3600)
$adb = 'D:\AndroidSdk\platform-tools\adb.exe'
$pkg = 'dev.storyforge.storyforge_mobile'
$work = 'D:\storyforge\enh_bench\e2e'
$log = "$work\test.log"
$mobile = Join-Path $PSScriptRoot '..\mobile'
New-Item -ItemType Directory -Force $work | Out-Null
Remove-Item "$work\*.mp4", $log -ErrorAction SilentlyContinue
& $adb reverse tcp:8000 tcp:8000 | Out-Null
$null = Start-Process -FilePath cmd.exe -WorkingDirectory $mobile -PassThru -WindowStyle Hidden -ArgumentList @(
    '/c', "D:\flutter\bin\flutter.bat test integration_test/enhance_cloud_e2e_test.dart -d R3CW30GYB4E > $log 2>&1")
function LogText { Get-Content $log -Raw -ErrorAction SilentlyContinue }
function Wait-Log([string]$pattern, [int]$seconds) {
    for ($i = 0; $i -lt $seconds; $i += 5) { if ((LogText) -match $pattern) { return $true }; Start-Sleep -Seconds 5 }
    return $false
}
if (-not (Wait-Log '\+0: cut' 1500)) { 'test never started'; Get-Content $log -Tail 20; exit 1 }
for ($i = 0; $i -lt 30; $i++) { if ((cmd /c "$adb shell run-as $pkg id 2>&1") -match 'uid=') { break }; Start-Sleep -Seconds 2 }
& $adb shell "run-as $pkg mkdir -p files/b1/out"
& $adb push $Clip /data/local/tmp/wa.mp4 2>&1 | Out-Null
& $adb shell "cat /data/local/tmp/wa.mp4 | run-as $pkg sh -c 'cat > files/b1/wa.mp4'"
& $adb shell "run-as $pkg touch files/b1/ready"
if (Wait-Log 'EXPORTS_DONE|Some tests failed' $TimeoutSeconds) {
    foreach ($f in 'cut.mp4', 'ai.mp4', 'orig_export.mp4', 'ai_export.mp4') {
        cmd /c "$adb exec-out run-as $pkg cat files/b1/out/$f > $work\$f"
    }
}
& $adb shell "run-as $pkg touch files/b1/pulled"
[void](Wait-Log 'All tests passed|Some tests failed' 180)
Get-Content $log | Select-String -Pattern '^(CUT|JOB|AI|EXPORTS_DONE)|Expected|Actual|All tests|Some tests|Exception' | ForEach-Object { $_.Line }
# NumPy and FFmpeg live in the benchmark container (tools/enhance_bench), which mounts D:\storyforge\enh_bench.
Copy-Item (Join-Path $PSScriptRoot 'check_enhance_sync.py') 'D:\storyforge\enh_bench\check_enhance_sync.py'
docker start sf-bench | Out-Null
docker exec sf-bench python /bench/check_enhance_sync.py /bench/e2e
