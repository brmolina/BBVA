/**
 * @description CIBGLOBALD-4872 - Tests of the bulk Request (DMT_BulkRequestService, DMT_BulkRequestChunkJob, the
 *              hook in DMT_Passport_Handler.handlePassportIntegration). Data from DMT_Test_DataFactory (Treasury
 *              and Other Products Lines) and DMT_UtilTestClass.
 *              Each chain step is called directly: a test cannot chain Queueables or make callouts.
 */
@IsTest
private class DMT_BulkRequestService_Test {

    private static final DMT_UtilTestClass DMT_UTIL = new DMT_UtilTestClass();
    private static final String RUN_ID = 'test-run-4872';
    private static final String APPROVER_EXTERNAL_ID = 'BulkRequestApprover4872';
    private static final String TASK_TYPE_EXTERNAL_ID = '1';

    @TestSetup
    static void loadTestData() {
        TriggerBypass.setBypass();
        DMT_Test_DataFactory.generateTestTreasuryLines();
        DMT_Test_DataFactory.generateTestOtherLines();

        insert as system DMT_UTIL.buildTaskType(new Map<Schema.SObjectField, Object>{
            DMT_Task_Type__c.Name => 'Business review',
            DMT_Task_Type__c.DMT_External_Id__c => TASK_TYPE_EXTERNAL_ID,
            DMT_Task_Type__c.DMT_Closing_Capacity__c => false,
            DMT_Task_Type__c.DMT_Yes_Flag__c => 'YES_YES_Business',
            DMT_Task_Type__c.DMT_No_Flag__c => 'NO_NO_Business',
            DMT_Task_Type__c.DMT_NA_Flag__c => 'NA_NA_Business'
        });
        DMT_Approver_Type__c businessType = DMT_UTIL.createApproverTypeRecord(new Map<Schema.SObjectField, Object>{
            DMT_Approver_Type__c.DMT_External_Id__c => 'BusinessType4872',
            DMT_Approver_Type__c.Name => DMT_Constants.APPROVER_TYPE_BUSINESS
        });
        DMT_UTIL.createApproverRecord(new Map<Schema.SObjectField, Object>{
            DMT_Approver__c.Name => 'Bulk Request Approver',
            DMT_Approver__c.DMT_External_Id__c => APPROVER_EXTERNAL_ID,
            DMT_Approver__c.DMT_ApproverType__c => businessType.Id
        });

        // Endpoint records of the services a Passport refresh calls, read from the integration services (names differ per org)
        Set<String> endpointNames = new Set<String>();
        Set<String> authenticationNames = new Set<String>();
        for (iaso__GBL_integration_service__mdt service : [
            SELECT iaso__Custom_Setting__c, iaso__Authentication_Service__c FROM iaso__GBL_integration_service__mdt
            WHERE DeveloperName IN ('DMTO_EvaluationLine', 'DMT_HPG_GlobalPosition', 'DMT_HPG_GetUsedTables')
            WITH SYSTEM_MODE
        ]) {
            endpointNames.add(service.iaso__Custom_Setting__c);
            authenticationNames.add(service.iaso__Authentication_Service__c);
        }
        for (iaso__GBL_Authentication_Service__mdt authentication : [
            SELECT iaso__Custom_Setting__c FROM iaso__GBL_Authentication_Service__mdt
            WHERE DeveloperName IN :authenticationNames WITH SYSTEM_MODE
        ]) {
            endpointNames.add(authentication.iaso__Custom_Setting__c);
        }
        endpointNames.remove(null);
        List<iaso__GBL_Rest_Services_Url__c> endpoints = new List<iaso__GBL_Rest_Services_Url__c>();
        for (String endpointName : endpointNames) {
            endpoints.add(DMT_UTIL.buildRestServiceUrlSettingRecord(new Map<Schema.SObjectField, Object>{
                iaso__GBL_Rest_Services_Url__c.Name => endpointName,
                iaso__GBL_Rest_Services_Url__c.iaso__Url__c => 'https://service.ok',
                iaso__GBL_Rest_Services_Url__c.iaso__Cache_Partition__c => 'ServicesPartition'
            }));
        }
        insert as system endpoints;
        TriggerBypass.removeBypass();
    }

    private static List<DMT_Line__c> getTreasuryLines() {
        return [
            SELECT Id, Name, Line_Id__c, Status__c, Client__c
            FROM DMT_Line__c
            WHERE RecordType.DeveloperName = 'TreasurySettlement' AND Status__c = :DMT_Constants.DRAFT
            WITH SYSTEM_MODE
            ORDER BY Line_Id__c
            LIMIT 2
        ];
    }

    private static List<DMT_Bulk_Request_Item__c> createItems(List<DMT_Line__c> lines, String step) {
        List<DMT_Bulk_Request_Item__c> items = new List<DMT_Bulk_Request_Item__c>();
        for (DMT_Line__c line : lines) {
            items.add(new DMT_Bulk_Request_Item__c(
                DMT_Run_Id__c = RUN_ID,
                DMT_Record_Id__c = line.Id,
                DMT_Original_Status__c = DMT_Constants.DRAFT,
                DMT_Step__c = step,
                DMT_Status__c = DMT_BulkRequestService.STATUS_PENDING
            ));
        }
        insert as system items;
        return items;
    }

