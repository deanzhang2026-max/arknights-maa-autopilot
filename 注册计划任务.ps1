# 注册两个计划任务（需要管理员权限，双击运行时会弹 UAC）
#   Arknights-MAA-Daily    ：开机登录 3 分钟后 + 每天 $DailyTime，运行 每日自动.ps1
#   Arknights-MAA-Watchdog ：每天 $WatchdogTimes，运行 看门狗.ps1
# 用法：右键 → 使用 PowerShell 运行；加 -DryRun 只显示要注册什么，不真的注册；加 -Remove 删除这两个任务。
param([switch]$DryRun, [switch]$Remove)

$SetupDir = $PSScriptRoot
. (Join-Path $SetupDir '设置.ps1')

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin -and -not $DryRun) {
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $PSCommandPath + '"'))
    if ($Remove) { $argList += '-Remove' }
    Start-Process powershell -Verb RunAs -ArgumentList $argList
    exit
}

if ($Remove) {
    foreach ($n in 'Arknights-MAA-Daily', 'Arknights-MAA-Watchdog') {
        Unregister-ScheduledTask -TaskName $n -Confirm:$false -ErrorAction SilentlyContinue
        Write-Host "已删除 $n"
    }
    Read-Host '按回车关闭' | Out-Null
    exit
}

$user = "$env:USERDOMAIN\$env:USERNAME"
function New-ScriptAction($file) {
    New-ScheduledTaskAction -Execute 'powershell.exe' `
        -Argument ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + (Join-Path $SetupDir $file) + '"')
}
function At($hhmm) { [datetime]::ParseExact($hhmm, 'HH:mm', $null) }

# 以当前用户、最高权限、仅登录时运行（MAA 和模拟器要有桌面才能跑）
$principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest

# ---- 主任务 ----
$logon = New-ScheduledTaskTrigger -AtLogOn -User $user
$logon.Delay = 'PT3M'
$dailyTriggers = @($logon, (New-ScheduledTaskTrigger -Daily -At (At $DailyTime)))
$dailySettings = New-ScheduledTaskSettingsSet -WakeToRun -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
    -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Hours 4) -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 10)

# ---- 看门狗 ----
$dogTriggers = @($WatchdogTimes | ForEach-Object { New-ScheduledTaskTrigger -Daily -At (At $_) })
$dogSettings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
    -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 20)

$plan = @(
    @{ Name = 'Arknights-MAA-Daily';    Action = (New-ScriptAction '每日自动.ps1'); Triggers = $dailyTriggers; Settings = $dailySettings },
    @{ Name = 'Arknights-MAA-Watchdog'; Action = (New-ScriptAction '看门狗.ps1');   Triggers = $dogTriggers;   Settings = $dogSettings }
)

foreach ($t in $plan) {
    $when = ($t.Triggers | ForEach-Object {
        if ($_.CimClass.CimClassName -eq 'MSFT_TaskLogonTrigger') { '登录后 3 分钟' } else { '每天 ' + ([datetime]$_.StartBoundary).ToString('HH:mm') }
    }) -join '、'
    if ($DryRun) {
        Write-Host ("[DryRun] {0}：{1}`n          {2} {3}" -f $t.Name, $when, $t.Action.Execute, $t.Action.Arguments)
        continue
    }
    Register-ScheduledTask -TaskName $t.Name -Action $t.Action -Trigger $t.Triggers -Settings $t.Settings -Principal $principal -Force | Out-Null
    Write-Host "已注册 $($t.Name)：$when"
}

if (-not $DryRun) { Read-Host '完成，按回车关闭' | Out-Null }
