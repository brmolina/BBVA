String items = '[{"component":"Products","type":"Component"}]';
Integer q0 = Limits.getQueries();
String res = DMT_ViewController.loadComponentsForView('a5ugN00000038U5QAI', 'Line_Treasury', items, null, null);
Integer q = Limits.getQueries() - q0;
Map<String, Object> m = (Map<String, Object>) JSON.deserializeUntyped(res);
String html = (String) m.get('HTML');
String err = (String) m.get('error');
String h = html == null ? 'null' : EncodingUtil.convertToHex(Crypto.generateDigest('SHA-256', Blob.valueOf(html))).substring(0, 16);
throw new IllegalArgumentException('RES S6 q=' + q + ' total=' + Limits.getQueries() + ' len=' + (html == null ? -1 : html.length()) + ' hash=' + h + ' err=' + err);