    private static DMT_Bulk_Request_Item__c getItem(Id lineId) {
        return [
            SELECT DMT_Status__c, DMT_Step__c, DMT_Error__c, DMT_Summary_Sent__c
            FROM DMT_Bulk_Request_Item__c
            WHERE DMT_Record_Id__c = :String.valueOf(lineId)
            WITH SYSTEM_MODE
            LIMIT 1
        ];
    }

    private static String getStatus(Id lineId) {
        return [SELECT Status__c FROM DMT_Line__c WHERE Id = :lineId WITH SYSTEM_MODE].Status__c;
    }

    // Moves a Line to Approval without the trigger, as after the chunk step
    private static void moveToApproval(DMT_Line__c line) {
        TriggerBypass.setBypass();
        update as system new DMT_Line__c(Id = line.Id, Status__c = DMT_Constants.PROPOSAL);
        update as system new DMT_Line__c(Id = line.Id, Status__c = DMT_Constants.APPROVAL);
        TriggerBypass.removeBypass();
    }

    // Saves a Passport with one approval feature whose first task goes to the Business approver
    private static void savePassport(DMT_Line__c line, String autoWorkflowRequest, String validationState) {
        Map<String, Object> feature = new Map<String, Object>{
            'id' => 'F4872',
            'name' => 'Business approval',
            'passportSanction' => 'approval',
            'orderNumber' => 1,
            'autoWorkflowRequest' => autoWorkflowRequest,
            'validations' => new List<Object>{ new Map<String, Object>{
                'state' => validationState, 'name' => 'workflowMandatory', 'message' => 'Rating missing'
            } },
            'tasks' => new List<Object>{
                new Map<String, Object>{ 'id' => TASK_TYPE_EXTERNAL_ID, 'name' => 'Task 1', 'status' => 'OPEN',
                    'approvers' => new List<Object>{ new Map<String, Object>{ 'id' => APPROVER_EXTERNAL_ID, 'name' => 'Approver' } } },
                new Map<String, Object>{ 'id' => '2', 'name' => 'Task 2', 'status' => 'OPEN' }
            }
        };
        String save = JSON.serialize(new Map<String, Object>{
            'data' => new Map<String, Object>{ 'opportunityId' => line.Line_Id__c, 'features' => new List<Object>{ feature } }
        });
        List<Passport__c> passports = [SELECT Id FROM Passport__c WHERE DMT_Line__c = :line.Id WITH SYSTEM_MODE];
        if (passports.isEmpty()) {
            DMT_UTIL.createPassportRecord(new Map<Schema.SObjectField, Object>{
                Passport__c.DMT_Line__c => line.Id, Passport__c.DMT_Passport_Save__c => save
            });
        } else {
            passports[0].DMT_Passport_Save__c = save;
            update as system passports;
        }
    }

    private static void logLimits(String step) {
        System.debug(LoggingLevel.WARN, 'CIBGLOBALD-4872 LIMITS ' + step + ': SOQL ' + Limits.getQueries()
            + ', DML ' + Limits.getDmlStatements() + ', CPU ' + Limits.getCpuTime() + ' ms, heap ' + Limits.getHeapSize()
            + ', Queueables ' + Limits.getQueueableJobs());
    }

    @IsTest
    static void startRequestCreatesItemsAndRejectsLinesThatCannotBeRequested() {
        List<DMT_Line__c> lines = getTreasuryLines();
        TriggerBypass.setBypass();
        update as system new DMT_Line__c(Id = lines[1].Id, Status__c = DMT_Constants.PROPOSAL);
        TriggerBypass.removeBypass();

        Integer queueablesBefore = Limits.getQueueableJobs();
        String runId = DMT_BulkRequestService.startRequest(new List<Id>{ lines[0].Id, lines[1].Id, lines[0].Id, null });

        Assert.isNotNull(runId, 'A run Id must be returned');
        Assert.areEqual(1, Limits.getQueueableJobs() - queueablesBefore, 'The first chunk job must be enqueued');
        DMT_Bulk_Request_Item__c accepted = getItem(lines[0].Id);
        Assert.areEqual(DMT_BulkRequestService.STATUS_PENDING, accepted.DMT_Status__c, 'The Draft Treasury Line must be pending');
        DMT_Bulk_Request_Item__c rejected = getItem(lines[1].Id);
        Assert.areEqual(DMT_BulkRequestService.STATUS_FAILED, rejected.DMT_Status__c, 'A Line that is not in Draft is rejected');
        Assert.isTrue(rejected.DMT_Error__c.contains('Lines in Draft can be requested'), rejected.DMT_Error__c);
        Assert.areEqual(2, [SELECT COUNT() FROM DMT_Bulk_Request_Item__c WHERE DMT_Run_Id__c = :runId WITH SYSTEM_MODE],
            'Duplicates and nulls must be dropped');
    }

