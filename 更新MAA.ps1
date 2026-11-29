# 检查并自动更新 MAA 本体（只在有新版本时动手，任何一步失败都不影响现有 MAA）
# 用法：每日自动.ps1 每天会调用；也可以单独跑。加 -WhatIfOnly 只检查不安装。
param([switch]$WhatIfOnly)

$SetupDir = $PSScriptRoot
$MaaDir   = Join-Path $SetupDir 'MAA'
$MaaExe   = Join-Path $MaaDir 'MAA.exe'
$LogDir   = Join-Path $SetupDir 'logs'
$Log      = Join-Path $LogDir ('update-' + (Get-Date -Format 'yyyyMMdd') + '.log')
$Api      = 'https://api.github.com/repos/MaaAssistantArknights/MaaAssistantArknights/releases/latest'

New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
function Log($m) {
    $line = '[{0:HH:mm:ss}] {1}' -f (Get-Date), $m
    Write-Host $line
    Add-Content -LiteralPath $Log -Value $line -Encoding UTF8
}

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$ProgressPreference = 'SilentlyContinue'   # 不关进度条的话 Invoke-WebRequest 下载会慢很多
$hasNode = [bool](Get-Command node -ErrorAction SilentlyContinue)
$dlJs = Join-Path $SetupDir 'dl.js'

$localVer = $null
if (Test-Path $MaaExe) { $localVer = (Get-Item $MaaExe).VersionInfo.FileVersion }
Log "本地 MAA 版本：$localVer"

# ---- 查最新版本：先用 PowerShell 自带的；个别电脑 TLS 有问题时，装了 Node.js 就用 Node 再试 ----
$rel = $null
try {
    $rel = Invoke-RestMethod -Uri $Api -Headers @{ 'User-Agent' = 'maa-autopilot' } -TimeoutSec 30
} catch {
    if ($hasNode) {
        try {
            $js = "require('https').get('$Api',{headers:{'User-Agent':'maa-autopilot'}},r=>{let d='';r.on('data',c=>d+=c);r.on('end',()=>console.log(d))}).on('error',()=>process.exit(1))"
            $json = & node -e $js 2>$null
            if ($json) { $rel = ($json -join "`n") | ConvertFrom-Json }
        } catch { }
    }
}
if (-not $rel -or -not $rel.tag_name) { Log '查不到最新版本（网络问题），跳过更新'; exit 0 }

$latest = $rel.tag_name.TrimStart('v')
Log "最新 MAA 版本：$latest"

function Ver([string]$v) {
    if (-not $v) { return [version]'0.0.0' }
    $p = ($v -split '[^0-9.]') | Where-Object { $_ } | Select-Object -First 1
    try { return [version]$p } catch { return [version]'0.0.0' }
}

if ((Ver $latest) -le (Ver $localVer)) { Log '已是最新，无需更新'; exit 0 }
if ($WhatIfOnly) { Log "有新版本 $latest（仅检查，不安装）"; exit 0 }

$asset = $rel.assets | Where-Object { $_.name -like '*win-x64.zip' } | Select-Object -First 1
if (-not $asset) { Log '没找到 win-x64 包，跳过'; exit 0 }

$tmpZip = Join-Path $env:TEMP ('maa_new_' + $latest + '.zip')
Log "下载 $($asset.name) …"
try {
    Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $tmpZip -UseBasicParsing -TimeoutSec 1800
} catch {
    if ($hasNode -and (Test-Path $dlJs)) { & node $dlJs $asset.browser_download_url $tmpZip 2>&1 | Out-Null }
}
if (-not (Test-Path $tmpZip) -or (Get-Item $tmpZip).Length -lt 50MB) { Log '下载失败或不完整，跳过更新'; exit 0 }

$newDir = Join-Path $env:TEMP ('maa_new_' + $latest)
if (Test-Path $newDir) { Remove-Item $newDir -Recurse -Force }
Expand-Archive -LiteralPath $tmpZip -DestinationPath $newDir -Force
if (-not (Test-Path (Join-Path $newDir 'MAA.exe'))) { Log '解压后没有 MAA.exe，跳过更新'; exit 0 }

# ---- 替换：先备份旧版（只留最近一份），再覆盖程序文件（保留 config / cache / debug）----
Get-Process -Name 'MAA' -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep -Seconds 2

Get-ChildItem $SetupDir -Directory -Filter 'MAA_bak_*' -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
$backup = Join-Path $SetupDir ('MAA_bak_' + ($localVer -replace '[^\d.]', ''))
Log "备份旧版到 $backup"
Copy-Item $MaaDir $backup -Recurse -Force -ErrorAction SilentlyContinue

robocopy $newDir $MaaDir /E /R:1 /W:1 /XD config cache debug /NFL /NDL /NJH /NJS /NP | Out-Null
Log "覆盖完成（robocopy=$LASTEXITCODE）"

$v2 = (Get-Item $MaaExe).VersionInfo.FileVersion
Log "更新后版本：$v2"
if ((Ver $v2) -le (Ver $localVer)) { Log ('!! 更新没生效，旧版备份在 ' + $backup); exit 1 }

Remove-Item $tmpZip -Force -ErrorAction SilentlyContinue
Remove-Item $newDir -Recurse -Force -ErrorAction SilentlyContinue
Log '更新成功'
