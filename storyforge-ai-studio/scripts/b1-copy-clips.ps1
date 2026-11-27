# Feeds the B1 media engine smoke test: waits until the test app is running, copies two
# clips into its external files dir, then signals `ready`. Log: D:\storyforge\b1_smoke.log
param(
    [string]$Log = 'D:\storyforge\b1_smoke.log',
    [string]$Pattern = 'probe, extract audio'
)
$adb = 'D:\AndroidSdk\platform-tools\adb.exe'
$log = $Log
$src = '/sdcard/Android/media/com.whatsapp/WhatsApp/Media/WhatsApp Video'

for ($i = 0; $i -lt 180; $i++) {
    $text = Get-Content $log -Raw -ErrorAction SilentlyContinue
    if ($text -match [regex]::Escape($Pattern)) { break }
    Start-Sleep -Seconds 5
}
Write-Output "test running after about $($i * 5) s"
$pkg = 'dev.storyforge.storyforge_mobile'
& $adb shell "run-as $pkg mkdir -p files/b1"
& $adb shell "cat '$src/VID-20261126-WA0015.mp4' | run-as $pkg sh -c 'cat > files/b1/long.mp4'"
& $adb shell "cat '$src/VID-20261126-WA0075.mp4' | run-as $pkg sh -c 'cat > files/b1/short.mp4'"
& $adb shell "run-as $pkg touch files/b1/ready"
& $adb shell "run-as $pkg ls -l files/b1"

for ($i = 0; $i -lt 180; $i++) {
    $text = Get-Content $log -Raw
    if ($text -match 'All tests passed|Some tests failed') { break }
    Start-Sleep -Seconds 5
}
Get-Content $log | Select-String -Pattern 'PROBE|AUDIO|THUMBS|IMPORT|REOPENED|Exception|Expected|Actual|All tests|Some tests' | ForEach-Object { $_.Line }
