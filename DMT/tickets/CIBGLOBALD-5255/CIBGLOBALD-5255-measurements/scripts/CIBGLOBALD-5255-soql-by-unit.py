import sys, re, collections
path = sys.argv[1]
test = None; phase = 'setup'; stack = []; flows = []
counts = collections.OrderedDict()
detail = collections.defaultdict(collections.Counter)
for line in open(path, encoding='utf-8', errors='replace'):
    p = line.rstrip('\n').split('|')
    if len(p) < 2: continue
    ev = p[1]
    if ev == 'CODE_UNIT_STARTED':
        name = p[-1]
        m = re.search(r'DMT_Case_Steps_Controller_Test\.(\w+)', name)
        if m and len(stack) == 0 or (m and 'test' in m.group(1)):
            if m: test = m.group(1); phase = 'setup'; stack = []
        stack.append(name)
    elif ev == 'CODE_UNIT_FINISHED':
        if stack: stack.pop()
    elif ev == 'FLOW_START_INTERVIEW_BEGIN':
        flows.append(p[-1])
    elif ev == 'FLOW_START_INTERVIEW_END':
        if flows: flows.pop()
    elif ev in ('METHOD_ENTRY', 'SYSTEM_METHOD_ENTRY') and 'Test.startTest' in line:
        phase = 'after startTest'
    elif ev in ('METHOD_ENTRY', 'SYSTEM_METHOD_ENTRY') and 'Test.stopTest' in line:
        phase = 'after stopTest'
    elif ev == 'SOQL_EXECUTE_BEGIN':
        q = p[-1]
        frm = re.search(r'\bFROM\s+(\w+)', q, re.I)
        unit = stack[1] if len(stack) > 1 else (stack[0] if stack else '?')
        unit = re.sub(r'^\S+ ', '', unit)[:90]
        key = (test, phase)
        counts[key] = counts.get(key, 0) + 1
        where = (flows[-1][:60] + ' / ' if flows else '') + unit
        detail[key][(where, frm.group(1) if frm else '?')] += 1
for key, n in counts.items():
    print(f'== {key[0]} [{key[1]}]: {n} SOQL')
    for (where, obj), c in detail[key].most_common(25):
        print(f'   {c:3d}  {obj:32s} {where}')
