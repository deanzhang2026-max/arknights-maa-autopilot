# 看门狗：主任务没跑成 / 卡死时兜底补跑（由计划任务每天定时触发，时间在 设置.ps1 里）
# 逻辑：今天已跑 → 退出；有实例在跑且正常 → 不插手；实例卡死（MAA 没在跑且心跳 30 分钟没动）→ 杀掉重来；
#       模拟器开着但没有脚本在跑（你可能正在玩）→ 不打扰；都不是 → 触发主任务

$SetupDir = $PSScriptRoot
. (Join-Path $SetupDir '设置.ps1')

$LogDir   = Join-Path $SetupDir 'logs'
$StateFile= Join-Path $LogDir '.last-run'
$BeatFile = Join-Path $LogDir '.heartbeat'
$Log      = Join-Path $LogDir ('watchdog-' + (Get-Date -Format 'yyyyMMdd') + '.log')
$TaskName = 'Arknights-MAA-Daily'

New-Item -ItemType Directory -Force -Path $LogDir | Out-Null

function Log($msg) {
    $line = '[{0:HH:mm:ss}] {1}' -f (Get-Date), $msg
    Write-Host $line
    Add-Content -LiteralPath $Log -Value $line -Encoding UTF8
}

$today = Get-GameDay
if ((Test-Path $StateFile) -and ((Get-Content $StateFile -Raw).Trim() -eq $today)) {
    Log '今天已跑过，看门狗退出'
    exit 0
}

# 有没有正在跑的实例：主任务处于"正在运行"，或者有手动起的脚本进程
$taskRunning = $false
try { $taskRunning = ((Get-ScheduledTask -TaskName $TaskName).State -eq 'Running') } catch { }
$insts = @()
try {
    $insts = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue | Where-Object {
        $_.CommandLine -and $_.CommandLine -match '每日自动\.ps1'
    })
} catch { }

if ($taskRunning -or $insts.Count -gt 0) {
    $maaUp = [bool](Get-Process -Name 'MAA' -ErrorAction SilentlyContinue)
    # 心跳：脚本每走一步都会更新；多号之间切换时 MAA 会短暂关掉，看心跳才不会误杀
    $beatAge = 9999
    if (Test-Path $BeatFile) { $beatAge = ((Get-Date) - (Get-Item $BeatFile).LastWriteTime).TotalMinutes }

    if (-not $maaUp -and $beatAge -gt 30) {
        Log ('主任务好像卡住了（MAA 没在跑，心跳 ' + [int]$beatAge + ' 分钟没动），结束它重来')
        if ($taskRunning) { Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue }
        foreach ($p in $insts) { Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue }
        Start-Sleep -Seconds 5
    } else {
        Log ('主任务正在跑（MAA ' + $(if ($maaUp) { '已启动' } else { '未启动' }) + '，心跳 ' + [int]$beatAge + ' 分钟前），看门狗不插手')
        exit 0
    }
}

# 有人正在玩（模拟器开着、但既没有脚本也没有 MAA 在跑）就别去抢
$emulatorUp = [bool](Get-Process -Name 'MuMuNxDevice' -ErrorAction SilentlyContinue)
if ($emulatorUp -and $insts.Count -eq 0 -and -not (Get-Process -Name 'MAA' -ErrorAction SilentlyContinue)) {
    Log '模拟器开着但没脚本在跑（可能你正在玩），看门狗退让，不打扰'
    exit 0
}

Log '今天还没跑，触发主任务'
Start-ScheduledTask -TaskName $TaskName
Start-Sleep -Seconds 8
$t = Get-ScheduledTaskInfo -TaskName $TaskName
Log ('主任务已触发，State=' + (Get-ScheduledTask -TaskName $TaskName).State + ' LastResult=' + $t.LastTaskResult)
