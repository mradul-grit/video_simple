# Let a phone on the same Wi-Fi reach the local StoryForge API, and print the address to enter
# in the app (sign-in screen or Settings: "Change server").
#
# Usage: powershell -File scripts/dev-lan.ps1 [-Address 192.168.1.20]
#        powershell -File scripts/dev-lan.ps1 -Stop      # back to loopback only
#
# The API is published on this one address, not on every interface; Postgres and Redis stay
# on loopback. Everyone on this Wi-Fi can reach the development API, and development sign-in
# has no password, so use it only on a network you trust, such as your own phone's hotspot.
# Containers are recreated only where the port binding changes; images are not rebuilt and
# volumes are untouched.
param([string]$Address = "", [switch]$Stop)
$ErrorActionPreference = "Stop"
Set-Location (Split-Path -Parent $PSScriptRoot)

if ($Stop) {
  $env:STORYFORGE_API_BIND = "127.0.0.1"
  docker compose up -d --no-build
  Write-Host "API published on http://127.0.0.1:8000 only (emulator and USB with adb reverse)."
  return
}

if (-not $Address) {
  # The connected adapter with a default gateway: the network the computer is using now.
  $cfg = Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway -and $_.NetAdapter.Status -eq "Up" } |
    Select-Object -First 1
  if (-not $cfg) { throw "No connected network with a gateway. Join the Wi-Fi or pass -Address." }
  $Address = ($cfg.IPv4Address | Where-Object { $_.IPAddress -notlike "169.254.*" } | Select-Object -First 1).IPAddress
  Write-Host "Using $Address on '$($cfg.InterfaceAlias)'."
}

$env:STORYFORGE_API_BIND = $Address
docker compose up -d --no-build
$url = "http://${Address}:8000"
$ok = $false
for ($i = 0; $i -lt 40 -and -not $ok; $i++) {
  try { $ok = (Invoke-RestMethod "$url/api/v1/health/live" -TimeoutSec 3).status -eq "ok" } catch { Start-Sleep 2 }
}
if (-not $ok) { throw "The API did not answer on $url/api/v1/health/live. Check 'docker compose logs api'." }

$category = (Get-NetConnectionProfile | Where-Object { $_.IPv4Connectivity -ne "Disconnected" } | Select-Object -First 1).NetworkCategory
Write-Host ""
Write-Host "API reachable at $url"
Write-Host "On the phone (same Wi-Fi): StoryForge > Change server > $url"
if ($category -eq "Public") {
  Write-Host "Windows treats this network as Public. Docker Desktop's own firewall rule normally lets the"
  Write-Host "phone in; if it still cannot connect, check that rule (com.docker.backend) in Windows Defender Firewall."
}
Write-Host "Back to loopback only: powershell -File scripts/dev-lan.ps1 -Stop"
