import sys
scen={'S1':('006gN00000AQQIrQAP','Opportunity','NBC Client'),'S2':('006gN00000AQQIrQAP','Opportunity','GTB Global Client'),
'S3':('006gN00000AQQIrQAP','Opportunity','GTB Local NBC Client'),'S4':('006gN00000Atm2HQAR','Opportunity','GTB Local NBC Client'),
'S5':('006gN00000Atm2HQAR','Opportunity','NBC Client'),'S6':('a5ugN00000038U5QAI','Line_Treasury','Products')}
for k,(rid,vt,comp) in scen.items():
    code=f"""String items = '[{{"component":"{comp}","type":"Component"}}]';
Integer q0 = Limits.getQueries();
String res = DMT_ViewController.loadComponentsForView('{rid}', '{vt}', items, null, null);
Integer q = Limits.getQueries() - q0;
Map<String, Object> m = (Map<String, Object>) JSON.deserializeUntyped(res);
String html = (String) m.get('HTML');
String err = (String) m.get('error');
String h = html == null ? 'null' : EncodingUtil.convertToHex(Crypto.generateDigest('SHA-256', Blob.valueOf(html))).substring(0, 16);
throw new IllegalArgumentException('RES {k} q=' + q + ' total=' + Limits.getQueries() + ' len=' + (html == null ? -1 : html.length()) + ' hash=' + h + ' err=' + err);
"""
    open(f'{sys.argv[1]}/{k}.apex','w',encoding='utf-8').write(code)
