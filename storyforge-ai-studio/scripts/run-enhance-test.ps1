# Runs integration_test/enhance_smoke_test.dart on the connected phone with real footage, pulls
# the exports and measures them (tools/enhance_bench/measure.py in the benchmark container).
#   scripts\run-enhance-test.ps1 -Real D:\storyforge\enh_bench\wa.mp4 -Synth D:\storyforge\enh_bench\cam1_720.mp4
param(
    [Parameter(Mandatory = $true)][string]$Real,
    [Parameter(Mandatory = $true)][string]$Synth,
    [double]$RealStart = 60,
    [int]$TimeoutSeconds = 1500
)
$adb = 'D:\AndroidSdk\platform-tools\adb.exe'
$pkg = 'dev.storyforge.storyforge_mobile'
$work = 'D:\storyforge\enh_bench\phone'
$log = "$work\test.log"
$mobile = Join-Path $PSScriptRoot '..\mobile'
New-Item -ItemType Directory -Force $work | Out-Null
Remove-Item "$work\*.mp4", $log -ErrorAction SilentlyContinue
# 6 s of the real clip, copied without re-encoding (the phone sees the original quality).
& ffmpeg -hide_banner -loglevel error -y -ss $RealStart -i $Real -t 6 -c copy -an "$work\real.mp4"
Copy-Item $Synth "$work\synth.mp4"
$null = Start-Process -FilePath cmd.exe -WorkingDirectory $mobile -PassThru -WindowStyle Hidden -ArgumentList @(
    '/c', "D:\flutter\bin\flutter.bat test integration_test/enhance_smoke_test.dart -d R3CW30GYB4E > $log 2>&1")
function LogText { Get-Content $log -Raw -ErrorAction SilentlyContinue }
function Wait-Log([string]$pattern, [int]$seconds) {
    for ($i = 0; $i -lt $seconds; $i += 2) { if ((LogText) -match $pattern) { return $true }; Start-Sleep -Seconds 2 }
    return $false
}
if (-not (Wait-Log '\+0: enhance' 900)) { 'test never started'; Get-Content $log -Tail 20; exit 1 }
for ($i = 0; $i -lt 30; $i++) { if ((cmd /c "$adb shell run-as $pkg id 2>&1") -match 'uid=') { break }; Start-Sleep -Seconds 2 }
& $adb shell "run-as $pkg mkdir -p files/b1/out"
foreach ($f in 'real.mp4', 'synth.mp4') {
    & $adb push "$work\$f" "/data/local/tmp/$f" 2>&1 | Out-Null
    & $adb shell "cat /data/local/tmp/$f | run-as $pkg sh -c 'cat > files/b1/$f'"
}
& $adb shell "run-as $pkg touch files/b1/ready"
if (Wait-Log 'EXPORTS_DONE|Some tests failed' $TimeoutSeconds) {
    $names = (cmd /c "$adb shell run-as $pkg ls files/b1/out") -split "`r?`n" | Where-Object { $_ -like '*.mp4' }
    foreach ($f in $names) { cmd /c "$adb exec-out run-as $pkg cat files/b1/out/$f > $work\$f" }
}
& $adb shell "run-as $pkg touch files/b1/pulled"
[void](Wait-Log 'All tests passed|Some tests failed' 120)
Get-Content $log | Select-String -Pattern '^(DEVICE|PREVIEW|EXPORT)|Expected|Actual|All tests|Some tests|Exception' | ForEach-Object { $_.Line }
Get-ChildItem "$work\*.mp4" | ForEach-Object { '{0,-24} {1,10}' -f $_.Name, $_.Length }
