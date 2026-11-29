# 运行日志窗口：左边选日期，右边看那天每个号跑了什么；底下设置日志保留多久
# 打开方式：双击 查看日志.cmd
param(
    [switch]$Test,         # -Test：不弹窗，把最近一天的内容打印出来（检查用）
    [string]$Snapshot,     # -Snapshot 图片路径：窗口画成图片后自动关掉（检查用）
    [string]$Day           # -Day 2026-11-23：打开时直接选中这一天
)

$ErrorActionPreference = 'Continue'
. (Join-Path $PSScriptRoot '日志工具.ps1')

function Get-Days {
    $set = @{}
    Get-ChildItem $LogToolLogs -File -ErrorAction SilentlyContinue | ForEach-Object {
        if ($_.Name -match '^daily-(\d{4})(\d{2})(\d{2})\.log$') { $set["$($matches[1])-$($matches[2])-$($matches[3])"] = 1 }
        elseif ($_.Name -match '^report-(\d{4}-\d{2}-\d{2})\.txt$') { $set[$matches[1]] = 1 }
    }
    $set.Keys | Sort-Object -Descending
}

function Get-DayStatus([string]$day) {
    $mark = Join-Path $LogToolLogs '.last-run'
    if ((Test-Path $mark) -and ((Get-Content $mark -Raw).Trim() -eq $day)) { return '✓' }
    $f = Join-Path $LogToolLogs ('daily-' + $day.Replace('-', '') + '.log')
    if (-not (Test-Path $f)) { return '' }
    $t = [IO.File]::ReadAllText($f, [Text.Encoding]::UTF8)
    if ($t -match '今日任务结束') { return '✓' }
    if ($t -match '本轮失败|放弃') { if ($t -match '完成任务 [1-9]\d* 个') { return '△' } else { return '✗' } }
    return '…'
}

function Get-DayText([string]$day, [bool]$detail) {
    $sb = New-Object System.Text.StringBuilder
    $rep = Get-DayReport $day
    if ($rep.Trim()) { [void]$sb.AppendLine($rep.TrimEnd()) } else { [void]$sb.AppendLine('（这一天没有 MAA 运行记录）') }
    if ($detail) {
        foreach ($kind in 'daily', 'watchdog', 'update') {
            $f = Join-Path $LogToolLogs ($kind + '-' + $day.Replace('-', '') + '.log')
            if (Test-Path $f) {
                $title = @{ daily = '主脚本'; watchdog = '看门狗'; update = 'MAA 更新' }[$kind]
                [void]$sb.AppendLine(''); [void]$sb.AppendLine("—— $title ——")
                [void]$sb.AppendLine([IO.File]::ReadAllText($f, [Text.Encoding]::UTF8).TrimEnd())
            }
        }
    }
    return ($sb.ToString() -replace "(?<!`r)`n", "`r`n")
}

if ($Test) {
    $d = @(Get-Days)
    "日期：$($d -join ', ')"
    "保留：$(Get-LogRetention)"
    if ($d) { Get-DayText $d[0] $true }
    exit
}

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()
$font  = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
$mono  = New-Object System.Drawing.Font('Microsoft YaHei UI', 10.5)

$form = New-Object System.Windows.Forms.Form
$form.Text = '明日方舟自动挂机 · 运行日志'
$form.Size = New-Object System.Drawing.Size(1000, 680)
$form.MinimumSize = New-Object System.Drawing.Size(700, 450)
$form.StartPosition = 'CenterScreen'
$form.Font = $font

# 顶部：今天状态
$status = New-Object System.Windows.Forms.Label
$status.Dock = 'Top'; $status.Height = 36; $status.Padding = New-Object System.Windows.Forms.Padding(10, 8, 10, 0)
$status.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 11, [System.Drawing.FontStyle]::Bold)

# 左边：日期列表
$list = New-Object System.Windows.Forms.ListBox
$list.Dock = 'Left'; $list.Width = 170; $list.IntegralHeight = $false

# 右边：内容
$box = New-Object System.Windows.Forms.TextBox
$box.Multiline = $true; $box.ReadOnly = $true; $box.ScrollBars = 'Both'; $box.WordWrap = $true
$box.Dock = 'Fill'; $box.Font = $mono; $box.BackColor = [System.Drawing.Color]::White

# 底部：选项
$bar = New-Object System.Windows.Forms.FlowLayoutPanel
$bar.Dock = 'Bottom'; $bar.Height = 46; $bar.Padding = New-Object System.Windows.Forms.Padding(8, 8, 8, 0)

$detail = New-Object System.Windows.Forms.CheckBox
$detail.Text = '显示详细过程'; $detail.AutoSize = $true; $detail.Margin = New-Object System.Windows.Forms.Padding(0, 4, 24, 0)

