# Sets up the StoryForge GPU service on the EC2 GPU instance from this computer.
#   scripts\deploy-gpu.ps1 -Ip 3.110.20.30          # the instance's public IP (it changes on each start)
# Then point the main server at its private IP: scripts\deploy-aws.ps1 -Ip <lightsail> -GpuIp <private>.
# The access token is the one in D:\storyforge\keys\aws-server.env (made by deploy-aws.ps1).
param(
    [Parameter(Mandatory = $true)][string]$Ip,
    [string]$Key = 'D:\storyforge\gpu.pem',
    [string]$Branch = 'feat/on-device-v2'
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$serverEnv = 'D:\storyforge\keys\aws-server.env'
if (-not (Test-Path $serverEnv)) { throw "Run scripts\deploy-aws.ps1 first (it makes $serverEnv)." }
$token = ([IO.File]::ReadAllLines($serverEnv) | Where-Object { $_ -like 'DUB_GPU_TOKEN=*' }) -replace '^DUB_GPU_TOKEN=', ''
if (-not $token) { throw "DUB_GPU_TOKEN is missing from $serverEnv" }

icacls $Key /inheritance:r /grant:r "$($env:USERNAME):(R)" | Out-Null
$tmp = Join-Path $env:TEMP 'gpu.env'
[IO.File]::WriteAllText($tmp, "DUB_GPU_TOKEN=$token`n")
$setup = Join-Path $env:TEMP 'gpu-setup.sh'
[IO.File]::WriteAllText($setup, [IO.File]::ReadAllText("$root\deploy\aws\gpu-setup.sh").Replace("`r`n", "`n"))

$ssh = @('-i', $Key, '-o', 'StrictHostKeyChecking=accept-new', '-o', 'ServerAliveInterval=30')
try {
    & scp @ssh $tmp $setup "ubuntu@${Ip}:~/"
    if ($LASTEXITCODE -ne 0) { throw 'copying to the GPU server failed' }
} finally {
    Remove-Item $tmp -ErrorAction SilentlyContinue
}
& ssh @ssh "ubuntu@$Ip" "BRANCH=$Branch bash ~/gpu-setup.sh"
if ($LASTEXITCODE -ne 0) { throw 'GPU setup failed (see above)' }
