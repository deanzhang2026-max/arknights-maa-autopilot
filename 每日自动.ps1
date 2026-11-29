param(
    [switch]$Force,      # 忽略"今天已跑过"的标记
    [switch]$SkipMaa     # 只拉起模拟器，不启动 MAA（调试用）
)

# ===== 明日方舟每日自动（MuMu 12 + MAA）=====
# 流程：清卡死旧实例 → 等桌面就绪 → 今天跑过没 → 起模拟器（带重试）→ 等 ADB
#       → 检查 MAA 更新 → 对每个账号：切 MAA 配置 → 起 MAA（启动即执行）→ 盯日志等队列跑完 → 关 MAA
#       → 关模拟器 → 所有账号都成功才记"今天已跑"
# 每个账号单独记 logs\.last-run-<配置名>，失败重跑时已跑完的账号会跳过。
# logs\.heartbeat 记录脚本走到哪一步，卡住时看它就知道卡在哪。

$ErrorActionPreference = 'Continue'
$SetupDir = $PSScriptRoot
. (Join-Path $SetupDir '设置.ps1')
. (Join-Path $SetupDir '日志工具.ps1')

$MuMuMgr  = Join-Path $MuMuRoot 'MuMuManager.exe'
$MuMuMain = Join-Path $MuMuRoot 'MuMuNxMain.exe'
$Adb      = Join-Path $MuMuRoot 'adb.exe'

$Maa      = Join-Path $SetupDir 'MAA\MAA.exe'
$MaaCfg   = Join-Path $SetupDir 'MAA\config\gui.new.json'
$MaaGui   = Join-Path $SetupDir 'MAA\debug\gui.log'
$LogDir   = Join-Path $SetupDir 'logs'
$StateFile= Join-Path $LogDir '.last-run'
$BeatFile = Join-Path $LogDir '.heartbeat'
$Log      = Join-Path $LogDir ('daily-' + (Get-Date -Format 'yyyyMMdd') + '.log')

New-Item -ItemType Directory -Force -Path $LogDir | Out-Null

