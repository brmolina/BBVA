import sys, xml.etree.ElementTree as ET
N='{http://soap.sforce.com/2006/04/metadata}'
def tx(e,p):
    x=e.find(p.replace('m:',N)) if e is not None else None
    return x.text if x is not None and x.text else ''
def val(v):
    if v is None: return ''
    for c in v: return (c.tag.replace(N,'')[:3]+':'+(c.text or ''))
    return ''
for path in sys.argv[1:]:
    t=ET.parse(path).getroot()
    print('#####', path.split('/')[-1], '| status', tx(t,'m:status'), '| api', tx(t,'m:apiVersion'), '| desc:', tx(t,'m:description')[:120])
    st=t.find(N+'start')
    print('START', tx(st,'m:triggerType'), tx(st,'m:recordTriggerType'), tx(st,'m:object'), '| entry logic', tx(st,'m:filterLogic'), '| doesRequireRecordChangedToMeetCriteria', tx(st,'m:doesRequireRecordChangedToMeetCriteria'), '-> ', tx(st,'m:connector/m:targetReference'))
    for f in st.findall(N+'filters'): print('   entry filter', tx(f,'m:field'), tx(f,'m:operator'), val(f.find(N+'value')))
    for sp in st.findall(N+'scheduledPaths'): print('   SCHEDULED PATH', tx(sp,'m:name'), tx(sp,'m:offsetNumber'), tx(sp,'m:offsetUnit'), tx(sp,'m:recordField') or tx(sp,'m:timeSource'), '->', tx(sp,'m:connector/m:targetReference'))
    for e in t.findall(N+'formulas'): print('FORMULA', tx(e,'m:name'), '=', tx(e,'m:expression').replace('\n',' ')[:300])
    for kind in ['decisions','recordLookups','recordUpdates','recordCreates','recordDeletes','actionCalls','assignments','loops','customErrors','subflows']:
        for e in t.findall(N+kind):
            name=tx(e,'m:name')
            if kind=='decisions':
                print('DECISION', name)
                for r in e.findall(N+'rules'):
                    conds=[tx(c,'m:leftValueReference')+' '+tx(c,'m:operator')+' '+val(c.find(N+'rightValue')) for c in r.findall(N+'conditions')]
                    print('   rule', tx(r,'m:name'), '['+tx(r,'m:conditionLogic')+']', '; '.join(conds), '->', tx(r,'m:connector/m:targetReference'))
                print('   default ->', tx(e,'m:defaultConnector/m:targetReference'))
            elif kind=='assignments':
                items=[tx(a,'m:assignToReference')+' '+tx(a,'m:operator')+' '+val(a.find(N+'value')) for a in e.findall(N+'assignmentItems')]
                print('ASSIGN', name, '|', ' ; '.join(items), '->', tx(e,'m:connector/m:targetReference'))
            elif kind=='customErrors':
                msgs=[tx(m,'m:errorMessage')[:150]+' @'+tx(m,'m:fieldSelection') for m in e.findall(N+'customErrorMessages')]
                print('CUSTOMERROR', name, '|', msgs)
            else:
                obj=tx(e,'m:object') or tx(e,'m:inputReference') or tx(e,'m:actionName') or tx(e,'m:collectionReference')
                ins=[tx(a,'m:field')+'='+val(a.find(N+'value')) for a in e.findall(N+'inputAssignments')]
                ps=[tx(a,'m:name')+'='+val(a.find(N+'value')) for a in e.findall(N+'inputParameters')]
                fl=[tx(a,'m:field')+' '+tx(a,'m:operator')+' '+val(a.find(N+'value')) for a in e.findall(N+'filters')]
                nx=tx(e,'m:connector/m:targetReference'); fx=tx(e,'m:faultConnector/m:targetReference'); nv=tx(e,'m:nextValueConnector/m:targetReference'); ne=tx(e,'m:noMoreValuesConnector/m:targetReference')
                print(kind[:-1].upper(), name, '|', obj, '| first' if tx(e,'m:getFirstRecordOnly')=='true' else '', '| set', ins, '| params', ps, '| filter', fl, tx(e,'m:filterLogic'), '| next', nx, nv, ne, '| fault', fx)
    print()
