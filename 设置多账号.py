"""设置 MAA 多账号（靠游戏登录界面的"历史账号"切换，不需要密码）

用法（运行前先关掉 MAA）：
    python 设置多账号.py Default=1234 小号=5678

每一项是 "MAA配置名=账号名"：
  - 配置不存在就照抄 Default 新建一份（之后可以在 MAA 里单独改它的任务）
  - 账号名填登录界面历史账号里能区分各个号的一段文字，一般是手机号后 4 位
  - 每个配置都会开启"开始唤醒 → 切换账号"
最后别忘了把新配置加进 设置.ps1 的 $Accounts。

注意：每个号都要先在模拟器里手动登录过一次，才会出现在历史账号列表里。
"""
import copy, json, shutil, sys
from datetime import datetime
from pathlib import Path

CFG = Path(__file__).with_name('MAA') / 'config' / 'gui.new.json'

pairs = [a.split('=', 1) for a in sys.argv[1:]]
if not pairs or any(len(p) != 2 or not p[0].strip() or not p[1].strip() for p in pairs):
    sys.exit(__doc__)

cfg = json.loads(CFG.read_text(encoding='utf-8-sig'))
confs = cfg['Configurations']

for conf_name, account in ((c.strip(), a.strip()) for c, a in pairs):
    if conf_name not in confs:
        confs[conf_name] = copy.deepcopy(confs['Default'])
        print(f'新建配置"{conf_name}"（任务列表照抄 Default）')
    startup = next(t for t in confs[conf_name]['TaskQueue'] if t.get('$type') == 'StartUpTask')
    startup['AccountSwitchEnabled'] = True
    startup['AccountName'] = account
    print(f'{conf_name}: 切换账号 → {account}')

shutil.copy2(CFG, CFG.with_name(CFG.name + '.bak-' + datetime.now().strftime('%Y%m%d-%H%M%S')))
CFG.write_text(json.dumps(cfg, ensure_ascii=False, indent=2), encoding='utf-8')

# 旧版 gui.json 里也得有同名配置，否则 MAA 切到这套配置时启动就崩（KeyNotFoundException）
OLD = CFG.with_name('gui.json')
if OLD.exists():
    old = json.loads(OLD.read_text(encoding='utf-8-sig'))
    added = [c for c, _ in pairs if c.strip() not in old.setdefault('Configurations', {})]
    for c in added:
        old['Configurations'][c.strip()] = {}
    if added:
        OLD.write_text(json.dumps(old, ensure_ascii=False, indent=2), encoding='utf-8')
        print('gui.json 已补上配置：' + '、'.join(added))