    /**
     * @description CIBGLOBALD-4872 - An Opportunity Id gets a Failed item (bulk Request not implemented for
     *              Opportunity yet); the Lines of the same selection run as usual.
     */
    @IsTest
    static void startRequestRejectsOpportunitiesUntilImplemented() {
        List<DMT_Line__c> lines = getTreasuryLines();
        Id opportunityId = Id.valueOf(Opportunity.SObjectType.getDescribe().getKeyPrefix() + '000000000001');

        DMT_BulkRequestService.startRequest(new List<Id>{ lines[0].Id, opportunityId });

        DMT_Bulk_Request_Item__c opportunityItem = getItem(opportunityId);
        Assert.areEqual(DMT_BulkRequestService.STATUS_FAILED, opportunityItem.DMT_Status__c, 'The Opportunity is not requested');
        Assert.isTrue(opportunityItem.DMT_Error__c.contains('not available for Opportunities'), opportunityItem.DMT_Error__c);
        Assert.areEqual(DMT_BulkRequestService.STATUS_PENDING, getItem(lines[0].Id).DMT_Status__c, 'The Line is still requested');
    }

    /**
     * @description CIBGLOBALD-4872 - Edit access follows the Lines tab rule (DMT_LinesBulkActionController.getEditableLineIds):
     *              a user without DMT_Line_God who is not the owner can request only the Lines where they are a team
     *              member with Edit access.
     */
    @IsTest
    static void startRequestFollowsTheLinesTabEditRule() {
        List<DMT_Line__c> lines = getTreasuryLines();
        Profile standardProfile = [SELECT Id FROM Profile WHERE Name = 'Standard User' WITH SYSTEM_MODE LIMIT 1];
        String suffix = String.valueOf(System.currentTimeMillis());
        User requester = DMT_UTIL.createUserRecord(String.valueOf(standardProfile.Id), new Map<Schema.SObjectField, Object>{
            User.Alias => 'breq4872',
            User.Email => 'bulkrequest4872@example.com',
            User.LastName => 'BulkRequest4872',
            User.UserName => 'bulkrequest4872.' + suffix + '@example.com',
            User.ID_User__c => 'BREQ-' + suffix.right(10)
        });
        System.runAs(new User(Id = UserInfo.getUserId())) {
            TriggerBypass.setBypass();
            DMT_UTIL.createTeamMemberRecord(new Map<Schema.SObjectField, Object>{
                DMT_TeamMember__c.Line__c => lines[1].Id,
                DMT_TeamMember__c.User__c => requester.Id,
                DMT_TeamMember__c.AccessLevel__c => 'Edit'
            });
            TriggerBypass.removeBypass();
        }

        System.runAs(requester) {
            DMT_BulkRequestService.startRequest(new List<Id>{ lines[0].Id, lines[1].Id });
        }

        DMT_Bulk_Request_Item__c notEditable = getItem(lines[0].Id);
        Assert.areEqual(DMT_BulkRequestService.STATUS_FAILED, notEditable.DMT_Status__c, 'Not owner, not an Edit team member');
        Assert.isTrue(notEditable.DMT_Error__c.contains('edit access'), notEditable.DMT_Error__c);
        Assert.areEqual(DMT_BulkRequestService.STATUS_PENDING, getItem(lines[1].Id).DMT_Status__c,
            'An Edit team member can request the Line');
    }

    @IsTest
    static void startRequestWithNoEligibleLineFinishesTheRun() {
        List<DMT_Line__c> lines = getTreasuryLines();
        TriggerBypass.setBypass();
        update as system new DMT_Line__c(Id = lines[0].Id, Status__c = DMT_Constants.PROPOSAL);
        TriggerBypass.removeBypass();

        Integer queueablesBefore = Limits.getQueueableJobs();
        DMT_BulkRequestService.startRequest(new List<Id>{ lines[0].Id });

        Assert.areEqual(0, Limits.getQueueableJobs() - queueablesBefore, 'Nothing to process: no chunk job');
        Assert.isTrue(getItem(lines[0].Id).DMT_Summary_Sent__c, 'The run must finish and send its report');
        try {
            DMT_BulkRequestService.startRequest(new List<Id>());
            Assert.fail('An empty selection must be rejected');
        } catch (DMT_BulkRequestService.BulkRequestException e) {
            Assert.isTrue(e.getMessage().contains('at least one line'), e.getMessage());
        }
    }

