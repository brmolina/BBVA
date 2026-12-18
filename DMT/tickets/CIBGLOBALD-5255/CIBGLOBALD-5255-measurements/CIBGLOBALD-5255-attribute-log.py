import sys, re
from collections import OrderedDict, defaultdict
def analyse(path):
    L = open(path, encoding='utf-8').read().splitlines()
    on = False
    units = []        # stack of [name, methodstack]
    flowname = {}     # interview id -> flow name
    lastflow = None
    bulk = []         # stack of dict(flow, element, apex_soql, apex_dml, unitdepth)
    soql = defaultdict(int); dml = defaultdict(int); order = []
    dmlops = []
    run = {'q': 0, 'd': 0}
    curint = [None]
    def add(d, key, n=1):
        if key not in order: order.append(key)
        d[key] += n
    def apex_key():
        # innermost code unit + first business method below the handler event method
        for u in reversed(units):
            nm, ms = u
            if nm.startswith('Flow:') or nm.startswith('Validation'): continue
            short = nm.split('|')[-1].replace('__sfdc_trigger/', '')
            m = re.search(r'trigger event (\w+)', nm)
            ev = m.group(1) if m else ''
            meth = ''
            for i, x in enumerate(ms):
                if re.search(r'\.(before|after)(Insert|Update|Delete)\(\)$', x) and i + 1 < len(ms):
                    meth = ms[i+1]; break
            if not meth and ms: meth = ms[-1] if len(ms) < 3 else ms[2]
            via = ''
            if bulk: via = f"  <== via FLOW {bulk[-1]['flow']}.{bulk[-1]['el']}"
            return f'APEX {short} {ev} :: {meth}{via}'
        return 'APEX ?'
    for ln in L:
        p = ln.split('|')
        if len(p) < 2: continue
        ev = p[1]
        if ev == 'USER_DEBUG' and 'MEASURE_START' in ln: on = True; continue
        if ev == 'USER_DEBUG' and 'MEASURE_END' in ln: on = False; continue
        if ev == 'CODE_UNIT_STARTED': units.append([p[-1] if 'trigger event' not in ln else '|'.join(p[3:]), []]); continue
        if ev == 'CODE_UNIT_FINISHED':
            if units: units.pop()
            continue
        if ev == 'METHOD_ENTRY' and units: units[-1][1].append(p[-1]); continue
        if ev == 'METHOD_EXIT' and units and units[-1][1]: units[-1][1].pop(); continue
        if ev == 'FLOW_START_INTERVIEW_BEGIN': flowname[p[2]] = p[3]; curint[0] = p[3]; continue
        if ev == 'FLOW_INTERVIEW_FINISHED': curint[0] = p[3] if len(p) > 3 else curint[0]; continue
        if ev in ('FLOW_START_INTERVIEW_LIMIT_USAGE', 'FLOW_INTERVIEW_FINISHED_LIMIT_USAGE', 'FLOW_ELEMENT_LIMIT_USAGE'):
            m = re.match(r'(SOQL queries|DML statements): (\d+) out of', p[2])
            if m:
                k = 'q' if 'SOQL' in m.group(1) else 'd'; tot = int(m.group(2))
                if tot > run[k]:
                    if on: add(soql if k == 'q' else dml, f'FLOW {curint[0] or lastflow} :: (hidden: related-field lookups / interview)', tot - run[k])
                    run[k] = tot
            continue
        if ev == 'FLOW_ELEMENT_BEGIN': lastflow = flowname.get(p[2], p[2]); continue
        if ev == 'FLOW_BULK_ELEMENT_BEGIN':
            bulk.append(dict(flow=lastflow, el=p[3], kind=p[2], aq=0, ad=0, depth=len(units))); continue
        if ev == 'FLOW_BULK_ELEMENT_LIMIT_USAGE' and bulk and on:
            m = re.match(r'(\d+) (SOQL queries|DML statements),', p[2])
            if m:
                b = bulk[-1]; key = f"FLOW {b['flow']} :: {b['el']}"
                n = int(m.group(1)) - (b['aq'] if 'SOQL' in m.group(2) else b['ad'])
                if n > 0: add(soql if 'SOQL' in m.group(2) else dml, key, n); run['q' if 'SOQL' in m.group(2) else 'd'] += n
            continue
        if ev == 'FLOW_BULK_ELEMENT_END':
            if bulk:
                b = bulk.pop()
                if bulk: bulk[-1]['aq'] += b.get('tq', 0); bulk[-1]['ad'] += b.get('td', 0)
            continue
        if ev in ('SOQL_EXECUTE_BEGIN', 'DML_BEGIN') and not on:
            run['q' if ev == 'SOQL_EXECUTE_BEGIN' else 'd'] += 1
            continue
        if ev in ('SOQL_EXECUTE_BEGIN', 'DML_BEGIN') and on:
            run['q' if ev == 'SOQL_EXECUTE_BEGIN' else 'd'] += 1
            inside_nested_trigger = bulk and len(units) > bulk[-1]['depth']
            if bulk and not inside_nested_trigger:
                # Apex invocable inside a flow element: already in the element delta
                continue
            key = apex_key()
            if ev == 'SOQL_EXECUTE_BEGIN': add(soql, key)
            else:
                add(dml, key); dmlops.append(key.split('::')[0].strip() + ' -> ' + '|'.join(p[3:6]))
            for b in bulk: 
                if ev == 'SOQL_EXECUTE_BEGIN': b['aq'] += 1
                else: b['ad'] += 1
            continue
    return order, soql, dml, dmlops
if __name__ == '__main__':
    for path in sys.argv[1:]:
        order, soql, dml, ops = analyse(path)
        print('=====', path, '| SOQL', sum(soql.values()), '| DML', sum(dml.values()))
        for k in order: print(f'  {soql[k]:3d} SOQL {dml[k]:3d} DML  {k}')
