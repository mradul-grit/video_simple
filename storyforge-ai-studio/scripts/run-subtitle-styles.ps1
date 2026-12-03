# Exports every subtitle style on the connected phone and compares it with the Flutter preview.
#   scripts\run-subtitle-styles.ps1
# Writes D:\storyforge\subtitle_styles\<style>.png: top row the preview overlay on the plain video,
# bottom row the export, at output frames 19, 35, 43, 62 and 120 (30 fps). Also prints PSNR per frame.
param([int]$TimeoutSeconds = 1500)
$adb = 'D:\AndroidSdk\platform-tools\adb.exe'
$pkg = 'dev.storyforge.storyforge_mobile'
$test = 'integration_test/subtitle_styles_smoke_test.dart'
$log = 'D:\storyforge\subtitle_styles_smoke_test.log'
$work = 'D:\storyforge\subtitle_styles'
$src = '/sdcard/Android/media/com.whatsapp/WhatsApp/Media/WhatsApp Video'
$mobile = Join-Path $PSScriptRoot '..\mobile'
$frames = 19, 35, 43, 62, 120

Remove-Item $log -ErrorAction SilentlyContinue
if (Test-Path $work) { Remove-Item "$work\*" -Recurse -Force } else { New-Item -ItemType Directory $work | Out-Null }
$null = Start-Process -FilePath cmd.exe -WorkingDirectory $mobile -PassThru -WindowStyle Hidden -ArgumentList @(
    '/c', "D:\flutter\bin\flutter.bat test $test -d R3CW30GYB4E > $log 2>&1")
function LogText { Get-Content $log -Raw -ErrorAction SilentlyContinue }
function Wait-Log([string]$pattern, [int]$seconds) {
    for ($i = 0; $i -lt $seconds; $i += 3) { if ((LogText) -match $pattern) { return $true }; Start-Sleep -Seconds 3 }
    return $false
}
if (-not (Wait-Log '\+0: subtitle styles' 900)) { 'test never started'; Get-Content $log -Tail 20; exit 1 }
for ($i = 0; $i -lt 30; $i++) { if ((cmd /c "$adb shell run-as $pkg id 2>&1") -match 'uid=') { break }; Start-Sleep -Seconds 2 }
& $adb shell "pm grant $pkg android.permission.POST_NOTIFICATIONS" 2>$null
& $adb shell "run-as $pkg mkdir -p files/b1"
& $adb shell "cat '$src/VID-20261126-WA0015.mp4' | run-as $pkg sh -c 'cat > files/b1/long.mp4'"
& $adb shell "run-as $pkg touch files/b1/ready"

if (-not (Wait-Log 'STYLES_READY|Some tests failed' $TimeoutSeconds)) { 'no result'; Get-Content $log -Tail 20; exit 1 }
$names = (cmd /c "$adb shell run-as $pkg ls files/b1/styles") -split "`r?`n" | Where-Object { $_ -match '\.(mp4|png)$' }
foreach ($f in $names) { cmd /c "$adb exec-out run-as $pkg cat files/b1/styles/$f > $work\$f" }
"pulled $($names.Count) files"
& $adb shell "run-as $pkg touch files/b1/pulled"
[void](Wait-Log 'All tests passed|Some tests failed' 120)
Get-Content $log | Select-String -Pattern '^(EXPORTS|PREVIEWS) |Exception|Expected|Actual|All tests|Some tests' | ForEach-Object { $_.Line }

$select = ($frames | ForEach-Object { "eq(n\,$_)" }) -join '+'
foreach ($mp4 in Get-ChildItem "$work\*.mp4") {
    $n = $mp4.BaseName
    ffmpeg -v error -y -i $mp4.FullName -vf "select=$select" -fps_mode passthrough "$work\$($n)_exp_%d.png"
}
foreach ($mp4 in Get-ChildItem "$work\*.mp4" | Where-Object BaseName -ne 'base') {
    $n = $mp4.BaseName
    $in = @(); $f = @(); $k = 0
    for ($i = 0; $i -lt $frames.Count; $i++) {
        $in += '-i', "$work\base_exp_$($i + 1).png", '-i', "$work\$($n)_$($frames[$i]).png", '-i', "$work\$($n)_exp_$($i + 1).png"
        $f += "[$($k)][$($k + 1)]overlay=format=auto,scale=270:480[p$i]"
        $f += "[$($k + 2)]scale=270:480[e$i]"
        $k += 3
    }
    $last = $frames.Count - 1
    $f += ((0..$last | ForEach-Object { "[p$_]" }) -join '') + "hstack=$($frames.Count)[top]"
    $f += ((0..$last | ForEach-Object { "[e$_]" }) -join '') + "hstack=$($frames.Count)[bottom]"
    $f += '[top][bottom]vstack=2'
    ffmpeg -v error -y @in -filter_complex ($f -join ';') "$work\$n.png"
    # How close the preview (on the plain video) is to the export, per compared frame.
    $scores = for ($i = 0; $i -lt $frames.Count; $i++) {
        $r = ffmpeg -hide_banner -i "$work\base_exp_$($i + 1).png" -i "$work\$($n)_$($frames[$i]).png" -i "$work\$($n)_exp_$($i + 1).png" `
            -filter_complex '[0][1]overlay=format=auto[p];[p]format=yuv420p[a];[2]format=yuv420p[b];[a][b]psnr' -f null - 2>&1 |
            Select-String 'average:([0-9.inf]+)'
        if ($r) { $r.Matches[0].Groups[1].Value } else { '?' }
    }
    "{0,-18} PSNR {1}" -f $n, ($scores -join ' ')
}