    @IsTest
    static void processChunkMovesLinesToApprovalAndKeepsOneStampedRefreshPerLine() {
        List<DMT_Line__c> lines = getTreasuryLines();
        createItems(lines, DMT_BulkRequestService.STEP_START);

        Test.startTest();
        DMT_AsyncOrchestrator.deferFlush();
        Boolean retryOneByOne = DMT_BulkRequestService.processChunk(RUN_ID, new List<Id>{ lines[0].Id, lines[1].Id });
        logLimits('chunk of 2 lines');
        Map<Id, Integer> refreshesByLine = new Map<Id, Integer>();
        for (DMT_AsyncPayload payload : DMT_AsyncOrchestrator.payloadBuffer) {
            if (payload instanceof DMT_PassportPayload) {
                DMT_PassportPayload refresh = (DMT_PassportPayload) payload;
                Assert.areEqual(RUN_ID, refresh.bulkRequestRunId, 'Every Passport refresh of the run must carry the run Id');
                Integer count = refreshesByLine.get(refresh.recordId);
                refreshesByLine.put(refresh.recordId, count == null ? 1 : count + 1);
            }
        }
        Assert.areEqual(0, Limits.getQueueableJobs(), 'Nothing may be dispatched while the flush is deferred');
        DMT_AsyncOrchestrator.payloadBuffer.clear();
        DMT_AsyncOrchestrator.resumeFlush();
        Test.stopTest();

        Assert.isFalse(retryOneByOne, 'Both Lines must save');
        for (DMT_Line__c line : lines) {
            Assert.areEqual(DMT_Constants.APPROVAL, getStatus(line.Id), 'The Line must be in Approval');
            Assert.areEqual(1, refreshesByLine.get(line.Id), 'Exactly one Passport refresh per Line');
            DMT_Bulk_Request_Item__c item = getItem(line.Id);
            Assert.areEqual(DMT_BulkRequestService.STATUS_PENDING, item.DMT_Status__c, 'The item waits for the Passport');
            Assert.areEqual(DMT_BulkRequestService.STEP_APPROVAL, item.DMT_Step__c, 'The item reached Approval');
        }
    }

    @IsTest
    static void processChunkDropsTheLineThatFailsAndSendsTheOthers() {
        List<DMT_Line__c> lines = getTreasuryLines();
        createItems(lines, DMT_BulkRequestService.STEP_START);
        // Terms not in whole days: DMT_Line_Helper.validateTermGroup fails this Line only
        TriggerBypass.setBypass();
        insert as system new List<DMT_Risk_Line_Term__c>{
            DMT_UTIL.buildRiskLineTerm(new Map<Schema.SObjectField, Object>{
                DMT_Risk_Line_Term__c.DMT_Line__c => lines[1].Id, DMT_Risk_Line_Term__c.DMT_Risk_Type__c => 'Derivatives',
                DMT_Risk_Line_Term__c.DMT_Init_Term__c => '0D', DMT_Risk_Line_Term__c.DMT_End_Term__c => '3Y' }),
            DMT_UTIL.buildRiskLineTerm(new Map<Schema.SObjectField, Object>{
                DMT_Risk_Line_Term__c.DMT_Line__c => lines[1].Id, DMT_Risk_Line_Term__c.DMT_Risk_Type__c => 'Derivatives',
                DMT_Risk_Line_Term__c.DMT_Init_Term__c => '3Y', DMT_Risk_Line_Term__c.DMT_End_Term__c => '5Y' })
        };
        TriggerBypass.removeBypass();

        Test.startTest();
        DMT_AsyncOrchestrator.deferFlush();
        DMT_BulkRequestService.processChunk(RUN_ID, new List<Id>{ lines[0].Id, lines[1].Id });
        logLimits('chunk of 2 lines with one failure and a retry');
        for (DMT_AsyncPayload payload : DMT_AsyncOrchestrator.payloadBuffer) {
            if (payload instanceof DMT_PassportPayload) {
                Assert.areNotEqual(lines[1].Id, ((DMT_PassportPayload) payload).recordId,
                    'The rolled-back round must leave no Passport refresh of the failed Line');
            }
        }
        Assert.areEqual(0, Limits.getQueueableJobs(), 'The retry must not dispatch anything');
        DMT_AsyncOrchestrator.payloadBuffer.clear();
        DMT_AsyncOrchestrator.resumeFlush();
        Test.stopTest();

        Assert.areEqual(DMT_Constants.APPROVAL, getStatus(lines[0].Id), 'The valid Line must reach Approval');
        Assert.areEqual(DMT_Constants.DRAFT, getStatus(lines[1].Id), 'The failed Line must stay in Draft');
        DMT_Bulk_Request_Item__c failed = getItem(lines[1].Id);
        Assert.areEqual(DMT_BulkRequestService.STATUS_FAILED, failed.DMT_Status__c, 'The failed Line is reported');
        Assert.areEqual(DMT_BulkRequestService.STEP_PROPOSAL, failed.DMT_Step__c, 'It failed moving to Proposal');
        Assert.isTrue(failed.DMT_Error__c.contains('is not in a valid format'), failed.DMT_Error__c);
    }

    @IsTest
    static void processChunkAsksForOneByOneWhenEveryLineFails() {
        List<DMT_Line__c> lines = getTreasuryLines();
        createItems(lines, DMT_BulkRequestService.STEP_START);
        List<DMT_Risk_Line_Term__c> terms = new List<DMT_Risk_Line_Term__c>();
        for (DMT_Line__c line : lines) {
            terms.add(DMT_UTIL.buildRiskLineTerm(new Map<Schema.SObjectField, Object>{
                DMT_Risk_Line_Term__c.DMT_Line__c => line.Id, DMT_Risk_Line_Term__c.DMT_Risk_Type__c => 'Derivatives',
                DMT_Risk_Line_Term__c.DMT_Init_Term__c => '0D', DMT_Risk_Line_Term__c.DMT_End_Term__c => '3Y' }));
        }
        TriggerBypass.setBypass();
        insert as system terms;
        TriggerBypass.removeBypass();

        DMT_AsyncOrchestrator.deferFlush();
        Boolean retryOneByOne = DMT_BulkRequestService.processChunk(RUN_ID, new List<Id>{ lines[0].Id, lines[1].Id });
        DMT_AsyncOrchestrator.payloadBuffer.clear();
        DMT_AsyncOrchestrator.resumeFlush();

        Assert.isTrue(retryOneByOne, 'A chunk where every Line fails is retried one by one');
        Assert.areEqual(DMT_BulkRequestService.STATUS_PENDING, getItem(lines[0].Id).DMT_Status__c,
            'The items stay pending for the one-by-one retry');
        Assert.areEqual(DMT_Constants.DRAFT, getStatus(lines[0].Id), 'Nothing is committed');
    }

