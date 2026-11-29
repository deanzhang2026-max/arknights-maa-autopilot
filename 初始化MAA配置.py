"""把 MAA 的配置调成"无人值守"能用的样子（运行前先关掉 MAA）

前提：已经手动打开过一次 MAA，在里面选好了「官服」和「MuMu 模拟器 12」，然后关掉。

用法：
    python 初始化MAA配置.py
    python 初始化MAA配置.py "D:\\MuMu\\nx_main" 127.0.0.1:16384     ← MuMu 不在默认位置时

做了什么（所有配置都改）：
  1. 启动 MAA 后立刻自动开始跑（不用点"开始"）；不让 MAA 自己去开模拟器（交给每日自动.ps1）
  2. 连接方式固定为 MuMu 12 的 adb 和地址
  3. 在"理智作战"前面加一个每天打 1 次的"剿灭"任务（已有就不动）
  4. 理智作战没设关卡的话设成 1-7
"""
import copy, json, shutil, sys
from datetime import datetime
from pathlib import Path

CFG = Path(__file__).with_name('MAA') / 'config' / 'gui.new.json'
mumu = sys.argv[1] if len(sys.argv) > 1 else r'C:\Program Files\Netease\MuMu\nx_main'
addr = sys.argv[2] if len(sys.argv) > 2 else '127.0.0.1:16384'

if not CFG.exists():
    sys.exit(f'找不到 {CFG}\n先手动打开一次 MAA 完成初始设置，再关掉它运行这个脚本。')

cfg = json.loads(CFG.read_text(encoding='utf-8-sig'))
for name, conf in cfg['Configurations'].items():
    gui = conf.setdefault('Gui', {})

    su = gui.setdefault('StartUpSettings', {})
    su['RunDirectly'] = True
    su['StartEmulator'] = False

    cs = gui.setdefault('ConnectSettings', {})
    cs.update({'AutoDetect': False, 'AlwaysAutoDetect': False, 'Config': 'General',
               'AdbPath': str(Path(mumu) / 'adb.exe'), 'Address': addr, 'AddressHistory': [addr]})
    mu = cs.setdefault('Extras', {}).setdefault('MuMuEmulator12', {})
    mu.update({'IsEnabled': True, 'EmulatorPath': mumu})
    mu.setdefault('InstanceIndex', 0)

    queue = conf['TaskQueue']
    fights = [i for i, t in enumerate(queue) if t.get('$type') == 'FightTask']
    if fights:
        main = queue[fights[-1]]
        if not main.get('StagePlan'):
            main['StagePlan'] = ['1-7']
        if not any(t.get('StagePlan') == ['Annihilation'] for t in queue):
            ann = copy.deepcopy(main)
            ann.update({'Name': '剿灭', 'StagePlan': ['Annihilation'], 'UseCustomAnnihilation': True,
                        'AnnihilationStage': 'Annihilation', 'EnableTimesLimit': True, 'TimesLimit': 1,
                        'UseOptionalStage': False, 'UseMedicine': False, 'UseStone': False,
                        'EnableTargetDrop': False, 'IsEnable': True})
            queue.insert(fights[0], ann)
            print(f'{name}: 加上每日剿灭')
    print(f'{name}: 启动即执行、ADB = {addr}')

shutil.copy2(CFG, CFG.with_name(CFG.name + '.bak-' + datetime.now().strftime('%Y%m%d-%H%M%S')))
CFG.write_text(json.dumps(cfg, ensure_ascii=False, indent=2), encoding='utf-8')
print('完成。打开 MAA 看一眼任务列表，按需要勾选基建、公招、信用商店、领奖励等。')
