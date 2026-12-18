import json, subprocess, sys, urllib.parse, time
def ps(cmd):
    return subprocess.run(['powershell.exe','-NoProfile','-Command',cmd], capture_output=True, text=True, encoding='utf-8', errors='replace').stdout
code = open(sys.argv[1], encoding='utf-8').read()
before = json.loads(ps("sf data query --use-tooling-api --target-org DMT_TCM_DEV -q \"SELECT Id FROM ApexLog WHERE Operation LIKE '%executeAnonymous%' ORDER BY StartTime DESC LIMIT 1\" --json 2>$null"))['result']['records']
prev = before[0]['Id'] if before else None
url = '/services/data/v65.0/tooling/executeAnonymous/?anonymousBody=' + urllib.parse.quote(code, safe='')
out = ps("sf api request rest '" + url + "' --target-org DMT_TCM_DEV 2>$null")
try:
    r = json.loads(out); print('exceptionMessage:', (r.get('exceptionMessage') or '')[:400]); print('compileProblem:', r.get('compileProblem'))
except Exception:
    print('raw', out[:400])
time.sleep(3)
logs = json.loads(ps("sf data query --use-tooling-api --target-org DMT_TCM_DEV -q \"SELECT Id, LogLength, Operation FROM ApexLog WHERE Operation LIKE '%executeAnonymous%' ORDER BY StartTime DESC LIMIT 3\" --json 2>$null"))['result']['records']
lid = logs[0]['Id']
if lid == prev: print('NO NEW LOG'); sys.exit()
body = ps("sf api request rest '/services/data/v65.0/tooling/sobjects/ApexLog/" + lid + "/Body' --target-org DMT_TCM_DEV 2>$null")
open(sys.argv[2], 'w', encoding='utf-8').write(body)
print('log', lid, len(body))
