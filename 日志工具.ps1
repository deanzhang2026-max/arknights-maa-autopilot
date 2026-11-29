# 日志工具：从 MAA 日志里整理"每天跑了什么"，以及按设置清理旧日志
# 被 每日自动.ps1 和 运行日志.ps1 调用（dot-source），自己不单独运行。

$LogToolDir  = $PSScriptRoot
$LogToolLogs = Join-Path $LogToolDir 'logs'
$LogToolGui  = Join-Path $LogToolDir 'MAA\debug\gui.log'
$LogToolSet  = Join-Path $LogToolDir '设置.ps1'

# 游戏日：北京时间 04:00 重置（设置.ps1 里有同名函数时以它为准）
if (-not (Get-Command Get-GameDay -ErrorAction SilentlyContinue)) {
    function Get-GameDay { [DateTime]::UtcNow.AddHours(8 - 4).ToString('yyyy-MM-dd') }
}

$RetentionChoices = [ordered]@{
    'day'   = '每天清理（只留当天）'
    'week'  = '保留一周'
    'month' = '保留一个月'
    'never' = '一直保留'
}

# ---- 保留设置：存在 设置.ps1 的 $LogRetention 一行里 ----
function Get-LogRetention {
    if (Test-Path $LogToolSet) {
        $m = Select-String -LiteralPath $LogToolSet -Pattern "^\s*\`$LogRetention\s*=\s*'(\w+)'" -Encoding UTF8 | Select-Object -First 1
        if ($m -and $RetentionChoices.Contains($m.Matches[0].Groups[1].Value)) { return $m.Matches[0].Groups[1].Value }
    }
    return 'month'
}

function Set-LogRetention([string]$value) {
    if (-not $RetentionChoices.Contains($value)) { throw "不认识的保留方式：$value" }
    $line = "`$LogRetention = '$value'   # 日志保留：day 每天清理 / week 一周 / month 一个月 / never 一直保留"
    $bom = New-Object System.Text.UTF8Encoding($true)
    $text = if (Test-Path $LogToolSet) { [IO.File]::ReadAllText($LogToolSet) } else { '' }
    if ($text -match "(?m)^\s*\`$LogRetention\s*=.*$") {
        $text = [regex]::Replace($text, "(?m)^\s*\`$LogRetention\s*=.*$", $line.Replace('$', '$$'))
    } else {
        $text = $text.TrimEnd() + "`r`n`r`n" + $line + "`r`n"
    }
    [IO.File]::WriteAllText($LogToolSet, $text, $bom)
}

# ---- 清理：按文件名里的日期删 daily/watchdog/update/report 日志 ----
function Clear-OldLogs([string]$retention = (Get-LogRetention)) {
    $keepDays = @{ day = 1; week = 7; month = 30 }[$retention]
    if (-not $keepDays) { return 0 }
    $today = [datetime]::ParseExact((Get-GameDay), 'yyyy-MM-dd', $null)
    $cut = $today.AddDays(1 - $keepDays)   # 这一天及以后的保留
    $n = 0
    Get-ChildItem $LogToolLogs -File -ErrorAction SilentlyContinue | ForEach-Object {
        $d = $null
        if ($_.Name -match '^(daily|watchdog|update)-(\d{8})\.log$') { $d = [datetime]::ParseExact($matches[2], 'yyyyMMdd', $null) }
        elseif ($_.Name -match '^report-(\d{4}-\d{2}-\d{2})\.txt$') { $d = [datetime]::ParseExact($matches[1], 'yyyy-MM-dd', $null) }
        if ($d -and $d -lt $cut) { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue; $n++ }
    }
    return $n
}

