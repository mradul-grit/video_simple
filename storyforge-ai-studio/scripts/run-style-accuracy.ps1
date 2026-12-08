# Measures the 45 synthetic style references on the Z Flip 4 and compares them with the known values.
#   scripts\run-style-accuracy.ps1                       # all fixtures
#   scripts\run-style-accuracy.ps1 -Only punch_in,headline
# Report: D:\storyforge\style_accuracy\report.md (and report.json). Raw results: ...\results\<name>.json.
#
# SAFETY. The phone has the owner's release build (account and projects). This script never runs
# `adb uninstall` and never clears data (`pm clear`). It only ever installs with `adb install -r`,
# which keeps data and fails instead of removing the app. Before it changes anything on the phone
# it refuses to go on unless:
#   * the app is installed, and the phone is R3CW30GYB4E;
#   * the signing certificate of the APK Flutter will install equals the installed app's, and also
#     equals that of D:\storyforge\StoryForge-1.0-test.apk (so the final restore can succeed);
#   * the version code of the test build is not below the installed one and not above the one
#     that gets restored (a downgrade would fail, and Flutter answers a failed install by uninstalling).
# The test build is installed here first with `adb install -r`. Flutter then only reinstalls the same
# file. `flutter drive` runs with --keep-app-running, so it never uninstalls the app at the end.
# Afterwards (always, also after an error or Ctrl+C) the owner's StoryForge-1.0-test.apk goes back
# with `adb install -r`, the app is started, pidof must find it, and the first-install time must be
# unchanged (an uninstall would reset it).
param(
    [string]$Serial = 'R3CW30GYB4E',
    [string[]]$Only = @(),
    [int]$TimeoutSeconds = 3600
)
$ErrorActionPreference = 'Continue'
$pkg = 'dev.storyforge.storyforge_mobile'
$adb = 'D:\AndroidSdk\platform-tools\adb.exe'
$flutter = 'D:\flutter\bin\flutter.bat'
$restoreApk = 'D:\storyforge\StoryForge-1.0-test.apk'
$fixtures = 'D:\storyforge\style_fixtures'
$work = 'D:\storyforge\style_accuracy'
$resultsDir = Join-Path $work 'results'
$log = Join-Path $work 'flutter_drive.log'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$mobile = Join-Path $repo 'mobile'
$python = Join-Path $repo 'backend\.venv\Scripts\python.exe'
$builtApk = Join-Path $mobile 'build\app\outputs\flutter-apk\app-profile.apk'
# The app's own folder on shared storage. run-as only works on debuggable builds, and this build is not.
$remote = "/sdcard/Android/data/$pkg/files/b1"

function Say([string]$text, [string]$color = 'Gray') { Write-Host $text -ForegroundColor $color }
function Refuse([string]$why) {
    Say "REFUSED: $why" 'Red'
    Say 'Nothing was changed on the phone.' 'Red'
    exit 1
}
function Adb {
    $out = & $adb -s $Serial @args 2>&1 | ForEach-Object { "$_" }
    $script:AdbExit = $LASTEXITCODE
    return ($out -join "`n")
}
function Get-Certs([string]$apk) {
    $text = (& $apksigner verify --print-certs $apk 2>&1 | ForEach-Object { "$_" }) -join "`n"
    $found = [regex]::Matches($text, 'certificate SHA-256 digest:\s*([0-9a-fA-F]+)') | ForEach-Object { $_.Groups[1].Value.ToLower() }
    if (-not $found) { return $null }
    return (@($found) | Sort-Object) -join ','
}
function Get-Badging([string]$apk) {
    $text = (& $aapt dump badging $apk 2>&1 | ForEach-Object { "$_" }) -join "`n"
    $m = [regex]::Match($text, "package: name='([^']+)' versionCode='(\d+)' versionName='([^']*)'")
    if (-not $m.Success) { return $null }
    return @{ Package = $m.Groups[1].Value; Code = [int64]$m.Groups[2].Value; Name = $m.Groups[3].Value }
}
function Get-PkgInfo {
    $text = Adb shell "dumpsys package $pkg"
    $code = [regex]::Match($text, 'versionCode=(\d+)')
    $name = [regex]::Match($text, 'versionName=(\S+)')
    $first = [regex]::Matches($text, 'firstInstallTime=([^\r\n]+)') | ForEach-Object { $_.Groups[1].Value.Trim() }
    $last = [regex]::Matches($text, 'lastUpdateTime=([^\r\n]+)') | ForEach-Object { $_.Groups[1].Value.Trim() }
    $uid = [regex]::Match($text, 'userId=(\d+)')
    return @{
        Code = if ($code.Success) { [int64]$code.Groups[1].Value } else { $null }
        Name = if ($name.Success) { $name.Groups[1].Value } else { '' }
        FirstInstall = ($first -join ' | ')
        LastUpdate = ($last -join ' | ')
        Uid = if ($uid.Success) { $uid.Groups[1].Value } else { '' }
    }
}