    @IsTest
    static void otherProductsLineFailingItsValidationIsReported() {
        // The factory Other Products line has no customer selected: DMT_OTHER_Line_Validations stops it at Proposal
        DMT_Line__c line = [
            SELECT Id FROM DMT_Line__c
            WHERE RecordType.DeveloperName = 'OtherProducts' AND Status__c = :DMT_Constants.DRAFT
            WITH SYSTEM_MODE LIMIT 1
        ];
        createItems(new List<DMT_Line__c>{ line }, DMT_BulkRequestService.STEP_START);

        Test.startTest();
        DMT_AsyncOrchestrator.deferFlush();
        DMT_BulkRequestService.processChunk(RUN_ID, new List<Id>{ line.Id });
        DMT_AsyncOrchestrator.payloadBuffer.clear();
        DMT_AsyncOrchestrator.resumeFlush();
        Test.stopTest();

        DMT_Bulk_Request_Item__c item = getItem(line.Id);
        Assert.areEqual(DMT_BulkRequestService.STATUS_FAILED, item.DMT_Status__c, 'The validation failure is reported');
        Assert.areEqual(DMT_BulkRequestService.STEP_PROPOSAL, item.DMT_Step__c, 'At the Proposal step');
        Assert.isTrue(item.DMT_Error__c.contains('customer'), item.DMT_Error__c);
        Assert.areEqual(DMT_Constants.DRAFT, getStatus(line.Id), 'The line stays in Draft');
    }

    @IsTest
    static void lineWithoutTriggerRefreshIsDetected() {
        DMT_Line__c line = getTreasuryLines()[0];
        DMT_AsyncOrchestrator.payloadBuffer.clear();

        Test.startTest();
        Set<Id> withoutRefresh = DMT_BulkRequestService.getLinesWithoutRefresh(new List<DMT_Line__c>{ line }, 0);
        DMT_AsyncOrchestrator.enqueue(new DMT_PassportPayload(line.Id, null, 'DMTO_EvaluationLine'));
        Set<Id> afterRefresh = DMT_BulkRequestService.getLinesWithoutRefresh(new List<DMT_Line__c>{ line }, 0);
        DMT_AsyncOrchestrator.payloadBuffer.clear();
        Test.stopTest();

        Assert.isTrue(withoutRefresh.contains(line.Id), 'No refresh queued: the line is reported');
        Assert.isTrue(afterRefresh.isEmpty(), 'A queued refresh clears it');
    }

    @IsTest
    static void chunkJobProcessesTheChunkAndRetriesOneByOne() {
        List<DMT_Line__c> lines = getTreasuryLines();
        createItems(lines, DMT_BulkRequestService.STEP_START);
        TriggerBypass.setBypass();
        update as system new DMT_Line__c(Id = lines[1].Id, Status__c = DMT_Constants.PROPOSAL);
        TriggerBypass.removeBypass();

        Test.startTest();
        new DMT_BulkRequestChunkJob(RUN_ID, new List<Id>{ lines[0].Id, lines[1].Id }).execute(null);
        new DMT_BulkRequestChunkJob(RUN_ID, new List<Id>{ lines[0].Id }, 1, false).execute(null);
        DMT_AsyncOrchestrator.payloadBuffer.clear();
        Test.stopTest();

        Assert.areEqual(DMT_Constants.APPROVAL, getStatus(lines[0].Id), 'The Draft Line reaches Approval');
        DMT_Bulk_Request_Item__c moved = getItem(lines[1].Id);
        Assert.areEqual(DMT_BulkRequestService.STATUS_FAILED, moved.DMT_Status__c, 'A Line moved by someone else is not touched');
        Assert.isTrue(moved.DMT_Error__c.contains('status changed'), moved.DMT_Error__c);
    }

    @IsTest
    static void afterPassportRefreshStartsTheFirstBusinessFeature() {
        DMT_Line__c line = getTreasuryLines()[0];
        createItems(new List<DMT_Line__c>{ line }, DMT_BulkRequestService.STEP_APPROVAL);
        moveToApproval(line);
        savePassport(line, 'N', 'GREEN');

        Test.startTest();
        DMT_BulkRequestService.afterPassportRefresh(line.Id, RUN_ID, true, null);
        logLimits('after the Passport refresh, Case started');
        Test.stopTest();

        DMT_Bulk_Request_Item__c item = getItem(line.Id);
        Assert.areEqual(DMT_BulkRequestService.STATUS_DONE, item.DMT_Status__c, 'The Case must start: ' + item.DMT_Error__c);
        Assert.areEqual(1, [SELECT COUNT() FROM Case WHERE DMT_Line__c = :line.Id AND DMT_Feature_Id__c = 'F4872' WITH SYSTEM_MODE],
            'One approval Case for the first Business feature');
        Assert.isTrue(item.DMT_Summary_Sent__c, 'The only item finished: the report is sent');
        Assert.areEqual(DMT_Constants.APPROVAL, getStatus(line.Id), 'The Line stays in Approval');
    }

