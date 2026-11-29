# Prints public signatures of Media3 classes from the cached 1.11.1 AARs (dev helper for the native engine).
# Usage: scripts\media3-api.ps1 androidx.media3.transformer.EditedMediaItemSequence [more classes...]
param([Parameter(ValueFromRemainingArguments = $true)][string[]]$Classes)

$root = "$env:USERPROFILE\.gradle\caches\modules-2\files-2.1\androidx.media3"
$tmp = 'D:\storyforge\m3'
New-Item -ItemType Directory -Force $tmp | Out-Null
foreach ($m in 'media3-transformer', 'media3-effect', 'media3-common', 'media3-exoplayer') {
    $aar = Get-ChildItem "$root\$m\1.11.1" -Recurse -Filter *.aar | Select-Object -First 1
    if ($aar -and -not (Test-Path "$tmp\$m\classes.jar")) {
        Remove-Item "$tmp\$m" -Recurse -Force -ErrorAction SilentlyContinue
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [IO.Compression.ZipFile]::ExtractToDirectory($aar.FullName, "$tmp\$m")
    }
}
$javap = 'C:\Program Files\Microsoft\jdk-21.0.12.101-hotspot\bin\javap.exe'
$cp = (Get-ChildItem $tmp -Recurse -Filter classes.jar | ForEach-Object FullName) -join ';'
foreach ($c in $Classes) {
    "===== $c"
    & $javap -cp $cp $c 2>&1 | Where-Object { $_ -match 'public|protected|Error|not found' }
}
