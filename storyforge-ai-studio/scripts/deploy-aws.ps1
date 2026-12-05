# Deploys (or updates) the StoryForge server on AWS Lightsail from this computer.
#   scripts\deploy-aws.ps1 -Ip 13.233.10.20                     # first time and every update
#   scripts\deploy-aws.ps1 -Ip 13.233.10.20 -GpuIp 172.31.5.6    # with the GPU server (private IP)
# Secrets come from the git-ignored .env; the database password is made once and kept in
# D:\storyforge\keys\aws-server.env. They travel over SSH only, never through git.
# See deploy/aws/README.md.
param(
    [Parameter(Mandatory = $true)][string]$Ip,
    [string]$GpuIp = '',
    [string]$Key = 'D:\storyforge\lightsail.pem',
    [string]$Branch = 'feat/on-device-v2'
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$keys = 'D:\storyforge\keys'
New-Item -ItemType Directory -Force $keys | Out-Null

function Read-EnvFile([string]$path) {
    $m = [ordered]@{}
    if (Test-Path $path) {
        foreach ($line in [IO.File]::ReadAllLines($path)) {
            if ($line -match '^\s*([A-Z0-9_]+)=(.*)$') { $m[$Matches[1]] = $Matches[2].Trim() }
        }
    }
    return $m
}
function New-Secret {
    $b = New-Object byte[] 36
    [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($b)
    return [Convert]::ToBase64String($b).Replace('+', 'A').Replace('/', 'B').TrimEnd('=')
}

# SSH refuses a private key that other Windows users can read.
icacls $Key /inheritance:r /grant:r "$($env:USERNAME):(R)" | Out-Null

$dev = Read-EnvFile "$root\.env"
$server = Read-EnvFile "$keys\aws-server.env"
foreach ($k in 'POSTGRES_PASSWORD', 'SECRET_KEY', 'STORAGE_SIGNING_SECRET', 'DUB_GPU_TOKEN') {
    if (-not $server[$k]) { $server[$k] = if ($dev[$k] -and $k -ne 'POSTGRES_PASSWORD') { $dev[$k] } else { New-Secret } }
}
[IO.File]::WriteAllText("$keys\aws-server.env", (($server.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join "`n") + "`n")

$missing = 'SARVAM_API_KEY', 'GEMINI_API_KEY', 'SUPABASE_URL', 'SUPABASE_PUBLISHABLE_KEY' | Where-Object { -not $dev[$_] }
if ($missing) { throw "Set these in $root\.env first: $($missing -join ', ')" }

$domain = ($Ip -replace '\.', '-') + '.sslip.io'
$prod = [ordered]@{
    SF_DOMAIN                = $domain
    POSTGRES_PASSWORD        = $server['POSTGRES_PASSWORD']
    SECRET_KEY               = $server['SECRET_KEY']
    STORAGE_SIGNING_SECRET   = $server['STORAGE_SIGNING_SECRET']
    SUPABASE_URL             = $dev['SUPABASE_URL']
    SUPABASE_PUBLISHABLE_KEY = $dev['SUPABASE_PUBLISHABLE_KEY']
    SUPABASE_SECRET_KEY      = $dev['SUPABASE_SECRET_KEY']
    SARVAM_API_KEY           = $dev['SARVAM_API_KEY']
    GEMINI_API_KEY           = $dev['GEMINI_API_KEY']
    TRANSCRIPTION_PROVIDER   = 'sarvam'
    EDIT_LLM_PROVIDER        = 'gemini'
    DUB_GPU_TOKEN            = $server['DUB_GPU_TOKEN']
    GPU_URL                  = $(if ($GpuIp) { "http://${GpuIp}:8100" } else { '' })
    ENHANCE_PROVIDER         = $(if ($GpuIp) { 'gpu' } else { 'off' })
    # The base file defaults to a Windows folder for local models; none are used on this server.
    STORYFORGE_MODELS_DIR    = '/srv/storyforge/models'
}
$tmp = Join-Path $env:TEMP 'storyforge.env'
[IO.File]::WriteAllText($tmp, (($prod.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join "`n") + "`n")
$setup = Join-Path $env:TEMP 'server-setup.sh'
[IO.File]::WriteAllText($setup, [IO.File]::ReadAllText("$root\deploy\aws\server-setup.sh").Replace("`r`n", "`n"))

$ssh = @('-i', $Key, '-o', 'StrictHostKeyChecking=accept-new', '-o', 'ServerAliveInterval=30')
try {
    & scp @ssh $tmp $setup "ubuntu@${Ip}:~/"
    if ($LASTEXITCODE -ne 0) { throw 'copying to the server failed' }
} finally {
    Remove-Item $tmp -ErrorAction SilentlyContinue
}
& ssh @ssh "ubuntu@$Ip" "BRANCH=$Branch bash ~/server-setup.sh"
if ($LASTEXITCODE -ne 0) { throw 'server setup failed (see above)' }

Write-Output "`nServer: https://$domain"
for ($i = 0; $i -lt 24; $i++) {
    try {
        $info = Invoke-RestMethod "https://$domain/api/v1/system/info" -TimeoutSec 10
        Write-Output "HTTPS works: environment=$($info.environment), sign-in=$([bool]$info.auth.supabase_url), sharpening=$($info.enhance.available)"
        exit 0
    } catch { Start-Sleep -Seconds 5 }
}
Write-Output 'HTTPS is not answering yet: the certificate can take a minute. Check that ports 80 and 443 are open in the Lightsail firewall.'
