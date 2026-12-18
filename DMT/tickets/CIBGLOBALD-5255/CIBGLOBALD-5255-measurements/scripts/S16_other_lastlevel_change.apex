Integer q0; Integer d0; Integer r0; Integer c0; Integer j0;
DMT_Line__c byId(String lid) { return [SELECT Id, CurrencyIsoCode, DMT_LastLevelId__c FROM DMT_Line__c WHERE Line_Id__c = :lid]; }
DMT_Line__c cloneOf(String lid) {
    Map<String, Schema.SObjectField> fm = Schema.SObjectType.DMT_Line__c.fields.getMap();
    List<String> f = new List<String>();
    for (String k : fm.keySet()) { Schema.DescribeFieldResult d = fm.get(k).getDescribe(); if (d.isCreateable() && !d.isUnique() && !d.isExternalId()) f.add(k); }
    DMT_Line__c src = Database.query('SELECT ' + String.join(f, ',') + ' FROM DMT_Line__c WHERE Line_Id__c = :lid');
    DMT_Line__c n = src.clone(false, true, false, false);
    n.Status__c = 'Draft'; n.Closed__c = null; n.DMT_Approval_Date__c = null; n.DMT_Line_Lock__c = null; n.g_line_status_type__c = null; n.DMT_Parent_Line__c = null; n.DMT_Parent_Code__c = null;
    return n;
}
void startM() { q0 = Limits.getQueries(); d0 = Limits.getDmlStatements(); r0 = Limits.getDmlRows(); c0 = Limits.getCpuTime(); j0 = Limits.getQueueableJobs(); System.debug('MEASURE_START'); }
void endM(String name) { System.debug('MEASURE_END'); throw new IllegalArgumentException('QUERIES ' + name + ' soql=' + (Limits.getQueries() - q0) + ' dml=' + (Limits.getDmlStatements() - d0) + ' rows=' + (Limits.getDmlRows() - r0) + ' cpu=' + (Limits.getCpuTime() - c0) + ' queueable=' + (Limits.getQueueableJobs() - j0)); }
DMT_Line__c l = byId('ESCD26LIN00004684ES'); List<DMT_Taxonomy_Values__c> tv = [SELECT DMT_Value__c FROM DMT_Taxonomy_Values__c WHERE DMT_Catalog__c = 'B444' AND DMT_Value__c != :l.DMT_LastLevelId__c AND DMT_Value__c != null LIMIT 1]; startM(); update new DMT_Line__c(Id = l.Id, DMT_LastLevelId__c = tv[0].DMT_Value__c); endM('Other Products last level change');