# ------------------------------------------------------------------ checks (nothing changes on the phone)
foreach ($tool in @($adb, $flutter, $python)) { if (-not (Test-Path $tool)) { Refuse "missing $tool" } }
$buildTools = Get-ChildItem 'D:\AndroidSdk\build-tools' -Directory -ErrorAction SilentlyContinue |
    Where-Object { Test-Path (Join-Path $_.FullName 'apksigner.bat') } | Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1
if (-not $buildTools) { Refuse 'apksigner.bat not found under D:\AndroidSdk\build-tools' }
$apksigner = Join-Path $buildTools.FullName 'apksigner.bat'
$aapt = Join-Path $buildTools.FullName 'aapt.exe'
if (-not (Test-Path $aapt)) { Refuse "aapt.exe not found in $($buildTools.FullName)" }
if (-not (Test-Path $restoreApk)) { Refuse "$restoreApk not found. It is the build that gets put back afterwards." }
# Only the existence of the key file is checked here. Its contents are never read by this script.
if (-not (Test-Path (Join-Path $mobile 'android\key.properties'))) {
    Refuse 'mobile\android\key.properties is missing, so the test build would be debug-signed and would not install over the release build.'
}
$names = @(Get-ChildItem $fixtures -Directory -ErrorAction SilentlyContinue | Where-Object { Test-Path (Join-Path $_.FullName 'ref.mp4') } | ForEach-Object { $_.Name })
if ($Only.Count -gt 0) {
    $unknown = @($Only | Where-Object { $names -notcontains $_ })
    $names = @($names | Where-Object { $Only -contains $_ })
    if ($unknown.Count -gt 0) { Refuse "no such fixture: $($unknown -join ', ')" }
}
if ($names.Count -eq 0) { Refuse "no fixtures in $fixtures. Run scripts\make-style-fixtures.ps1 first." }
New-Item -ItemType Directory -Force $work | Out-Null

$devices = (& $adb devices 2>&1 | ForEach-Object { "$_" }) -join "`n"
if ($devices -notmatch "(?m)^$([regex]::Escape($Serial))\s+device\s*$") {
    Say $devices
    Refuse "$Serial is not connected and authorised (see adb devices above)."
}
Say "Phone $Serial is connected." 'Green'

$battery = Adb shell 'dumpsys battery'
$level = [regex]::Match($battery, 'level:\s*(\d+)')
if ($level.Success) {
    $pct = [int]$level.Groups[1].Value
    if ($pct -lt 20) { Say "WARNING: battery is at $pct%. Charge the phone first: the analysis takes several minutes." 'Yellow' }
    else { Say "Battery: $pct%" 'Green' }
} else { Say 'WARNING: battery level could not be read.' 'Yellow' }

if ((Adb shell "pm path $pkg") -notmatch 'package:') { Refuse "$pkg is not installed. This script only updates the owner's installed app." }
$before = Get-PkgInfo
Say "Installed app: version $($before.Name) (code $($before.Code)), first installed $($before.FirstInstall), last updated $($before.LastUpdate), uid $($before.Uid)" 'Cyan'
if ($null -eq $before.Code -or -not $before.FirstInstall) { Refuse 'could not read the installed app version or first-install time from dumpsys.' }

$restore = Get-Badging $restoreApk
if ($null -eq $restore -or $restore.Package -ne $pkg) { Refuse "$restoreApk is not an APK of $pkg." }
if ($restore.Code -lt $before.Code) { Refuse "$restoreApk (code $($restore.Code)) is older than the installed app (code $($before.Code)): putting it back would be a downgrade." }

# The installed app's certificate: pull its APK (a copy; nothing on the phone changes) and read it.
$paths = (Adb shell "pm path $pkg") -split "`n" | ForEach-Object { ($_ -replace '^package:', '').Trim() } | Where-Object { $_ }
$basePath = $paths | Where-Object { $_ -match 'base\.apk$' } | Select-Object -First 1
if (-not $basePath) { $basePath = $paths | Select-Object -First 1 }
$installedCopy = Join-Path $work 'installed_base.apk'
Remove-Item $installedCopy -ErrorAction SilentlyContinue
[void](Adb pull $basePath $installedCopy)
if (-not (Test-Path $installedCopy)) { Refuse 'could not copy the installed APK to read its certificate.' }
$certInstalled = Get-Certs $installedCopy
$certRestore = Get-Certs $restoreApk
if (-not $certInstalled -or -not $certRestore) { Refuse 'apksigner could not read a certificate (is Java available?).' }
if ($certInstalled -ne $certRestore) { Refuse "$restoreApk is signed with a different key than the installed app, so it could not be put back over it." }
Say "Installed app certificate (SHA-256): $certInstalled" 'Cyan'

