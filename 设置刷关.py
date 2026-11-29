"""改所有账号"理智作战"刷的关卡（名为"剿灭"和名字以"一次性"开头的任务不动）

用法（运行前先关掉 MAA）：
    python 设置刷关.py 1-7          → 只刷 1-7
    python 设置刷关.py OS-9 1-7     → 优先刷 OS-9，打不了（活动没开/已结束）自动改刷 1-7

关卡名就是游戏里的关卡编号；活动关卡要等 MAA 识别到活动开放后才能用。
"""
import json, shutil, sys
from datetime import datetime
from pathlib import Path

CFG = Path(__file__).with_name('MAA') / 'config' / 'gui.new.json'
stages = [s.strip() for s in sys.argv[1:] if s.strip()]
if not stages:
    sys.exit(__doc__)

cfg = json.loads(CFG.read_text(encoding='utf-8-sig'))
for conf_name, conf in cfg['Configurations'].items():
    for t in conf['TaskQueue']:
        if t.get('$type') != 'FightTask' or t.get('StagePlan') == ['Annihilation']:
            continue
        if str(t.get('Name', '')).startswith('一次性'):
            continue
        t['StagePlan'] = stages
        # 备选关卡：第一个关卡打不了时依次往后试
        t['UseOptionalStage'] = len(stages) > 1
        print(f'{conf_name}: 刷 {" → ".join(stages)}')

shutil.copy2(CFG, CFG.with_name(CFG.name + '.bak-' + datetime.now().strftime('%Y%m%d-%H%M%S')))
CFG.write_text(json.dumps(cfg, ensure_ascii=False, indent=2), encoding='utf-8')