    @IsTest
    static void afterPassportRefreshDoesNotStartAnAutoWorkflowFeature() {
        DMT_Line__c line = getTreasuryLines()[0];
        createItems(new List<DMT_Line__c>{ line }, DMT_BulkRequestService.STEP_APPROVAL);
        moveToApproval(line);
        savePassport(line, 'Y', 'GREEN');

        Test.startTest();
        DMT_BulkRequestService.afterPassportRefresh(line.Id, RUN_ID, true, null);
        Test.stopTest();

        DMT_Bulk_Request_Item__c item = getItem(line.Id);
        Assert.areEqual(DMT_BulkRequestService.STATUS_DONE, item.DMT_Status__c, 'The auto-workflow starts that feature');
        Assert.isTrue(item.DMT_Error__c.contains('automatically'), item.DMT_Error__c);
        Assert.areEqual(0, [SELECT COUNT() FROM Case WHERE DMT_Line__c = :line.Id WITH SYSTEM_MODE], 'No second Case');
    }

    @IsTest
    static void afterPassportRefreshFailsWhenNoFeatureHasAWorkflow() {
        DMT_Line__c line = getTreasuryLines()[0];
        createItems(new List<DMT_Line__c>{ line }, DMT_BulkRequestService.STEP_APPROVAL);
        moveToApproval(line);
        // Approval feature without tasks: nothing to request, as on the Passport of the line page
        Passport__c passport = [SELECT Id FROM Passport__c WHERE DMT_Line__c = :line.Id WITH SYSTEM_MODE LIMIT 1];
        passport.DMT_Passport_Save__c = JSON.serialize(new Map<String, Object>{
            'data' => new Map<String, Object>{ 'opportunityId' => line.Line_Id__c, 'features' => new List<Object>{
                new Map<String, Object>{ 'id' => 'F4872', 'name' => 'Local Risk Approval', 'passportSanction' => 'approval',
                    'orderNumber' => 1, 'tasks' => new List<Object>() }
            } }
        });
        update as system passport;

        Test.startTest();
        DMT_BulkRequestService.afterPassportRefresh(line.Id, RUN_ID, true, null);
        Test.stopTest();

        DMT_Bulk_Request_Item__c item = getItem(line.Id);
        Assert.areEqual(DMT_BulkRequestService.STATUS_FAILED, item.DMT_Status__c, 'No request was created: the line fails');
        Assert.isTrue(item.DMT_Error__c.startsWith('No request could be created'), item.DMT_Error__c);
        Assert.areEqual(DMT_Constants.DRAFT, getStatus(line.Id), 'The line goes back to Draft');
    }

    @IsTest
    static void afterPassportRefreshRestoresDraftWhenTheWorkflowIsBlocked() {
        DMT_Line__c line = getTreasuryLines()[0];
        createItems(new List<DMT_Line__c>{ line }, DMT_BulkRequestService.STEP_APPROVAL);
        moveToApproval(line);
        savePassport(line, 'N', 'RED');

        Test.startTest();
        DMT_BulkRequestService.afterPassportRefresh(line.Id, RUN_ID, true, null);
        Test.stopTest();

        DMT_Bulk_Request_Item__c item = getItem(line.Id);
        Assert.areEqual(DMT_BulkRequestService.STATUS_FAILED, item.DMT_Status__c, 'A RED workflowMandatory blocks the Request');
        Assert.areEqual(DMT_BulkRequestService.STEP_CASE, item.DMT_Step__c, 'It failed starting the Case');
        Assert.isTrue(item.DMT_Error__c.contains('Rating missing'), item.DMT_Error__c);
        Assert.areEqual(DMT_Constants.DRAFT, getStatus(line.Id), 'The Line goes back to Draft');
    }

    @IsTest
    static void failedPassportRefreshRestoresDraft() {
        DMT_Line__c line = getTreasuryLines()[0];
        createItems(new List<DMT_Line__c>{ line }, DMT_BulkRequestService.STEP_APPROVAL);
        moveToApproval(line);

        Test.startTest();
        DMT_BulkRequestService.afterPassportRefresh(line.Id, RUN_ID, false, 'Service unavailable');
        Test.stopTest();

        DMT_Bulk_Request_Item__c item = getItem(line.Id);
        Assert.areEqual(DMT_BulkRequestService.STATUS_FAILED, item.DMT_Status__c, 'The refresh failure is reported');
        Assert.areEqual(DMT_BulkRequestService.STEP_PASSPORT, item.DMT_Step__c, 'It failed at the Passport');
        Assert.isTrue(item.DMT_Error__c.contains('Service unavailable'), item.DMT_Error__c);
        Assert.areEqual(DMT_Constants.DRAFT, getStatus(line.Id), 'The Line goes back to Draft');
    }

