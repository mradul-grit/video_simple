"""Adds -NoGrant to run-media-test.ps1: see the real permission dialog and export notification."""

from pathlib import Path

p = Path(__file__).with_name("run-media-test.ps1")
s = p.read_text(encoding="utf-8").replace("\r\n", "\n")


def sub(old: str, new: str) -> None:
    global s
    if new in s:
        return
    if old not in s:
        raise SystemExit(f"missing: {old[:60]}")
    s = s.replace(old, new, 1)


sub("param([int]$TimeoutSeconds = 1500)", "param([int]$TimeoutSeconds = 1500, [switch]$NoGrant)")
sub(
    '& $adb shell "pm grant $pkg android.permission.POST_NOTIFICATIONS" 2>$null',
    'if (-not $NoGrant) { & $adb shell "pm grant $pkg android.permission.POST_NOTIFICATIONS" 2>$null }',
)
sub(
    "if (Wait-Log 'EXPORTS_DONE|Some tests failed' $TimeoutSeconds) {",
    r"""if ($NoGrant) {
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
if (Wait-Log 'EXPORTS_DONE|Some tests failed' $TimeoutSeconds) {""",
)
p.write_text(s, encoding="utf-8")
print("ok")
