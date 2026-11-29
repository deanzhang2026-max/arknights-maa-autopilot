"""一次性任务：名字以"一次性"开头的刷关任务，成功跑完一次后由每日脚本自动关掉

用法（运行前先关掉 MAA）：
    python 一次性任务.py add SSReopen-OS 一次性-OS1到9
        → 所有账号都在"理智作战"前面加一个任务（例子：复刻活动 OS 的 1~9 关各打一遍）
    python 一次性任务.py done Default 一次性-OS1到9
        → 把 Default 配置里这个任务关掉（每日脚本跑成功后会自动调用）

关卡写法见 MAA 文档，例如 SSReopen-XX 表示"复刻活动 XX 的 1~9 关各一次"。
"""
import copy, json, shutil, sys
from datetime import datetime
from pathlib import Path

CFG = Path(__file__).with_name('MAA') / 'config' / 'gui.new.json'
cfg = json.loads(CFG.read_text(encoding='utf-8-sig'))
confs = cfg['Configurations']
cmd = sys.argv[1] if len(sys.argv) > 1 else ''

if cmd == 'add' and len(sys.argv) == 4:
    stage, name = sys.argv[2], sys.argv[3]
    if not name.startswith('一次性'):
        sys.exit('任务名要以"一次性"开头，每日脚本才认得出来')
    for conf_name, conf in confs.items():
        queue = conf['TaskQueue']
        existing = [t for t in queue if t.get('Name') == name]
        if existing:
            existing[0]['IsEnable'] = True
            existing[0]['StagePlan'] = [stage]
            print(f'{conf_name}: 已有"{name}"，重新启用')
            continue
        fights = [i for i, t in enumerate(queue) if t.get('$type') == 'FightTask']
        if not fights:
            print(f'{conf_name}: 没有刷理智任务，跳过')
            continue
        task = copy.deepcopy(queue[fights[-1]])
        task.update({'Name': name, 'StagePlan': [stage], 'UseOptionalStage': False,
                     'EnableTimesLimit': False, 'UseMedicine': False, 'UseStone': False,
                     'EnableTargetDrop': False, 'IsEnable': True})
        # 放在最后一个刷关任务（理智作战）前面：先打这一遍，剩下的理智再去刷
        queue.insert(fights[-1], task)
        print(f'{conf_name}: 加上"{name}"（{stage}）')
elif cmd == 'done' and len(sys.argv) == 4:
    conf_name, name = sys.argv[2], sys.argv[3]
    hit = [t for t in confs.get(conf_name, {}).get('TaskQueue', []) if t.get('Name') == name and t.get('IsEnable')]
    if not hit:
        sys.exit(0)
    for t in hit:
        t['IsEnable'] = False
    print(f'{conf_name}: "{name}" 已完成，关掉')
else:
    sys.exit(__doc__)

shutil.copy2(CFG, CFG.with_name(CFG.name + '.bak-' + datetime.now().strftime('%Y%m%d-%H%M%S')))
CFG.write_text(json.dumps(cfg, ensure_ascii=False, indent=2), encoding='utf-8')
