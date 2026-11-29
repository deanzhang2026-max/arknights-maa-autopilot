# ===== 所有要按自己电脑改的东西都在这里 =====
# 其它脚本开头都会读这个文件，改完不用动别的地方。

# MuMu 模拟器 12 的 nx_main 目录（里面有 MuMuManager.exe、MuMuNxMain.exe、adb.exe）
$MuMuRoot  = 'C:\Program Files\Netease\MuMu\nx_main'
# 用第几个模拟器实例（多开器里的编号，默认 0）
$MuMuIndex = 0
# 这个实例的 ADB 地址（MuMu 多开器 → 实例右边的 ADB 按钮能看到；0 号实例一般是 16384）
$Serial    = '127.0.0.1:16384'

# Python 3 的命令名或完整路径（只有"一次性任务"自动关闭会用到）
$Python    = 'python'

# 要跑的账号。每个账号 = MAA 里的一套配置（配置名要和 MAA 里一模一样）。
# 只跑一个号就只留第一行；多号用 设置多账号.py 先建好配置再加在这里。
$Accounts = @(
    @{ Label = '大号'; Config = 'Default' }
    # , @{ Label = '小号'; Config = '小号' }
)

# 每个账号最多等多少分钟（正常 20~30 分钟跑完一轮）
$PerAccountMinutes = 100

# 日志保留多久：day 每天清理（只留当天）/ week 一周 / month 一个月 / never 一直保留。也可以在「查看日志」窗口里改
$LogRetention = 'month'

# 计划任务时间（注册计划任务.ps1 用，按本机时间写）
$DailyTime     = '07:10'              # 主任务兜底时间（另外开机登录 3 分钟后也会跑）
$WatchdogTimes = @('09:00', '19:00')  # 看门狗检查时间，选你电脑一般开着的时候

# "游戏日"：官服每天北京时间 04:00 重置。按 UTC 算，跟本机时区无关。
# 凌晨 00:00~04:00（北京时间）跑的仍算前一天，不会被误判成"今天已跑"。
function Get-GameDay {
    [DateTime]::UtcNow.AddHours(8 - 4).ToString('yyyy-MM-dd')
}
