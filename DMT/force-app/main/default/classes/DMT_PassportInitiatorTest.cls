@IsTest
private class DMT_PassportInitiatorTest implements Database.Batchable<DMT_PassportPayload> {
    private static final DMT_UtilTestClass DMT_UTIL = new DMT_UtilTestClass();
    private static final String OWNER_FEDERATION = 'OWNER4999-extra';
    private static final String SENDER_FEDERATION = 'SEND4999-extra';

    @TestSetup
    static void users() {
        DMT_UTIL.createUserRecord(UserInfo.getProfileId(),
            new Map<Schema.SObjectField, Object>{
                User.LastName => 'Passport4999Owner',
                User.FederationIdentifier => OWNER_FEDERATION
            });
        update new User(Id = UserInfo.getUserId(), FederationIdentifier = SENDER_FEDERATION);
    }

    private static User owner() {
        return [SELECT Id, FederationIdentifier FROM User WHERE LastName = 'Passport4999Owner' LIMIT 1];
    }

    private static String clientsGroupFor(Id recordId) {
        if (recordId.getSObjectType() == DMT_Line__c.SObjectType) {
            DMT_Line__c sourceLine = [SELECT RecordType.DeveloperName FROM DMT_Line__c WHERE Id = :recordId];
            if (sourceLine.RecordType.DeveloperName == 'OtherProducts') return '[]';
        }
        return '';
    }

    private static Map<String, Object> payload(Id recordId, Id initiator) {
        return (Map<String, Object>) JSON.deserializeUntyped(
            DMT_Passport_Helper.setPayloadPassport(recordId, clientsGroupFor(recordId), initiator));
    }

    private static void assertSenderAndUnchangedMappings(Id recordId, Id ownerId) {
        Test.startTest();
        Map<String, Object> ownerPayload = payload(recordId, ownerId);
        Map<String, Object> senderPayload = (Map<String, Object>) JSON.deserializeUntyped(
            DMT_Passport_Helper.setPayloadPassport(recordId, clientsGroupFor(recordId)));
        Test.stopTest();

        Assert.areEqual('OWNER499', ownerPayload.remove('user'));
        Assert.areEqual('SEND4999', senderPayload.remove('user'));
        // Time varies between calls; every other mapping, including the serialized body, must match.
        ownerPayload.remove('auditDate');
        senderPayload.remove('auditDate');
        Assert.areEqual(ownerPayload, senderPayload);
    }

    @IsTest
    static void opportunityUsesSenderInsteadOfOwner() {
        TriggerBypass.setBypass();
        User recordOwner = owner();
        Opportunity opp = DMT_Test_DataFactory.generateOpportunity();
        // CIBGLOBALD-4872 - Enhancement fix to existing process: the factory methods called here do not exist in DMT_Test_DataFactory; same data through DMT_UtilTestClass and the factory's line item (it creates its product and price book entry)
        DMT_UTIL.createOpportunityClientRecord(opp.Id, new Map<Schema.SObjectField, Object>{
            DMT_Opportunity_Client__c.Past2_FY_Corp_Synd_Lending_amount__c => 14,
            DMT_Opportunity_Client__c.Revenues_Last_Year_number__c => 14,
            DMT_Opportunity_Client__c.Counterpart__c => 'Corporates',
            DMT_Opportunity_Client__c.DMT_Sector__c => 'N',
            DMT_Opportunity_Client__c.g_upd_lmscl_internal_ratg_type__c => '-A'
        });
        OpportunityLineItem item = DMT_Test_DataFactory.generateOpportunityLineItem(opp);
        DMT_UTIL.createOpportunityTenorRecord(item.Id);
        DMT_Test_DataFactory.generateOpportunityMitigant(item);
        update new Opportunity(Id = opp.Id, OwnerId = recordOwner.Id);
        TriggerBypass.removeBypass();
        assertSenderAndUnchangedMappings(opp.Id, recordOwner.Id);
    }