    @IsTest
    static void passportRefreshOfARunReportsToTheRun() {
        DMT_Line__c line = getTreasuryLines()[0];
        createItems(new List<DMT_Line__c>{ line }, DMT_BulkRequestService.STEP_APPROVAL);
        moveToApproval(line);
        // No Passport record: the refresh throws before any callout and the handler's catch block reports it to the run
        delete as system [SELECT Id FROM Passport__c WHERE DMT_Line__c = :line.Id WITH SYSTEM_MODE];
        DMT_PassportPayload payload = new DMT_PassportPayload(line.Id, line.Client__c, 'DMTO_EvaluationLine');
        payload.bulkRequestRunId = RUN_ID;

        Test.startTest();
        try {
            DMT_Passport_Handler.handlePassportIntegration(payload);
        } catch (Exception e) {
            System.debug(LoggingLevel.INFO, 'Expected refresh failure: ' + e.getMessage());
        }
        Test.stopTest();

        // Without callout mocks the refresh cannot produce a requestable Passport: the run reports and restores
        DMT_Bulk_Request_Item__c item = getItem(line.Id);
        Assert.areEqual(DMT_BulkRequestService.STATUS_FAILED, item.DMT_Status__c, 'The handler reported to the run: ' + item.DMT_Error__c);
        Assert.areEqual(DMT_BulkRequestService.STEP_PASSPORT, item.DMT_Step__c, 'It failed at the Passport refresh');
        Assert.areEqual(DMT_Constants.DRAFT, getStatus(line.Id), 'The Line goes back to Draft');
    }

    @IsTest
    static void successfulPassportRefreshOfARunReportsToTheRun() {
        DMT_Line__c line = getTreasuryLines()[0];
        createItems(new List<DMT_Line__c>{ line }, DMT_BulkRequestService.STEP_APPROVAL);
        moveToApproval(line);
        savePassport(line, 'N', 'GREEN');
        DMT_PassportPayload payload = new DMT_PassportPayload(line.Id, line.Client__c, 'DMTO_EvaluationLine');
        payload.bulkRequestRunId = RUN_ID;
        Test.setMock(HttpCalloutMock.class, new DMT_Integration_MockGenerator());

        Test.startTest();
        DMT_Passport_Handler.handlePassportIntegration(payload);
        Test.stopTest();

        // The refresh saves the mocked Passport and calls the run: the item is no longer pending
        DMT_Bulk_Request_Item__c item = getItem(line.Id);
        Assert.areNotEqual(DMT_BulkRequestService.STATUS_PENDING, item.DMT_Status__c,
            'The handler reported the refresh to the run: ' + item.DMT_Step__c + ' ' + item.DMT_Error__c);
    }

    @IsTest
    static void chunkJobSplitsTheSelectionAndRetriesOneByOne() {
        List<DMT_Line__c> lines = getTreasuryLines();
        createItems(lines, DMT_BulkRequestService.STEP_START);
        List<DMT_Risk_Line_Term__c> terms = new List<DMT_Risk_Line_Term__c>();
        for (DMT_Line__c line : lines) {
            terms.add(DMT_UTIL.buildRiskLineTerm(new Map<Schema.SObjectField, Object>{
                DMT_Risk_Line_Term__c.DMT_Line__c => line.Id, DMT_Risk_Line_Term__c.DMT_Risk_Type__c => 'Derivatives',
                DMT_Risk_Line_Term__c.DMT_Init_Term__c => '0D', DMT_Risk_Line_Term__c.DMT_End_Term__c => '3Y' }));
        }
        TriggerBypass.setBypass();
        insert as system terms;
        TriggerBypass.removeBypass();
        // More Ids than one chunk: the rest goes to the next link of the chain
        List<Id> selection = new List<Id>{ lines[0].Id, lines[1].Id };
        for (Integer i = 0; i < DMT_BulkRequestService.CHUNK_SIZE; i++) {
            selection.add(lines[1].Id);
        }

        Test.startTest();
        new DMT_BulkRequestChunkJob(RUN_ID, selection).execute(null);
        DMT_AsyncOrchestrator.payloadBuffer.clear();
        Test.stopTest();

        Assert.areEqual(DMT_BulkRequestService.STATUS_PENDING, getItem(lines[0].Id).DMT_Status__c,
            'Every Line of the chunk failed: they wait for the one-by-one retry');
        Assert.areEqual(DMT_Constants.DRAFT, getStatus(lines[0].Id), 'Nothing is committed');
    }