$lbl = New-Object System.Windows.Forms.Label
$lbl.Text = '日志保留：'; $lbl.AutoSize = $true; $lbl.Margin = New-Object System.Windows.Forms.Padding(0, 6, 0, 0)

$combo = New-Object System.Windows.Forms.ComboBox
$combo.DropDownStyle = 'DropDownList'; $combo.Width = 190
foreach ($k in $RetentionChoices.Keys) { [void]$combo.Items.Add($RetentionChoices[$k]) }
$keys = @($RetentionChoices.Keys)
$combo.SelectedIndex = [array]::IndexOf($keys, (Get-LogRetention))

$btnClean = New-Object System.Windows.Forms.Button
$btnClean.Text = '立即清理'; $btnClean.AutoSize = $true; $btnClean.Margin = New-Object System.Windows.Forms.Padding(8, 0, 24, 0)
$btnRefresh = New-Object System.Windows.Forms.Button
$btnRefresh.Text = '刷新'; $btnRefresh.AutoSize = $true
$btnFolder = New-Object System.Windows.Forms.Button
$btnFolder.Text = '打开日志文件夹'; $btnFolder.AutoSize = $true

$bar.Controls.AddRange(@($detail, $lbl, $combo, $btnClean, $btnRefresh, $btnFolder))

$form.Controls.Add($box)      # Fill 要先加
$form.Controls.Add($list)
$form.Controls.Add($bar)
$form.Controls.Add($status)

$script:days = @()
function Update-List {
    $sel = $list.SelectedItem
    $script:days = @(Get-Days)
    $list.BeginUpdate(); $list.Items.Clear()
    foreach ($d in $script:days) { [void]$list.Items.Add(('{0}  {1}' -f $d, (Get-DayStatus $d))) }
    $list.EndUpdate()
    $today = Get-GameDay
    $st = Get-DayStatus $today
    $status.Text = '今天（' + $today + '）：' + $(switch ($st) { '✓' { '已跑完 ✓' } '✗' { '失败了，看门狗会再试 ✗' } '△' { '部分账号成功 △（没成功的看门狗会再试）' } '…' { '正在跑…' } default { '还没跑' } })
    $status.ForeColor = $(switch ($st) { '✓' { [System.Drawing.Color]::SeaGreen } '✗' { [System.Drawing.Color]::Firebrick } '△' { [System.Drawing.Color]::DarkOrange } default { [System.Drawing.Color]::DimGray } })
    if ($list.Items.Count) {
        $i = if ($sel) { $list.Items.IndexOf($sel) } else { -1 }
        $list.SelectedIndex = [Math]::Max(0, $i)
    } else { $box.Text = '还没有任何运行记录。' }
}
function Show-Day {
    if ($list.SelectedIndex -lt 0) { return }
    $form.Cursor = 'WaitCursor'
    $box.Text = Get-DayText $script:days[$list.SelectedIndex] $detail.Checked
    $box.SelectionStart = 0; $box.ScrollToCaret()
    $form.Cursor = 'Default'
}

$list.Add_SelectedIndexChanged({ Show-Day })
$detail.Add_CheckedChanged({ Show-Day })
$btnRefresh.Add_Click({ Update-List })
$btnFolder.Add_Click({ New-Item -ItemType Directory -Force -Path $LogToolLogs | Out-Null; Start-Process explorer.exe $LogToolLogs })
$combo.Add_SelectionChangeCommitted({
    try { Set-LogRetention $keys[$combo.SelectedIndex] }
    catch { [System.Windows.Forms.MessageBox]::Show('保存失败：' + $_.Exception.Message) | Out-Null }
})
$btnClean.Add_Click({
    $k = $keys[$combo.SelectedIndex]
    if ($k -eq 'never') { [System.Windows.Forms.MessageBox]::Show('当前设置是"一直保留"，没有要清理的。') | Out-Null; return }
    $ans = [System.Windows.Forms.MessageBox]::Show(('按"' + $RetentionChoices[$k] + '"删除更早的日志？删了找不回来。'), '清理日志', 'YesNo', 'Question')
    if ($ans -ne 'Yes') { return }
    $n = Clear-OldLogs $k
    [System.Windows.Forms.MessageBox]::Show("删除了 $n 个旧日志文件。") | Out-Null
    Update-List
})

$form.Add_Shown({
    Update-List
    if ($Day) { $i = [array]::IndexOf($script:days, $Day); if ($i -ge 0) { $list.SelectedIndex = $i } }
    if ($Snapshot) {
        $form.Refresh(); [System.Windows.Forms.Application]::DoEvents()
        $bmp = New-Object System.Drawing.Bitmap($form.Width, $form.Height)
        $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $form.Width, $form.Height)))
        $bmp.Save($Snapshot, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
        $form.Close()
    }
})
[void]$form.ShowDialog()