    private static DMT_Line__c line(String type) {
        TriggerBypass.setBypass();
        DMT_Line__c result;
        if (type == 'OtherProducts') {
            result = DMT_Test_DataFactory.generateTestOtherLines();
        } else if (type == 'TreasurySettlement') {
            result = DMT_Test_DataFactory.generateTestTreasuryLines();
        } else if (type == 'Treasury') {
            result = DMT_Test_DataFactory.generateTestTreasurySingularLines();
        } else {
            DMT_Test_DataFactory.generateTestRiskApprovalLines();
            result = [SELECT Id FROM DMT_Line__c WHERE RecordType.DeveloperName = 'Sanction' LIMIT 1];
            result.Start_Date__c = Date.today();
        }
        result.OwnerId = owner().Id;
        update result;
        TriggerBypass.removeBypass();
        return result;
    }

    @IsTest static void otherProductsUsesSender() {
        DMT_Line__c record = line('OtherProducts');
        assertSenderAndUnchangedMappings(record.Id, record.OwnerId);
    }

    @IsTest static void treasurySettlementUsesSender() {
        DMT_Line__c record = line('TreasurySettlement');
        assertSenderAndUnchangedMappings(record.Id, record.OwnerId);
    }

    @IsTest static void treasuryUsesSender() {
        DMT_Line__c record = line('Treasury');
        assertSenderAndUnchangedMappings(record.Id, record.OwnerId);
    }

    @IsTest static void riskApprovalUsesSender() {
        DMT_Line__c record = line('Sanction');
        assertSenderAndUnchangedMappings(record.Id, record.OwnerId);
    }

    private static DMT_PassportPayload capturedAsDifferentUser(Id recordId) {
        // Neither the worker nor the record owner may replace the captured initiator.
        TriggerBypass.setBypass();
        update new DMT_Line__c(Id = recordId, OwnerId = UserInfo.getUserId());
        TriggerBypass.removeBypass();
        DMT_PassportPayload captured;
        User initiator = owner();
        System.runAs(initiator) {
            DMT_Line__c sourceLine = [SELECT Client__c FROM DMT_Line__c WHERE Id = :recordId];
            captured = new DMT_PassportPayload(recordId, sourceLine.Client__c, 'DMTO_EvaluationLine');
        }
        Assert.areNotEqual(UserInfo.getUserId(), captured.initiatingUserId);
        return (DMT_PassportPayload) JSON.deserialize(JSON.serialize(captured), DMT_PassportPayload.class);
    }

    private static void assertFinalRequest(DMT_PassportPayload captured) {
        Assert.areNotEqual(UserInfo.getUserId(), captured.initiatingUserId,
            'The worker intentionally runs as a different user from the initiator.');
        Assert.areEqual(1, DMT_Passport_Helper.passportRequestsForTest.size(),
            'The real dispatcher must reach the final evaluation service request exactly once.');
        Map<String, Object> request = (Map<String, Object>) JSON.deserializeUntyped(
            DMT_Passport_Helper.passportRequestsForTest[0]);
        Assert.areEqual('OWNER499', request.get('user'));
    }

    private class QueueProbe implements Queueable {
        private DMT_PassportPayload captured;
        QueueProbe(DMT_PassportPayload captured) { this.captured = captured; }
        public void execute(QueueableContext context) {
            DMT_Passport_Helper.passportRequestsForTest.clear();
            new DMT_AsyncQueueJob(new List<DMT_AsyncPayload>{captured}).execute(context);
            assertFinalRequest(captured);
        }
    }

    private DMT_PassportPayload batchPayload;
    private DMT_PassportInitiatorTest(DMT_PassportPayload captured) { batchPayload = captured; }
    public Iterable<DMT_PassportPayload> start(Database.BatchableContext context) {
        return new List<DMT_PassportPayload>{batchPayload};
    }
    public void execute(Database.BatchableContext context, List<DMT_PassportPayload> scope) {
        DMT_Passport_Helper.passportRequestsForTest.clear();
        List<DMT_AsyncPayload> work = new List<DMT_AsyncPayload>();
        for (DMT_PassportPayload item : scope) work.add(item);
        new DMT_AsyncBatchJob(work).execute(context, work);
        assertFinalRequest(scope[0]);
    }
    public void finish(Database.BatchableContext context) {}