    @IsTest
    static void watchdogTimesOutAStalledRunAndSendsTheReport() {
        List<DMT_Line__c> lines = getTreasuryLines();
        createItems(lines, DMT_BulkRequestService.STEP_APPROVAL);
        moveToApproval(lines[0]);

        Test.startTest();
        new DMT_BulkRequestChunkJob(RUN_ID, new List<Id>(), 0, true).execute(null);
        Assert.areEqual(DMT_BulkRequestService.STATUS_PENDING, getItem(lines[0].Id).DMT_Status__c, 'Recent activity: still running');
        DMT_BulkRequestService.nowForTest = Datetime.now().addHours(DMT_BulkRequestService.TIMEOUT_HOURS + 1);
        new DMT_BulkRequestChunkJob(RUN_ID, new List<Id>(), 0, true).execute(null);
        Test.stopTest();

        DMT_Bulk_Request_Item__c item = getItem(lines[0].Id);
        Assert.areEqual(DMT_BulkRequestService.STATUS_FAILED, item.DMT_Status__c, 'A stalled item times out');
        Assert.areEqual(DMT_BulkRequestService.STEP_TIMEOUT, item.DMT_Step__c, 'Reported as Timeout');
        Assert.isTrue(item.DMT_Summary_Sent__c, 'The report is sent');
        Assert.areEqual(DMT_Constants.DRAFT, getStatus(lines[0].Id), 'The stalled Line goes back to Draft');
    }

    // CIBGLOBALD-4872 - Each completion check waits one minute more than the previous one, up to the maximum
    @IsTest
    static void watchdogDelayGrowsUpToTheMaximum() {
        Integer first = DMT_BulkRequestService.WATCHDOG_FIRST_DELAY_MINUTES;
        Integer max = DMT_BulkRequestService.WATCHDOG_MAX_DELAY_MINUTES;

        Test.startTest();
        Integer firstDelay = DMT_BulkRequestChunkJob.watchdogDelayMinutes(1);
        Integer secondDelay = DMT_BulkRequestChunkJob.watchdogDelayMinutes(2);
        Integer thirdDelay = DMT_BulkRequestChunkJob.watchdogDelayMinutes(3);
        Integer lateDelay = DMT_BulkRequestChunkJob.watchdogDelayMinutes(max + 5);
        Test.stopTest();

        Assert.areEqual(first, firstDelay, 'The first check waits the first delay');
        Assert.areEqual(first + 1, secondDelay, 'The second check waits one minute more');
        Assert.areEqual(first + 2, thirdDelay, 'The third check waits two minutes more');
        Assert.areEqual(max, lateDelay, 'The delay never goes over the maximum');
    }

    @IsTest
    static void refreshFailureMessageShowsTheServiceMessage() {
        Map<String, Object> outMap = new Map<String, Object>{
            'message' => 'An error has occurred when calling the service',
            'serviceResponse' => '{"messages":[{"code":"functionalError","message":"00000004#CAMPO DE ENTRADA SIN INFORMAR","type":"FATAL"}]}'
        };

        Test.startTest();
        String serviceMessage = DMT_BulkRequestService.refreshFailureMessage(outMap);
        outMap.put('serviceResponse', 'not json');
        String notJson = DMT_BulkRequestService.refreshFailureMessage(outMap);
        outMap.remove('serviceResponse');
        String withoutBody = DMT_BulkRequestService.refreshFailureMessage(outMap);
        Test.stopTest();

        Assert.areEqual('00000004#CAMPO DE ENTRADA SIN INFORMAR', serviceMessage, 'The service message is reported');
        Assert.areEqual('An error has occurred when calling the service', notJson, 'A body that is not JSON falls back to the generic message');
        Assert.areEqual('An error has occurred when calling the service', withoutBody, 'No body: the generic message');
    }

    @IsTest
    static void reportEscapesTheLineNames() {
        DMT_Line__c line = getTreasuryLines()[0];
        TriggerBypass.setBypass();
        update as system new DMT_Line__c(Id = line.Id, Name = 'Line <b>4872</b>');
        TriggerBypass.removeBypass();
        DMT_Bulk_Request_Item__c item = new DMT_Bulk_Request_Item__c(DMT_Record_Id__c = line.Id,
            DMT_Status__c = DMT_BulkRequestService.STATUS_FAILED, DMT_Step__c = DMT_BulkRequestService.STEP_CASE,
            DMT_Error__c = 'Reason & detail');

        String html = DMT_BulkRequestService.buildReportHtml(new List<DMT_Bulk_Request_Item__c>{ item }, 0);

        Assert.isTrue(html.contains('Line &lt;b&gt;4872&lt;/b&gt;'), html);
        Assert.isTrue(html.contains('Reason &amp; detail'), html);
        Assert.isTrue(html.contains('/lightning/r/' + line.Id + '/view">'), 'The line name links to its record page: ' + html);
    }

    /**
     * @description CIBGLOBALD-4872 - A failure reason that ends with an HTML page returned by a service (e.g. the
     *              hierarchy-positions 403 page) is stored without the page; plain reasons stay as they are.
     */
    @isTest
    static void readableErrorDropsAnHtmlPage() {
        String html = 'Could not obtain group from hierarchy-positions service: <!DOCTYPE html> <html lang="en"><head><title>BBVA</title></head></html>';

        Test.startTest();
        String cut = DMT_BulkRequestService.readableError(html);
        String plain = DMT_BulkRequestService.readableError('Plain reason.');
        String empty = DMT_BulkRequestService.readableError(null);
        Test.stopTest();

        Assert.areEqual('Could not obtain group from hierarchy-positions service (the service answered with an error page).', cut, 'The HTML page must be cut from the reason');
        Assert.areEqual('Plain reason.', plain, 'A reason without HTML must stay as it is');
        Assert.isNull(empty, 'A null reason must stay null');
    }
}
