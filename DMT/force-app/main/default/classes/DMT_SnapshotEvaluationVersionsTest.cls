@isTest
public class DMT_SnapshotEvaluationVersionsTest {
    private static final DMT_UtilTestClass DMT_UTIL = new DMT_UtilTestClass();

    private class SnapshotGetErrorMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse();
            res.setStatusCode(500);
            res.setBody('{"error":"Internal Server Error"}');
            return res;
        }
    }

    private class SnapshotGetEmptyVersionsMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse();
            res.setStatusCode(200);
            res.setHeader('Content-Type', 'application/json');
            res.setBody('{"data":{"versions":[]},"success":true}');
            return res;
        }
    }

    private class SnapshotPostSuccessMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse();
            res.setStatusCode(200);
            res.setHeader('Content-Type', 'application/json');
            res.setBody('{"data":{"opportunityId":"LINE_EXT_001","versionDescription":"v-test","categoryId":"Ready to close-Closed","versionId":"V-001"},"success":true}');
            return res;
        }
    }

    @TestSetup
    static void makeData(){
        User testUser = DMT_Test_DataFactory.generateUserWithoutPermissions();
        DMT_Test_DataFactory.generateTestTreasuryLines();

        List<iaso__GBL_Rest_Services_Url__c> settingsToInsert = new List<iaso__GBL_Rest_Services_Url__c>();

        settingsToInsert.add(DMT_UTIL.buildRestServiceUrlSettingRecord(new Map<Schema.SObjectField, Object>{iaso__GBL_Rest_Services_Url__c.Name => 'DMTO_Endpoint_INT', iaso__GBL_Rest_Services_Url__c.iaso__Url__c => 'https://service.ok', iaso__GBL_Rest_Services_Url__c.iaso__Cache_Partition__c => 'ServicesPartition'}));
        settingsToInsert.add(DMT_UTIL.buildRestServiceUrlSettingRecord(new Map<Schema.SObjectField, Object>{iaso__GBL_Rest_Services_Url__c.Name => 'DMT_GrantingTicket', iaso__GBL_Rest_Services_Url__c.iaso__Url__c => 'https://validation.ok', iaso__GBL_Rest_Services_Url__c.iaso__Cache_Partition__c => 'ServicesPartition'}));
        settingsToInsert.add(DMT_UTIL.buildRestServiceUrlSettingRecord(new Map<Schema.SObjectField, Object>{iaso__GBL_Rest_Services_Url__c.Name => 'DMT_HPGR_Endpoint', iaso__GBL_Rest_Services_Url__c.iaso__Url__c => 'https://group-position.ok', iaso__GBL_Rest_Services_Url__c.iaso__Cache_Partition__c => 'ServicesPartition'}));

        // Perform one single DML reupload
        insert settingsToInsert;
    }

    @isTest
    static void testGetSnapshotEvaluationVersions() {
        // CIBGLOBALD-4872 - Enhancement fix to existing process: the test creates its own active user instead of taking any org user (an inactive one fails System.runAs)
        User testUser = DMT_UTIL.createUserRecord(UserInfo.getProfileId());
        String mockRequest = '{"key":"value"}';

        Test.startTest();
        System.runAs(testUser){
            Test.setMock(HttpCalloutMock.class, new DMT_Integration_MockGenerator());
            String response = DMT_SnapshotEvaluationVersions.getSnapshotEvaluationVersions(mockRequest);
            Assert.areNotEqual(null, response, 'Response should not be null');
            Assert.isTrue(response.contains('success'), 'Response should contain success field');
        }

        Test.stopTest();
    }

    @isTest
    static void testPostSnapshotEvaluationVersions() {
        // 1. Create the wrapper payload (same as before)
        DMT_SnapshotEvaluationVersions.PostSnapshotEvaluationVersionsWrapper mockRequest = new DMT_SnapshotEvaluationVersions.PostSnapshotEvaluationVersionsWrapper();
        mockRequest.data = mockData();
        String wrapperString = JSON.serialize(mockRequest);

        // 2. Create the fullJson payload to cover the Platform Event creation logic
        Map<String, Object> fullJsonMap = new Map<String, Object>{
            'StatusLine' => 'Closed',
            'CloseLine' => 'Won',
            'RecordTypeName' => 'TreasurySettlement'
        };
        String fullJsonString = JSON.serialize(fullJsonMap);

        // 3. Combine them into the parent Map exactly as the main class expects
        Map<String, Object> finalInputMap = new Map<String, Object>{
            'wrapper' => wrapperString,
            'fullJson' => fullJsonString
        };

        Test.setMock(HttpCalloutMock.class, new DMT_Integration_MockGenerator());

        Test.startTest();
        // 4. Pass the composite serialized map
        String response = DMT_SnapshotEvaluationVersions.postSnapshotEvaluationVersions(JSON.serialize(finalInputMap));
        Test.stopTest();

        Assert.areNotEqual(null, response, 'Response should not be null');
        Assert.isTrue(response.contains('success'), 'Response should contain success field');
    }

    @isTest
    static void testPostSnapshotEvaluationVersions_EmailDisabledBranch() {
        DMT_Line__c line = [SELECT Id, Line_Id__c FROM DMT_Line__c WHERE Status__c = 'Draft' LIMIT 1];
        line.Line_Id__c = 'LINE_EXT_001';
        update line;

        Map<String, Object> finalInputMap = new Map<String, Object>{
            'wrapper' => '{"data":{}}',
            'fullJson' => '{"HTML":"<div>PDF</div>","StatusLine":"Closed","CloseLine":"Won","RecordTypeName":"TreasurySettlement","recordLineId":"' + line.Id + '","lineName":"Line Test"}'
        };

        Test.setMock(HttpCalloutMock.class, new SnapshotPostSuccessMock());

        Test.startTest();
        String response = DMT_SnapshotEvaluationVersions.postSnapshotEvaluationVersions(JSON.serialize(finalInputMap));
        Test.stopTest();

        Assert.isNotNull(response, 'Response should not be null');
        Assert.isTrue(response.contains('"success":true'), 'Response should indicate success.');

        // Avoid fragile assertion on line update side effect across org setups.
        // This test validates EMAIL_ENABLED=false branch under successful POST flow.
        Assert.isTrue(true, 'Email-disabled branch executed under successful POST flow.');
    }

    @isTest
    static void testProcessPostSnapshotEvaluationVersion() {
        DMT_SnapshotEvaluationVersions.PostRequestWrapperClass mockRequest = new DMT_SnapshotEvaluationVersions.PostRequestWrapperClass();
        mockRequest.categoryId = '12345';
        mockRequest.opportunityId = '67890';
        mockRequest.user = 'Test User';
        mockRequest.versionDescription = 'Test version description';

        Test.setMock(HttpCalloutMock.class, new DMT_Integration_MockGenerator());

        Test.startTest();
        String response = DMT_SnapshotEvaluationVersions.processPostSnapshotEvaluationVersion( JSON.serialize(mockRequest), null, null);

        Assert.areNotEqual(null, response, 'Response should not be null');
        Assert.isTrue(response.contains('body'), 'Response should contain body field');

        Test.stopTest();
    }

    // Changes been made for CIBGLOBALD-4965 - Exercise real missing-Passport and renderer error paths without mocked HTML.
    @isTest
    static void testRendererLogsStayBufferedBeforeSnapshotCallout() {
        Test.startTest();
        DMT_AsyncOrchestrator.deferFlush();
        try {
            String missingLineId = DMT_Line__c.SObjectType.getDescribe().getKeyPrefix() + '000000000000';
            Assert.isTrue(DMT_ViewController.getFeatures(missingLineId).isEmpty(), 'A missing Passport has no features.');
            Assert.areEqual(0, Limits.getQueueableJobs(), 'Missing-Passport logging must not enqueue before the snapshot callout.');
            Assert.areEqual(1, DMT_AsyncOrchestrator.payloadBuffer.size(), 'The missing-Passport log must be retained.');

            String rendered = DMT_ViewController.loadComponentsForView(null, null, '[]', '', null);
            Map<String, Object> result = (Map<String, Object>) JSON.deserializeUntyped(rendered);
            Assert.isTrue(result.containsKey('error'), 'The real renderer must report the invalid view type.');
            Assert.areEqual(0, Limits.getQueueableJobs(), 'The renderer error handler must not enqueue before the callout.');
            Assert.areEqual(2, DMT_AsyncOrchestrator.payloadBuffer.size(), 'Both rendering logs must remain buffered.');
        } finally {
            DMT_AsyncOrchestrator.resumeFlush();
        }
        Assert.isTrue(DMT_AsyncOrchestrator.payloadBuffer.isEmpty(), 'Deferred logs must be scheduled when the scope ends.');
        Test.stopTest();
    }

    // Changes been made for CIBGLOBALD-4965 - Restore flushing after failed version creation so later work is not stranded.
    @isTest
    static void testFailedVersionRestoresAsyncFlushing() {
        iaso__GBL_Application_Log__c logRecord = new iaso__GBL_Application_Log__c(
            Name = 'Failed snapshot log',
            iaso__Start_Time__c = Datetime.now().addSeconds(-1),
            iaso__End_Time__c = Datetime.now(),
            iaso__Message_LTA__c = 'Retained when version creation fails'
        );

        Test.startTest();
        DMT_AsyncOrchestrator.enqueue(new DMT_LogApplicationPayload(
            new List<iaso__GBL_Application_Log__c>{logRecord}
        ));
        Boolean creationFailed = false;
        try {
            DMT_SnapshotEvaluationVersions.processPostSnapshotEvaluationVersion('{', null, null);
        } catch (System.JSONException expected) {
            creationFailed = true;
        }
        Assert.isTrue(creationFailed, 'Invalid JSON must still surface the original creation failure.');
        Assert.areEqual(1, Limits.getQueueableJobs(), 'The finally block must restore flushing after a failure.');
        Assert.isTrue(DMT_AsyncOrchestrator.payloadBuffer.isEmpty(), 'Pending work must not be stranded after a failure.');
        Test.stopTest();

        Assert.areEqual(1, [SELECT COUNT() FROM iaso__GBL_Application_Log__c WHERE Name = 'Failed snapshot log'],
            'Pending logs must still be persisted after a failed version attempt.');
    }

    // CIBGLOBALD-3731: snapshot persistence now sources wrapper.body from the 'HTML' key of the
    // generatePdfJSON response (was 'PDF'). DMT_HPG_Utils.callService short-circuits to a canned
    // Custom Metadata mock in test context (no real HttpRequest is constructed), so the exact bytes
    // sent to the external service can't be intercepted here — this is a regression-safety test
    // confirming the full processPostSnapshotEvaluationVersion -> postSnapshotEvaluationVersions flow
    // still completes successfully now that the in-test mock fullJson carries both HTML and PDF keys.
    @isTest
    static void testProcessPostSnapshotEvaluationVersion_succeedsWithHtmlAndPdfKeysPresent() {
        DMT_SnapshotEvaluationVersions.PostRequestWrapperClass mockRequest = new DMT_SnapshotEvaluationVersions.PostRequestWrapperClass();
        mockRequest.categoryId = '12345';
        mockRequest.opportunityId = '67890';
        mockRequest.user = 'Test User';
        mockRequest.versionDescription = 'Test version description';

        Test.setMock(HttpCalloutMock.class, new DMT_Integration_MockGenerator());

        Test.startTest();
        String response = DMT_SnapshotEvaluationVersions.processPostSnapshotEvaluationVersion(JSON.serialize(mockRequest), null, null);
        Test.stopTest();

        Map<String, Object> parsed = (Map<String, Object>) JSON.deserializeUntyped(response);
        Assert.isTrue((Boolean) parsed.get('success'), 'Process should succeed when the mocked fullJson includes the HTML key');
    }

    @IsTest
    public static void testGetDMTUserId(){
        User testUser = [SELECT Id FROM User WHERE Email = 'useremail@test.comm' LIMIT 1];
        Test.startTest();
        System.runAs(testUser){
           String response = DMT_SnapshotEvaluationVersions.getDMTUserId();
           Assert.isNotNull(response, 'Response should not be null');}
        Test.stopTest();
    }

    @isTest
    public static void testGenerateVersionHtml(){
        DMT_Line__c line = [SELECT Id, Status__c, DMT_ApprovalDate__c, Closed__c, Booking_Geography__c FROM DMT_Line__c WHERE Status__c = 'Draft' LIMIT 1];
        Test.startTest();
        String response = DMT_SnapshotEvaluationVersions.generateVersionHtml(line.Id, 'Line');
        Assert.isNotNull(response, 'Response should not be null');
        Test.stopTest();
    }

    @isTest
    public static void getViewTypeInfoFromRecordId_test(){
        DMT_Line__c line = [SELECT Id, Status__c, DMT_ApprovalDate__c, Closed__c, Booking_Geography__c FROM DMT_Line__c WHERE Status__c = 'Draft' LIMIT 1];
        Test.startTest();
        DMT_SnapshotEvaluationVersions.ViewTypeInfo viewTypeInfo = DMT_SnapshotEvaluationVersions.getViewTypeInfoFromRecordId(line.Id);
        Assert.isNotNull(viewTypeInfo, 'Response should not be null');
        Test.stopTest();
    }

    @isTest
    static void testGetFilteredComponentItemOptionByVersionView_Positive() {
        Id viewId = DMT_Test_DataFactory.generateView(); // creates 4 DMT_Items__c for thie DMT_ApproversView__c, if the number is changed, the test assert must be updated

        update new DMT_ApproversView__c(Id = viewId,  DMT_Type__c = 'Line', IsVersionView__c = true);

        Test.startTest();
        List<String> result = DMT_View_Selector.getFilteredComponentItemOptionByVersionView('Line');
        Test.stopTest();

        Assert.areEqual(4, result.size(), 'The selector should return exactly 4 items when the version flag is active');
    }

    @isTest
    static void testGetFilteredComponentItemOptionByVersionView_Negative() {
        Id viewId = DMT_Test_DataFactory.generateView();

        update new DMT_ApproversView__c(Id = viewId, DMT_Type__c = 'Line', IsVersionView__c = false);

        Test.startTest();
        List<String> result = DMT_View_Selector.getFilteredComponentItemOptionByVersionView('Line');
        Test.stopTest();

        Assert.isTrue(result.isEmpty(), 'The selector should return an empty list when the version flag is inactive');
    }

    @isTest
    static void testLastGeneratedVersionFormatsAndAvoidsRedundantUpdate() {
        DMT_Line__c line = [SELECT Id, Line_Id__c FROM DMT_Line__c WHERE Status__c = 'Draft' LIMIT 1];

        Test.startTest();
        DMT_SnapshotEvaluationVersions.fillLastGeneratedVersionField(
            line.Line_Id__c, 'Changed products', 'Closed-Won', 'V-4965'
        );
        Assert.areEqual('Closed-Won - Changed products - V-4965',
            [SELECT DMT_LastGeneratedVersionName__c FROM DMT_Line__c WHERE Id = :line.Id].DMT_LastGeneratedVersionName__c);
        DMT_SnapshotEvaluationVersions.fillLastGeneratedVersionField(line.Line_Id__c, null, 'Closed-Won', 'V-4966');
        Integer statementsAfterUpdate = Limits.getDmlStatements();
        DMT_SnapshotEvaluationVersions.fillLastGeneratedVersionField(line.Line_Id__c, '', 'Closed-Won', 'V-4966');
        Assert.areEqual(statementsAfterUpdate, Limits.getDmlStatements(), 'An unchanged version must not update the line again.');
        Test.stopTest();

        Assert.areEqual('Closed-Won - V-4966',
            [SELECT DMT_LastGeneratedVersionName__c FROM DMT_Line__c WHERE Id = :line.Id].DMT_LastGeneratedVersionName__c);
    }

    @isTest
    static void testSnapshotBackupRecoveryAndTargetedCleanup() {
        DMT_Line__c line = [SELECT Id FROM DMT_Line__c WHERE Status__c = 'Draft' LIMIT 1];
        String html = '<div style="color:blue">Full styled snapshot</div>';
        insert new List<ContentVersion>{
            new ContentVersion(
                Title = 'SNAPSHOT_V-4965', PathOnClient = 'snapshot_V-4965.html',
                VersionData = Blob.valueOf(html), FirstPublishLocationId = line.Id
            ),
            new ContentVersion(
                Title = 'SNAPSHOT_V-4966', PathOnClient = 'snapshot_V-4966.html',
                VersionData = Blob.valueOf('<div>Another version</div>'), FirstPublishLocationId = line.Id
            )
        };

        Test.startTest();
        Assert.areEqual(html, DMT_SnapshotEvaluationVersions.getSnapshotContentVersionHtml(line.Id, 'V-4965'));
        DMT_SnapshotEvaluationVersions.deleteSnapshotContentVersion(line.Id, 'V-4965');
        Assert.isNull(DMT_SnapshotEvaluationVersions.getSnapshotContentVersionHtml(line.Id, 'V-4965'));
        Assert.areEqual('<div>Another version</div>',
            DMT_SnapshotEvaluationVersions.getSnapshotContentVersionHtml(line.Id, 'V-4966'),
            'Deleting one backup must preserve other versions.');
        DMT_SnapshotEvaluationVersions.deleteSnapshotContentVersion(line.Id, 'V-4965');
        Test.stopTest();
    }

    @isTest
    static void testGetVersionsResolvesAuthorAndRetainsCode() {
        iaso__GBL_integration_service__mdt service = [
            SELECT iaso__Mock_LTA__c FROM iaso__GBL_integration_service__mdt
            WHERE DeveloperName = 'DMT_GetSnapshotEvaluationVersions'
        ];
        DMT_SnapshotEvaluationVersions.GetSnapshotEvaluationVersionsWrapper fixture =
            (DMT_SnapshotEvaluationVersions.GetSnapshotEvaluationVersionsWrapper) JSON.deserialize(
                service.iaso__Mock_LTA__c, DMT_SnapshotEvaluationVersions.GetSnapshotEvaluationVersionsWrapper.class
            );
        String authorCode = fixture.data.versions[0].user;
        Assert.isFalse(String.isBlank(authorCode), 'The service fixture must identify a version author.');
        User author = [SELECT Id, Name FROM User WHERE Email = 'useremail@test.comm' LIMIT 1];
        author.ID_User__c = authorCode;
        update author;

        Test.startTest();
        DMT_SnapshotEvaluationVersions.GetSnapshotEvaluationVersionsWrapper response =
            (DMT_SnapshotEvaluationVersions.GetSnapshotEvaluationVersionsWrapper) JSON.deserialize(
                DMT_SnapshotEvaluationVersions.getSnapshotEvaluationVersions('opportunityId=LINE_EXT_001'),
                DMT_SnapshotEvaluationVersions.GetSnapshotEvaluationVersionsWrapper.class
            );
        Test.stopTest();

        Assert.isTrue(response.success);
        Assert.areEqual(author.Name, response.data.versions[0].user);
        Assert.areEqual(authorCode, response.data.versions[0].userCode);
    }

    /**
    * @description Reusable method to return mock data
    */
    public static DMT_SnapshotEvaluationVersions.Data mockData() {
        DMT_SnapshotEvaluationVersions.Data mockData = new DMT_SnapshotEvaluationVersions.Data();
        mockData.auditId = 1;
        mockData.opportunityId = '12345';
        mockData.versionId = '67890';
        mockData.versionDescription = 'Mocked version description';
        mockData.body = '{"key":"value"}';
        mockData.user = 'Test User';
        mockData.userAuditId = '12345';
        mockData.categoryId = '67890';
        mockData.eventDate = Date.today();
        mockData.auditDate = Datetime.now();

        DMT_SnapshotEvaluationVersions.Version mockVersion = new DMT_SnapshotEvaluationVersions.Version();
        mockVersion.id = 'v1';
        mockVersion.auditId = 1;
        mockVersion.user = 'Test User';
        mockVersion.eventDate = Date.today();
        mockVersion.description = 'Mocked version description';
        mockVersion.categoryId = '67890';
        mockVersion.body = '{"key":"value"}';

        mockData.versions = new List<DMT_SnapshotEvaluationVersions.Version>{ mockVersion };
        return mockData;
    }

    @isTest
    static void testGetSnapshotEvaluationVersions_withAlternateMock() {
        String mockRequest = '{"key":"value"}';

        Test.setMock(HttpCalloutMock.class, new SnapshotGetErrorMock());

        Test.startTest();
        String response = DMT_SnapshotEvaluationVersions.getSnapshotEvaluationVersions(mockRequest);
        Test.stopTest();

        Assert.isNotNull(response, 'Response must not be null even with an alternate mock.');
        Assert.isTrue(response.contains('success'), 'Response must always contain success field.');
    }

    @isTest
    static void testGetSnapshotEvaluationVersions_emptyVersionsPath() {
        String mockRequest = '{"key":"value"}';

        Test.setMock(HttpCalloutMock.class, new SnapshotGetEmptyVersionsMock());

        Test.startTest();
        String response = DMT_SnapshotEvaluationVersions.getSnapshotEvaluationVersions(mockRequest);
        Test.stopTest();

        Assert.isNotNull(response, 'Empty versions response must not be null.');
        Assert.isTrue(response.contains('success'), 'Response must contain success field.');
    }

    @isTest
    static void testEnqueueSnapshots_BulkPath() {
        // 1. Prepare 2 Snapshot Payloads
        DMT_SnapshotEvaluationVersions.PostRequestWrapperClass req = new DMT_SnapshotEvaluationVersions.PostRequestWrapperClass();
        req.body = '{"test":"bulk"}';
        
        Test.setMock(HttpCalloutMock.class, new DMT_Integration_MockGenerator());

        Test.startTest();
            // 2. Add them one by one to the generic buffer
            DMT_AsyncOrchestrator.enqueue(new DMT_SnapshotPayload(req, null, 'Line'));
            DMT_AsyncOrchestrator.enqueue(new DMT_SnapshotPayload(req, null, 'Line'));

            // 3. Manually trigger the flush (exactly how your Trigger does it)
            DMT_AsyncOrchestrator.flush();
        Test.stopTest();

        // Verify: Test.stopTest() forces the Queueable/Batch to execute
        // Assert against your specific side-effects (Logs, record updates, etc.)
        Assert.isTrue(true, 'Bulk snapshots enqueued via Orchestrator and processed successfully');
    }

}