# ---- 读 MAA 日志：只要主界面那一栏（TaskQueueViewModel）的消息，多行消息合并 ----
function Get-MaaEntries([datetime]$since, [datetime]$until = [datetime]::MaxValue) {
    if (-not (Test-Path $LogToolGui)) { return @() }
    $out = New-Object System.Collections.Generic.List[object]
    $cur = $null
    foreach ($line in [IO.File]::ReadAllLines($LogToolGui, [Text.Encoding]::UTF8)) {
        if ($line -match '^\[(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})\.\d+\]\[\w+\]\[(\w+)\]\s+<\d+> ?(.*)$') {
            $t = [datetime]::ParseExact($matches[1], 'yyyy-MM-dd HH:mm:ss', $null)
            if ($matches[2] -eq 'TaskQueueViewModel' -and $t -ge $since -and $t -le $until) {
                $cur = [pscustomobject]@{ Time = $t; Text = $matches[3].Trim(); Body = New-Object System.Collections.Generic.List[string] }
                $out.Add($cur)
            } else { $cur = $null }
        } elseif ($cur -and $line.Trim()) {
            $cur.Body.Add($line.Trim())
        }
    }
    return $out
}

# ---- 把一轮的 MAA 日志整理成人能看懂的几行 ----
function Format-MaaRun([datetime]$since, [datetime]$until, [string]$label, [bool]$ok) {
    $es = @(Get-MaaEntries $since $until)
    $done = New-Object System.Collections.Generic.List[string]
    $errs = New-Object System.Collections.Generic.List[string]
    $stages = [ordered]@{}           # 关卡 → @{Times; Sanity; Drops}
    $pendTimes = 0; $pendSanity = 0
    $facilities = @{}
    $recruits = 0; $tags6 = 0; $tags5 = 0
    $notes = New-Object System.Collections.Generic.List[string]

    foreach ($e in $es) {
        $t = $e.Text
        if ($t -match '^完成任务: (.+)$')     { if (-not $done.Contains($matches[1])) { $done.Add($matches[1]) } }
        elseif ($t -match '^任务出错: (.+)$') { if (-not $errs.Contains($matches[1])) { $errs.Add($matches[1]) } }
        elseif ($t -match '^开始行动 (\d+)(?:~(\d+))? 次, -(\d+)理智') {
            $lo = [int]$matches[1]; $hi = if ($matches[2]) { [int]$matches[2] } else { $lo }
            $pendTimes += ($hi - $lo + 1); $pendSanity += [int]$matches[3]
        }
        elseif ($t -match '^(\S+) 掉落统计:') {
            $s = $matches[1]
            if (-not $stages.Contains($s)) { $stages[$s] = @{ Times = 0; Sanity = 0; Drops = @() } }
            $stages[$s].Times += $pendTimes; $stages[$s].Sanity += $pendSanity
            $pendTimes = 0; $pendSanity = 0
            # 掉落统计是这一关累计的总数，取最后一次即可
            $stages[$s].Drops = @($e.Body | ForEach-Object { if ($_ -notmatch '^当前次数' -and $_ -match '^(.+?)\s*:\s*(\d+)') { "$($matches[1]) $($matches[2])" } })
        }
        elseif ($t -match '^当前设施: (.+)$') { $facilities[$matches[1]] = 1 }
        elseif ($t -match '^已确认招募') { $recruits++ }
        elseif ($t -match '^6 ★ Tags') { $tags6++ }
        elseif ($t -match '^5 ★ Tags') { $tags5++ }
        elseif ($t -match '本周剿灭已完成') { $notes.Add('剿灭：本周已打满，跳过') }
        elseif ($t -match '剿灭' -and $t -match '跳过') { $notes.Add('剿灭：' + $t) }
        elseif ($t -match '游戏掉线|已停止') { $notes.Add($t) }
    }

    $sb = New-Object System.Text.StringBuilder
    $span = if ($es.Count) { '{0:HH:mm} – {1:HH:mm}（{2} 分钟）' -f $es[0].Time, $es[-1].Time, [int]($es[-1].Time - $es[0].Time).TotalMinutes } else { '没有找到 MAA 日志' }
    [void]$sb.AppendLine(('【{0}】{1}  {2}' -f $label, $span, $(if ($ok) { '✓ 成功' } else { '✗ 失败' })))

    foreach ($s in $stages.Keys) {
        $v = $stages[$s]
        [void]$sb.AppendLine(('  ▶ 刷 {0} × {1} 次，用掉 {2} 理智' -f $s, $v.Times, $v.Sanity))
        if ($v.Drops) { [void]$sb.AppendLine('     掉落：' + ($v.Drops -join '、')) }
    }
    foreach ($n in $notes) { [void]$sb.AppendLine('  · ' + $n) }
    if ($facilities.Count) { [void]$sb.AppendLine(('  ▶ 基建换班：{0} 个设施' -f $facilities.Count)) }
    if ($recruits -or $tags6 -or $tags5) { [void]$sb.AppendLine(('  ▶ 公招：招了 {0} 个' -f $recruits)) }
    if ($tags6) { [void]$sb.AppendLine('  ★★ 出现「高级资深干员」tag（必出 6 星）！MAA 不会自动招，记得自己上号招，时间拉满 9 小时') }
    if ($tags5) { [void]$sb.AppendLine('  ★ 出现「资深干员」tag（必出 5 星以上），可以自己去招') }
    if ($done.Count) { [void]$sb.AppendLine('  ✓ 完成：' + ($done -join '、')) }
    if ($errs.Count) { [void]$sb.AppendLine('  ✗ 出错：' + ($errs -join '、')) }
    return $sb.ToString()
}