# ------------------------------------------------------------------ build, signed with the release key
Remove-Item $builtApk -ErrorAction SilentlyContinue
Say 'Building the test APK (profile mode, signed with the release key)...' 'Cyan'
Push-Location $mobile
try {
    & $flutter build apk --profile --target integration_test/style_accuracy_test.dart --target-platform android-arm64 `
        --build-number $restore.Code --build-name $restore.Name
    $buildExit = $LASTEXITCODE
} finally { Pop-Location }
if ($buildExit -ne 0 -or -not (Test-Path $builtApk)) { Refuse 'flutter build apk failed (see above).' }

$built = Get-Badging $builtApk
if ($null -eq $built -or $built.Package -ne $pkg) { Refuse "the built APK is not $pkg." }
$certBuilt = Get-Certs $builtApk
if ($certBuilt -ne $certInstalled) {
    Refuse "the built APK is signed with a different key ($certBuilt) than the installed app ($certInstalled). Installing it would make Flutter uninstall the app and delete its data."
}
if ($built.Code -lt $before.Code) { Refuse "the built APK (code $($built.Code)) is older than the installed app (code $($before.Code))." }
if ($built.Code -gt $restore.Code) { Refuse "the built APK (code $($built.Code)) is newer than $restoreApk (code $($restore.Code)): the final restore would be a downgrade." }
Say "Signing check passed: the test build has the installed app's certificate; version code $($built.Code)." 'Green'

# ------------------------------------------------------------------ run (the phone changes from here)
$touched = $false
$runOk = $false
$drive = $null
try {
    # Test files only, in the app's own b1 folder. Never the app's real data.
    # If adb (not the app) created the app's external folder, it belongs to "shell" and the app cannot
    # read it. Such a folder only ever holds this script's files/b1, so it is removed and the app
    # creates it again itself. A folder that holds anything else is left alone.
    $appDir = "/sdcard/Android/data/$pkg"
    $owner = (Adb shell "stat -c %U $appDir").Trim()
    if ($script:AdbExit -eq 0 -and $owner -eq 'shell') {
        $other = (Adb shell "ls -A $appDir; ls -A $appDir/files") -split "`n" | ForEach-Object { $_.Trim() } |
            Where-Object { $_ -and $_ -ne 'files' -and $_ -ne 'b1' }
        if ($other) { throw "$appDir belongs to shell and holds other files ($($other -join ', ')); not touching it." }
        [void](Adb shell "rm -rf $appDir")
        Say "Removed the adb-created $appDir (test files only); the app creates it again." 'Yellow'
    }
    [void](Adb shell "rm -rf $remote/style_fixtures $remote/style_results $remote/ready $remote/pulled $remote/waiting")
    # The same for b1 itself (test files only): if adb made it, the app could not write into it.
    if ((Adb shell "stat -c %U $remote").Trim() -eq 'shell') {
        $other = (Adb shell "ls -A $remote") -split "`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ }
        if ($other) { throw "$remote belongs to shell and holds other files ($($other -join ', ')); not touching it." }
        [void](Adb shell "rmdir $remote")
    }

    $touched = $true
    $installOut = Adb install -r -t $builtApk
    if ($installOut -notmatch 'Success') { throw "adb install -r of the test build failed (the installed app is untouched): $installOut" }
    Say 'Test build installed as an update (data kept).' 'Green'

    Remove-Item $log -ErrorAction SilentlyContinue
    Remove-Item $resultsDir -Recurse -Force -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Force $resultsDir | Out-Null
    $driveCmd = "`"$flutter`" drive --profile --driver test_driver/integration_test.dart --target integration_test/style_accuracy_test.dart " +
        "-d $Serial --use-application-binary `"$builtApk`" --keep-app-running > `"$log`" 2>&1"
    $drive = Start-Process -FilePath cmd.exe -WorkingDirectory $mobile -PassThru -WindowStyle Hidden -ArgumentList @('/s', '/c', "`"$driveCmd`"")
    Say "Test started. Log: $log" 'Cyan'

    # The test creates the app's folder and writes "waiting"; only then are the fixtures pushed.
    # (ls would print "...waiting: No such file", so test -f is used.)
    $waitUntil = (Get-Date).AddSeconds(600)
    while ((Get-Date) -lt $waitUntil -and (Adb shell "test -f $remote/waiting && echo HAVE_WAITING") -notmatch 'HAVE_WAITING') {
        if ($drive.HasExited) { throw 'the test ended before it created its folder (see the log)' }
        Start-Sleep -Seconds 3
    }
    if ((Adb shell "test -f $remote/waiting && echo HAVE_WAITING") -notmatch 'HAVE_WAITING') { throw 'the test did not create its folder within 10 minutes' }
    # style_results is made by the test. Folders and files adb makes belong to shell (mode 770), so
    # after the push they are opened for reading (chmod 755), or the app could not see them.
    [void](Adb shell "mkdir -p $remote/style_fixtures")
    Say "Pushing $($names.Count) fixtures..." 'Cyan'
    foreach ($n in $names) {
        [void](Adb shell "mkdir -p $remote/style_fixtures/$n")
        foreach ($f in 'ref.mp4', 'known.json') {
            $src = Join-Path (Join-Path $fixtures $n) $f
            if (Test-Path $src) {
                $out = Adb push $src "$remote/style_fixtures/$n/$f"
                if ($script:AdbExit -ne 0) { throw "adb push failed for $n/$f : $out" }
            }
        }
    }
    $out = Adb shell "chmod -R 755 $remote/style_fixtures"
    if ($script:AdbExit -ne 0) { throw "chmod of the fixtures failed: $out" }
    [void](Adb shell "touch $remote/ready")

    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    $done = $false
    $lastCount = -1
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Seconds 5
        $listing = Adb shell "ls $remote/style_results"
        if ($listing -match '_done\.json') { $done = $true; break }
        $count = @($listing -split "`n" | Where-Object { $_ -match '\.json$' }).Count
        if ($count -ne $lastCount) { Say "  $count of $($names.Count) analysed"; $lastCount = $count }
        if ($drive.HasExited -and $listing -notmatch '_done\.json') {
            Start-Sleep -Seconds 5
            if ((Adb shell "ls $remote/style_results") -notmatch '_done\.json') {
                Say 'The test ended before it finished. Log tail:' 'Red'
                if (Test-Path $log) { Get-Content $log -Tail 30 }
                throw 'the test run ended without results'
            }
        }
    }
    if (-not $done) { throw "no result after $TimeoutSeconds seconds" }

    $files = (Adb shell "ls $remote/style_results") -split "`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '\.json$' }
    foreach ($f in $files) { [void](Adb pull "$remote/style_results/$f" (Join-Path $resultsDir $f)) }
    Remove-Item (Join-Path $resultsDir '_done.json') -ErrorAction SilentlyContinue
    $pulledCount = @(Get-ChildItem $resultsDir -Filter *.json).Count
    Say "Pulled $pulledCount result files to $resultsDir" 'Green'
    [void](Adb shell "touch $remote/pulled")
    if ($null -ne $drive -and -not $drive.WaitForExit(180000)) { Say 'The test did not exit; stopping it.' 'Yellow'; & taskkill /T /F /PID $drive.Id | Out-Null }
    $runOk = $true
} catch {
    Say "ERROR: $($_.Exception.Message)" 'Red'
} finally {
    if ($null -ne $drive -and -not $drive.HasExited) { & taskkill /T /F /PID $drive.Id 2>&1 | Out-Null }
    # ------------------------------------------------------------------ always put the owner's app back
    $restoreOk = $false
    if ($touched) {
        Say 'Putting the normal app back (adb install -r, data kept)...' 'Cyan'
        $out = Adb install -r $restoreApk
        if ($out -match 'Success') {
            [void](Adb shell "monkey -p $pkg -c android.intent.category.LAUNCHER 1")
            $pid1 = ''
            for ($i = 0; $i -lt 6 -and -not $pid1; $i++) { Start-Sleep -Seconds 3; $pid1 = (Adb shell "pidof $pkg").Trim() }
            $after = Get-PkgInfo
            $same = ($after.FirstInstall -eq $before.FirstInstall) -and ($after.Uid -eq $before.Uid)
            Say "App now: version $($after.Name) (code $($after.Code)), first installed $($after.FirstInstall), uid $($after.Uid)"
            if ($pid1) { Say "App is running (pid $pid1)." 'Green' } else { Say 'App is NOT running (is the phone locked? open it by hand).' 'Yellow' }
            if ($same) { Say 'First-install time and uid are unchanged: the app was never uninstalled.' 'Green' }
            else { Say "FIRST-INSTALL TIME OR UID CHANGED (was $($before.FirstInstall) / $($before.Uid)). The app may have been reinstalled." 'Red' }
            $restoreOk = $same -and [bool]$pid1
        } else {
            Say "RESTORE FAILED: $out" 'Red'
            Say "Run by hand (keeps data): $adb -s $Serial install -r $restoreApk   Never uninstall." 'Red'
        }
    } else {
        Say 'The phone was not changed.' 'Green'
        $restoreOk = $true
    }
}

# ------------------------------------------------------------------ compare
if (Test-Path $resultsDir) {
    & $python (Join-Path $PSScriptRoot 'compare_style_accuracy.py') --fixtures $fixtures --results $resultsDir --out $work
}
if ($runOk -and $restoreOk) { exit 0 }
exit 1