    @IsTest static void queueablePreservesCapturedInitiator() {
        DMT_Line__c record = line('OtherProducts');
        prepareDispatcher(record.Id);
        DMT_PassportPayload captured = capturedAsDifferentUser(record.Id);
        Test.startTest();
        System.enqueueJob(new QueueProbe(captured));
        Test.stopTest();
    }

    @IsTest static void batchPreservesCapturedInitiator() {
        DMT_Line__c record = line('OtherProducts');
        prepareDispatcher(record.Id);
        DMT_PassportPayload captured = capturedAsDifferentUser(record.Id);
        Test.startTest();
        Database.executeBatch(new DMT_PassportInitiatorTest(captured), 1);
        Test.stopTest();
    }

    private static void prepareDispatcher(Id lineId) {
        TriggerBypass.setBypass();
        if ([SELECT COUNT() FROM Passport__c WHERE DMT_Line__c = :lineId] == 0) {
            DMT_UTIL.createPassportRecord(new Map<Schema.SObjectField, Object>{
                Passport__c.DMT_Line__c => lineId
            });
        }
        TriggerBypass.removeBypass();
        Test.setMock(HttpCalloutMock.class, new DMT_Integration_MockGenerator());
    }

    @IsTest static void bulkImportThroughRealDispatcher() {
        DMT_Line__c record = line('TreasurySettlement');
        prepareDispatcher(record.Id);
        TriggerBypass.setBypass();
        update new DMT_Line__c(Id = record.Id, DMT_Origin__c = 'BulkImport',
            Status__c = 'Draft', g_line_status_type__c = 'PR');
        TriggerBypass.removeBypass();
        Test.startTest();
        // Use the real Bulk Import batch update and trigger, retaining its generated payloads.
        // This exercises execute synchronously; the separate worker tests cover async boundaries.
        DMT_AsyncOrchestrator.deferFlush();
        try {
            DMT_BatchSanctionAMIWEB batch = new DMT_BatchSanctionAMIWEB(new Set<String>{record.Line_Id__c});
            batch.execute(null, [SELECT Id, Line_Id__c, Status__c, Closed__c,
                DMT_Status_Completed__c, g_line_status_type__c FROM DMT_Line__c WHERE Id = :record.Id]);
            List<DMT_AsyncPayload> passports = new List<DMT_AsyncPayload>();
            for (DMT_AsyncPayload item : DMT_AsyncOrchestrator.payloadBuffer) {
                if (item instanceof DMT_PassportPayload) passports.add(item);
            }
            Assert.areEqual(1, passports.size(), 'Bulk Import must enqueue the Passport update.');
            Assert.areEqual(UserInfo.getUserId(), ((DMT_PassportPayload) passports[0]).initiatingUserId);
            DMT_AsyncOrchestrator.payloadBuffer.clear();
            DMT_Passport_Helper.passportRequestsForTest.clear();
            new DMT_AsyncQueueJob(passports).execute(null);
            Assert.areEqual(1, DMT_Passport_Helper.passportRequestsForTest.size());
            Map<String, Object> sent = (Map<String, Object>) JSON.deserializeUntyped(
                DMT_Passport_Helper.passportRequestsForTest[0]);
            Assert.areEqual('SEND4999', sent.get('user'));
        } finally {
            DMT_AsyncOrchestrator.payloadBuffer.clear();
            DMT_AsyncOrchestrator.resumeFlush();
        }
        Test.stopTest();
    }

    @IsTest static void shortIdentifierAndLegacyPayload() {
        User initiator = owner();
        initiator.FederationIdentifier = 'B4999';
        update initiator;
        System.runAs(new User(Id = UserInfo.getUserId())) {
            DMT_Line__c record = line('OtherProducts');
            Test.startTest();
            Assert.areEqual('B4999', payload(record.Id, initiator.Id).get('user'));
            Assert.areEqual('SEND4999', payload(record.Id, null).get('user'),
                'A legacy payload without captured identity retains the current-context fallback.');
            Test.stopTest();
        }
    }
}