function Log($msg) {
    $line = '[{0:HH:mm:ss}] {1}' -f (Get-Date), $msg
    Write-Host $line
    Add-Content -LiteralPath $Log -Value $line -Encoding UTF8
}
function Beat($stage) {
    try { ('{0}  {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $stage) | Set-Content -LiteralPath $BeatFile -Encoding UTF8 } catch { }
}

$today = Get-GameDay

Beat 'start'
Log "=== 每日自动任务启动（游戏日 $today）==="
$cleaned = Clear-OldLogs
if ($cleaned) { Log "按日志保留设置删掉了 $cleaned 个旧日志" }

if (-not (Test-Path $Maa))     { Log "!! 找不到 $Maa ，先按 README 把 MAA 解压到 MAA 文件夹"; exit 1 }
if (-not (Test-Path $MuMuMgr)) { Log "!! 找不到 $MuMuMgr ，检查 设置.ps1 里的 MuMuRoot"; exit 1 }

# ---------- 0. 清掉卡死的旧实例（跑了 6 小时还没结束的）----------
try {
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue | Where-Object {
        $_.CommandLine -and $_.CommandLine -match '每日自动\.ps1' -and $_.ProcessId -ne $PID
    } | ForEach-Object {
        $age = (Get-Date) - $_.CreationDate
        if ($age.TotalMinutes -gt 360) {
            Log ('结束卡死的旧实例 PID ' + $_.ProcessId + '（已运行 ' + [int]$age.TotalMinutes + ' 分钟）')
            Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
        }
    }
} catch { }
Beat 'stale-cleaned'

# ---------- 0.5 等桌面就绪（刚开机时会话可能还没准备好）----------
$deadline = (Get-Date).AddMinutes(3)
while ((Get-Date) -lt $deadline) {
    if (Get-Process -Name 'explorer' -ErrorAction SilentlyContinue) { break }
    Start-Sleep -Seconds 5
}
Beat 'session-ready'

# ---------- 1. 今天跑过没有 ----------
if (-not $Force -and (Test-Path $StateFile)) {
    $last = (Get-Content $StateFile -Raw -ErrorAction SilentlyContinue).Trim()
    if ($last -eq $today) {
        Log "今天（$today）已经跑过了，跳过。要重跑请加 -Force"
        Beat 'skipped-already-run'
        exit 0
    }
}
Beat 'guard-passed'

# ---------- 2. 模拟器 + ADB（最多 3 次，每次等 5 分钟）----------
$ok = $false
for ($attempt = 1; $attempt -le 3; $attempt++) {
    Log "准备模拟器（第 $attempt 次）"
    Beat "emulator-attempt-$attempt"

    if (-not (Get-Process -Name 'MuMuNxMain' -ErrorAction SilentlyContinue)) {
        Start-Process -FilePath $MuMuMain | Out-Null
        Start-Sleep -Seconds 12
    } else {
        Start-Sleep -Seconds 3
    }

    $started = $false
    try {
        $info = & $MuMuMgr info -v $MuMuIndex 2>&1 | Out-String
        if ($info -match '"is_android_started":\s*true') { $started = $true }
    } catch { }
    if (-not $started) {
        Log '启动安卓设备'
        & $MuMuMgr control -v $MuMuIndex launch 2>&1 | Out-Null
    }

    & $Adb connect $Serial 2>&1 | Out-Null
    $deadline = (Get-Date).AddMinutes(5)
    while ((Get-Date) -lt $deadline) {
        $boot = (& $Adb -s $Serial shell getprop sys.boot_completed 2>&1 | Out-String).Trim()
        if ($boot -eq '1') { $ok = $true; break }
        Start-Sleep -Seconds 6
        & $Adb connect $Serial 2>&1 | Out-Null
    }
    if ($ok) { break }

    Log '模拟器没起来，30 秒后重试'
    Beat "emulator-failed-$attempt"
    Start-Sleep -Seconds 30
}

if (-not $ok) {
    Log '!! 三次都没把模拟器拉起来，本次放弃（不标记已跑），交给看门狗重试'
    Beat 'abort-no-emulator'
    exit 1
}
Log 'ADB 就绪'
Beat 'adb-ready'

if ($SkipMaa) { Log '调试模式：不启动 MAA'; Beat 'debug-skip-maa'; exit 0 }

# ---------- 3. 准备 MAA ----------
$scriptStart = Get-Date
if (Get-Process -Name 'MAA' -ErrorAction SilentlyContinue) {
    Log 'MAA 已在运行，先关掉再重启'
    Get-Process -Name 'MAA' | Stop-Process -Force
    Start-Sleep -Seconds 3
}

# 游戏大版本更新后通常要新版 MAA 才能适配，所以每天先查一下
try {
    Log '检查 MAA 更新…'
    & (Join-Path $SetupDir '更新MAA.ps1') | Out-Null
    Log ('当前 MAA 版本：' + (Get-Item $Maa).VersionInfo.FileVersion)
} catch {
    Log ('MAA 更新检查出错（忽略，继续用现有版本）：' + $_.Exception.Message)
}

function Get-StartUp($cfg, $confName) {
    $conf = $cfg.Configurations.$confName
    if (-not $conf) { return $null }
    return $conf.TaskQueue | Where-Object { $_.'$type' -eq 'StartUpTask' } | Select-Object -First 1
}

# 改配置文件里的 "Current"，MAA 启动时就用这套配置（MAA 必须是关着的）
function Set-MaaCurrent($confName) {
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    $guiJson = Join-Path (Split-Path $MaaCfg) 'gui.json'
    foreach ($f in @($MaaCfg, $guiJson)) {
        if (-not (Test-Path $f)) { continue }
        $text = [IO.File]::ReadAllText($f)
        # gui.new.json 只改顶层（两格缩进）的 Current；gui.json 里只有这一个
        $pattern = if ($f -eq $MaaCfg) { '(?m)^  "Current"\s*:\s*"[^"]*"' } else { '"Current"\s*:\s*"[^"]*"' }
        $evaluator = { param($m) $m.Value -replace '"[^"]*"$', ('"' + $confName + '"') }.GetNewClosure()
        $text = [regex]::Replace($text, $pattern, $evaluator, 'None')
        [IO.File]::WriteAllText($f, $text, $utf8)
    }
    $now = (Get-Content $MaaCfg -Raw -Encoding UTF8 | ConvertFrom-Json).Current
    return ($now -eq $confName)
}

if (-not (Test-Path $MaaCfg)) { Log "!! 找不到 $MaaCfg ，先手动打开一次 MAA 完成初始设置"; exit 1 }
$cfgAll = $null
try { $cfgAll = Get-Content $MaaCfg -Raw -Encoding UTF8 | ConvertFrom-Json } catch { }

# 多号时每个号都必须开了"切换账号"并填了账号名，否则后面的号会跑在第一个号身上
$missing = @($Accounts | Where-Object {
    $st = Get-StartUp $cfgAll $_.Config
    -not ($st -and $st.AccountSwitchEnabled -and $st.AccountName)
})
if ($Accounts.Count -gt 1 -and $missing.Count -gt 0) {
    Log ('有账号没填切换用的账号名（' + (($missing | ForEach-Object { $_.Label }) -join '、') + '），本次只跑' + $Accounts[0].Label)
    $Accounts = @($Accounts[0])
}

function Get-LinesSince($since, $tail) {
    if (-not (Test-Path $MaaGui)) { return @() }
    Get-Content $MaaGui -Encoding UTF8 -Tail $tail -ErrorAction SilentlyContinue | Where-Object {
        $_ -match '^\[(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})' -and ([datetime]::ParseExact($matches[1], 'yyyy-MM-dd HH:mm:ss', $null) -ge $since)
    }
}

# 跑一个账号：切配置 → 起 MAA → 等队列跑完 → 关 MAA。返回是否成功。
function Invoke-MaaAccount($acc) {
    $tag = '【' + $acc.Label + '】'
    if (-not (Set-MaaCurrent $acc.Config)) {
        Log "!! $tag 切换 MAA 配置失败（$($acc.Config)），跳过"
        return $false
    }

    # 队列里最后一个启用的任务名（用来判断"跑完了"）
    $lastTask = $null
    try {
        $cfg = Get-Content $MaaCfg -Raw -Encoding UTF8 | ConvertFrom-Json
        $tasks = $cfg.Configurations.($acc.Config).TaskQueue | Where-Object { $_.IsEnable }
        if ($tasks) { $lastTask = ($tasks | Select-Object -Last 1).Name }
    } catch { }
    if (-not $lastTask) { $lastTask = '更新数据' }
    Log "$tag 队列最后一项：$lastTask"

    $runStart = Get-Date
    $firstStart = $runStart
    Log "$tag 启动 MAA（配置 $($acc.Config)，启动即自动执行）"
    Beat "maa-starting-$($acc.Config)"
    Start-Process -FilePath $Maa -WorkingDirectory (Split-Path $Maa) | Out-Null
    Beat "maa-running-$($acc.Config)"

    $doneAt = $null
    $failed = $false
    $hardDeadline = $runStart.AddMinutes($PerAccountMinutes)
    while ((Get-Date) -lt $hardDeadline) {
        Start-Sleep -Seconds 30

        if (-not (Get-Process -Name 'MAA' -ErrorAction SilentlyContinue)) {
            Log "!! $tag MAA 意外退出（不是正常跑完），算失败"
            $failed = $true
            break
        }
        $recent = Get-LinesSince $runStart 300
        if (-not $recent) { $recent = @() }

        # MAA 启动就崩时进程不会退，只挂着报错窗口——15 分钟还没开始任何任务就当失败
        if (((Get-Date) - $firstStart).TotalMinutes -gt 15 -and -not ($recent | Where-Object { $_ -match '开始任务: ' })) {
            $crash = $recent | Where-Object { $_ -match '\[FTL\]' } | Select-Object -First 1
            Log ("!! $tag MAA 15 分钟没开始任何任务，算失败" + $(if ($crash) { '（日志里有崩溃记录）' } else { '' }))
            $failed = $true
            break
        }

        # 多号时开始唤醒出错 = 没切到这个号，后面的任务会跑在别的号上，立刻停
        if ($Accounts.Count -gt 1 -and ($recent | Where-Object { $_ -match '任务出错: 开始唤醒' })) {
            Log "!! $tag 开始唤醒出错（多半是切换账号失败：登录界面的历史账号里没有这个号），立即停止"
            $failed = $true
            break
        }

        # 队列结束：最后一项完成/出错，或 MAA 报"任务已全部完成"
        if ($recent | Where-Object { $_ -match ("(完成任务|任务出错): " + [regex]::Escape($lastTask)) -or $_ -match '任务已全部完成|任务出错: 仓库识别' }) {
            $doneAt = Get-Date
            Start-Sleep -Seconds 90
            if (Get-LinesSince $doneAt 300 | Where-Object { $_ -match '开始任务: ' }) {
                Log "$tag 检测到队列又开始了，继续等待"
                $doneAt = $null
                $runStart = Get-Date
                continue
            }
            break
        }

        # MAA 自己停了（游戏掉线、被手动停止）就不会再往下跑，别干等到超时
        $stopLine = $recent | Where-Object { $_ -match '游戏掉线，停止任务|<\d+> 已停止\s*$' } | Select-Object -First 1
        if ($stopLine) {
            Log ("!! $tag MAA 中途停止了，算失败：" + $(if ($stopLine -match '游戏掉线') { '游戏掉线（网络或服务器问题）' } else { '队列被停止' }))
            $failed = $true
            break
        }
    }

    if (-not $failed -and -not $doneAt) {
        Log "!! $tag 超过 $PerAccountMinutes 分钟还没跑完，算失败"
        $failed = $true
    }

    # 一个任务都没真正完成（全部报错）也算失败
    $all = Get-LinesSince $firstStart 800
    if (-not $failed) {
        $okCount  = @($all | Where-Object { $_ -match '完成任务: ' }).Count
        $errCount = @($all | Where-Object { $_ -match '任务出错: ' }).Count
        Log "$tag 完成任务 $okCount 个，报错 $errCount 个，用时约 $([int]((Get-Date) - $firstStart).TotalMinutes) 分钟"
        if ($okCount -eq 0) {
            Log "!! $tag 一个任务都没完成，判定失败"
            $failed = $true
        }
    }

    Get-Process -Name 'MAA' -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Seconds 5

    # 名字以"一次性"开头的任务，这一轮完成了就在这个号的配置里关掉（MAA 已关，可以改配置）
    $onceDone = $all | ForEach-Object { if ($_ -match '完成任务: (一次性\S*)') { $matches[1] } } | Select-Object -Unique
    foreach ($n in $onceDone) {
        try {
            & $Python -I (Join-Path $SetupDir '一次性任务.py') done $acc.Config $n 2>&1 | Out-Null
            Log "$tag 一次性任务「$n」已完成，以后不再跑"
        } catch {
            Log "!! $tag 关闭一次性任务「$n」失败（Python 没装好？）：$($_.Exception.Message)"
        }
    }
    return (-not $failed)
}

# ---------- 4. 逐个账号跑 ----------
$failed = $false
foreach ($acc in $Accounts) {
    $accState = Join-Path $LogDir ('.last-run-' + $acc.Config)
    if (-not $Force -and (Test-Path $accState) -and ((Get-Content $accState -Raw).Trim() -eq $today)) {
        Log "【$($acc.Label)】今天已跑过，跳过"
        continue
    }
    $accStart = Get-Date
    $res = @(Invoke-MaaAccount $acc)
    $okAcc = [bool]$res[-1]
    if ($okAcc) {
        $today | Set-Content -LiteralPath $accState -Encoding UTF8
    } else {
        $failed = $true
    }
    # 把这个号刚才干了什么整理进 logs\report-日期.txt（「查看日志」窗口里看）
    try {
        $rep = Write-MaaReport $accStart $acc.Label $okAcc
        if ($rep -match '高级资深干员') { Log "★★ 【$($acc.Label)】公招出了「高级资深干员」tag（必出 6 星），MAA 不会自动招，记得自己去招" }
    } catch { Log ('整理运行记录出错（不影响挂机）：' + $_.Exception.Message) }
    Beat "account-done-$($acc.Config)"
}
Beat 'queue-done'

# 跑完切回第一个号的配置，手动打开 MAA 时看到的还是它
Set-MaaCurrent $Accounts[0].Config | Out-Null

# ---------- 5. 收尾：关 MAA、关模拟器 ----------
Log ("本轮用时约 " + [int]((Get-Date) - $scriptStart).TotalMinutes + " 分钟，开始收尾")

Get-Process -Name 'MAA' -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep -Seconds 3

& $MuMuMgr control -v $MuMuIndex shutdown 2>&1 | Out-Null
Start-Sleep -Seconds 15
if (Get-Process -Name 'MuMuNxDevice' -ErrorAction SilentlyContinue) {
    Log '模拟器还在，再等等'
    Start-Sleep -Seconds 20
    Get-Process -Name 'MuMuNxDevice' -ErrorAction SilentlyContinue | Stop-Process -Force
}
Get-Process -Name 'MuMuNxMain' -ErrorAction SilentlyContinue | Stop-Process -Force

# 收掉 MuMu 的残留后台进程（不动 MuMuRemoteService 这个系统服务）
foreach ($n in @('MuMuNxService', 'MuMuRemoteBackend', 'MumuRemoteHealthd', 'CefViewWing', 'MuMuNxSVC')) {
    Get-Process -Name $n -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
}
Start-Sleep -Seconds 2

$left = Get-Process | Where-Object { $_.ProcessName -match 'MuMu|MAA' } | Select-Object -ExpandProperty ProcessName -Unique
if ($left) { Log ('仍在运行：' + ($left -join ', ')) } else { Log 'MAA 与模拟器均已完全关闭' }

if ($failed) {
    Beat 'failed'
    Log '=== 本轮失败，未标记已跑（看门狗会再试）==='
    exit 1
}

$today | Set-Content -LiteralPath $StateFile -Encoding UTF8
Beat 'finished'
Log '=== 今日任务结束 ==='