# ---- 没有 report 文件的日子（比如装这个功能之前）：按 daily 日志里每个号的起止时间，现场从 MAA 日志整理 ----
function Get-DayReport([string]$gameDay) {
    $rep = Join-Path $LogToolLogs ('report-' + $gameDay + '.txt')
    if (Test-Path $rep) { return [IO.File]::ReadAllText($rep, [Text.Encoding]::UTF8) }

    $dailyFile = Join-Path $LogToolLogs ('daily-' + $gameDay.Replace('-', '') + '.log')
    if (-not (Test-Path $dailyFile)) { return '' }
    $day = [datetime]::ParseExact($gameDay, 'yyyy-MM-dd', $null)
    $runs = New-Object System.Collections.Generic.List[object]
    $open = $null
    foreach ($l in [IO.File]::ReadAllLines($dailyFile, [Text.Encoding]::UTF8)) {
        if ($l -notmatch '^\[(\d{2}:\d{2}:\d{2})\] (.*)$') { continue }
        $t = $day.Add([timespan]::Parse($matches[1])); $msg = $matches[2]
        if ($msg -match '【(.+?)】\s*启动 MAA') {
            $open = [pscustomobject]@{ Label = $matches[1]; Start = $t; End = $null; Ok = $false }
            $runs.Add($open)
        } elseif ($open -and $msg -match ('【' + [regex]::Escape($open.Label) + '】')) {
            if ($msg -match '^!!') { $open.End = $t; $open = $null }
            elseif ($msg -match '完成任务 (\d+) 个') { $open.End = $t; $open.Ok = ([int]$matches[1] -gt 0); $open = $null }
        }
    }
    $sb = New-Object System.Text.StringBuilder
    foreach ($r in $runs) {
        $end = if ($r.End) { $r.End } else { $r.Start.AddHours(2) }
        [void]$sb.AppendLine((Format-MaaRun $r.Start $end $r.Label $r.Ok))
    }
    return $sb.ToString()
}

# ---- 每日自动.ps1 每跑完一个号调用一次：把整理结果追加到当天的 report 文件 ----
function Write-MaaReport([datetime]$since, [string]$label, [bool]$ok) {
    New-Item -ItemType Directory -Force -Path $LogToolLogs | Out-Null
    $file = Join-Path $LogToolLogs ('report-' + (Get-GameDay) + '.txt')
    $text = Format-MaaRun $since (Get-Date) $label $ok
    Add-Content -LiteralPath $file -Value $text -Encoding UTF8
    return $text
}
