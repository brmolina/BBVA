/**
 * CIBGLOBALD-4117: first test coverage this class has ever had. Focused on the parts refactored to
 * call the shared single-responsibility services (DMT_TaskCompletionService, DMT_CaseClosureService,
 * DMT_RelatedTaskFinisherService, DMT_DraftStatusService, DMT_DocumentTransferService via
 * DMT_AsyncOrchestrator) - not an exhaustive test of every loadData formula branch. 14/10/2026
 */
@IsTest
private class DMT_ApprovalTemplate_ControllerTest {

    private static final DMT_UtilTestClass DMT_UTIL = new DMT_UtilTestClass();

    private static Id approvalStepRtId() {
        return Schema.SObjectType.Task.getRecordTypeInfosByDeveloperName().get('DMT_Step_Approval').getRecordTypeId();
    }

    private static Map<String, DMT_Task_Type__c> taskTypesByExternalId() {
        Set<Id> taskTypeIds = new Set<Id>();
        for (DMT_Task_Type__c taskType : DMT_Test_DataFactory.generateTaskTypes()) {
            taskTypeIds.add(taskType.Id);
        }

        Map<String, DMT_Task_Type__c> taskTypes = new Map<String, DMT_Task_Type__c>();
        for (DMT_Task_Type__c taskType : [
            SELECT Id, Name, DMT_External_Id__c, DMT_Approver_Field__c, DMT_ApprovalEdit__c
            FROM DMT_Task_Type__c
            WHERE Id IN :taskTypeIds
        ]) {
            taskTypes.put(taskType.DMT_External_Id__c, taskType);
        }
        return taskTypes;
    }

    private static Task createPendingTask(Id caseId, Id taskTypeId, Id ownerId) {
        Task taskRecord = DMT_Test_DataFactory.generateTasksWithOwner(ownerId, approvalStepRtId(), caseId, 1)[0];
        taskRecord.DMT_Task_Type__c = taskTypeId;
        taskRecord.Status = 'In Progress';
        taskRecord.Subject = 'UT Task';
        taskRecord.ActivityDate = Date.today();
        update taskRecord;
        return taskRecord;
    }

    // Changes beeen made for 4794: Create field configuration records without static metadata dependencies.
    private static SObject createApprovalFieldConfig(Id taskTypeId, String templateCode, String apiName, String label, String fieldType) {
        Schema.SObjectType configType = Schema.getGlobalDescribe().get('DMT_Task_Field_Config__c');
        if (configType == null) {
            return null;
        }

        SObject configRecord = configType.newSObject();
        Map<String, Schema.SObjectField> configFields = configType.getDescribe().fields.getMap();
        if (configFields.get('Name') != null && !configFields.get('Name').getDescribe().isAutoNumber()) {
            configRecord.put('Name', 'UT Approval Field ' + label);
        }
        configRecord.put('DMT_Task_Type__c', taskTypeId);
        configRecord.put('DMT_Template__c', templateCode);
        configRecord.put('DMT_Field_Api_Name__c', apiName);
        configRecord.put('DMT_Field_Label__c', label);
        configRecord.put('DMT_Field_Type__c', fieldType);
        configRecord.put('DMT_Required__c', 'N');
        configRecord.put('DMT_Display_Order__c', 1);
        insert configRecord;
        return configRecord;
    }


    private static DMT_Approver__c createApprover(Map<Schema.SObjectField, Object> overrides) {
        DMT_Approver__c approver = DMT_UTIL.createApproverRecord(overrides);

        if (overrides != null && overrides.containsKey(DMT_Approver__c.DMT_Group__c)) {
            String expectedGroupDeveloperName = (String) overrides.get(DMT_Approver__c.DMT_Group__c);
            DMT_Approver__c reloadedApprover = [SELECT Id, DMT_Group__c, DMT_External_Id__c FROM DMT_Approver__c WHERE Id = :approver.Id LIMIT 1];
            if (reloadedApprover.DMT_Group__c != expectedGroupDeveloperName) {
                reloadedApprover.DMT_Group__c = expectedGroupDeveloperName;
                update reloadedApprover;
                approver.DMT_Group__c = expectedGroupDeveloperName;
            }
        }

        return approver;
    }

    private static DMT_Approver_Member__c createApproverMember(Id approverId, Id userId, String accessLevel) {
        DMT_Approver_Member__c approverMember = DMT_UTIL.createApproverMemberRecord(
            new Map<Schema.SObjectField, Object>{
                DMT_Approver_Member__c.DMT_Approver__c => approverId,
                DMT_Approver_Member__c.DMT_User__c => userId,
                DMT_Approver_Member__c.DMT_Access_Level__c => accessLevel
            }
        );
        return approverMember;
    }

    private static DMT_Task_Relationship__c createTaskRelationship(Id fromTaskTypeId, Integer orderNumber, Id toTaskTypeId) {
        DMT_Task_Relationship__c taskRelationship = DMT_UTIL.createTaskRelationshipRecord(
            fromTaskTypeId,
            toTaskTypeId,
            new Map<Schema.SObjectField, Object>{
                DMT_Task_Relationship__c.DMT_Order_Number__c => orderNumber
            }
        );
        DMT_Task_Relationship__c reloadedTaskRelationship = [
            SELECT Id, DMT_From_Task_Type__c, DMT_To_Task_Type__c, DMT_Order_Number__c
            FROM DMT_Task_Relationship__c
            WHERE Id = :taskRelationship.Id
            LIMIT 1
        ];
        if (
            reloadedTaskRelationship.DMT_From_Task_Type__c != fromTaskTypeId ||
            reloadedTaskRelationship.DMT_To_Task_Type__c != toTaskTypeId ||
            reloadedTaskRelationship.DMT_Order_Number__c != orderNumber
        ) {
            reloadedTaskRelationship.DMT_From_Task_Type__c = fromTaskTypeId;
            reloadedTaskRelationship.DMT_To_Task_Type__c = toTaskTypeId;
            reloadedTaskRelationship.DMT_Order_Number__c = orderNumber;
            update reloadedTaskRelationship;
            taskRelationship = reloadedTaskRelationship;
        }

        return taskRelationship;
    }

    private static DMT_Task_Approver_Relationship__c createTaskApproverRelationship(Id approverId, Id taskTypeId) {
        DMT_Task_Approver_Relationship__c taskApproverRelationship = DMT_UTIL.createTaskApproverRelationshipRecord(approverId, taskTypeId);
        return taskApproverRelationship;
    }

    private static String fakeCaseId() {
        return Case.SObjectType.getDescribe().getKeyPrefix() + '000000000000';
    }

    @IsTest
    static void testGetCloseTaskInitialDataHappyPath() {
        Group ownerGroup;
        System.runAs(new User(Id = UserInfo.getUserId())) {
            ownerGroup = DMT_UTIL.createGroupRecord(
                new Map<Schema.SObjectField, Object>{
                    Group.Name => 'UT Init Data Group',
                    Group.DeveloperName => 'UT_Init_Data_Grp',
                    Group.Type => 'Queue'
                }
            );
            DMT_Test_DataFactory.generateQueueSObjectsForCaseAndTask(ownerGroup.Id);
        }

        DMT_Approver__c approver = createApprover(
            new Map<Schema.SObjectField, Object>{
                DMT_Approver__c.Name => 'TestApproverDataFactory',
                DMT_Approver__c.DMT_External_Id__c => 'TestExternalIdDATAFACTORY' + Integer.valueOf((Math.random() * 100000000)),
                DMT_Approver__c.DMT_Group__c => ownerGroup.DeveloperName
            }
        );
        createApproverMember(approver.Id, UserInfo.getUserId(), 'Edit');

        DMT_Line__c line = DMT_Test_DataFactory.generateTestTreasuryLines();
        Map<String, DMT_Task_Type__c> taskTypes = taskTypesByExternalId();
        DMT_Task_Type__c taskType = taskTypes.get('1');
        DMT_Task_Type__c defaultType = taskTypes.get('6');
        taskType.gf_task_ind_type__c = true;
        defaultType.DMT_ApprovalEdit__c = true;
        defaultType.DMT_Approver_Field__c = 'DMT_Approver__c';
        update new List<DMT_Task_Type__c>{ taskType, defaultType };

        Case caseRecord = DMT_UTIL.createCaseRecord(new Map<Schema.SObjectField, Object>{
            Case.OwnerId => ownerGroup.Id,
            Case.RecordTypeId => Schema.SObjectType.Case.getRecordTypeInfosByDeveloperName().get(DMT_Constants.CASE_RT_APPROVAL).getRecordTypeId(),
            Case.DMT_Line__c => line.Id,
            Case.DMT_Feature_Id__c => 'Test',
            Case.DMT_Related_feature_name__c => 'Test1',
            Case.Amount__c => 45,
            Case.DMT_Passport_Sanction__c => 'approval',
            Case.DMT_Closing_Tasks__c => '[{"id":"1"}]'
        });

        Case relatedCase = DMT_UTIL.createCaseRecord(new Map<Schema.SObjectField, Object>{
            Case.DMT_Line__c => line.Id,
            Case.OwnerId => ownerGroup.Id
        });
        Task relatedApprovalTask = createPendingTask(relatedCase.Id, defaultType.Id, ownerGroup.Id);
        Task siblingTask = createPendingTask(caseRecord.Id, defaultType.Id, ownerGroup.Id);
        Task taskRecord = createPendingTask(caseRecord.Id, taskType.Id, ownerGroup.Id);
        Datetime currentTaskCreatedDate = System.now();
        Test.setCreatedDate(relatedApprovalTask.Id, currentTaskCreatedDate.addSeconds(-2));
        Test.setCreatedDate(siblingTask.Id, currentTaskCreatedDate.addSeconds(-1));
        Test.setCreatedDate(taskRecord.Id, currentTaskCreatedDate);
        taskRecord.DMT_Step_Result__c = 'No';
        update taskRecord;

        createTaskRelationship(taskType.Id, 0, defaultType.Id);

        Test.startTest();
        DMT_ApprovalTemplate_Controller.CloseTaskInitDTO initData = DMT_ApprovalTemplate_Controller.getCloseTaskInitialData(caseRecord.Id);
    Map<String, Object> loadData = DMT_ApprovalTemplate_Controller.loadData(caseRecord.Id);
        Test.stopTest();

        System.assertEquals(caseRecord.Id, initData.caseId, 'The initial data must return the Case Id.');
        System.assertNotEquals(null, initData.taskId, 'The initial data must return a current Task Id.');
        System.assertEquals('Edit', initData.accessLevel, 'The owner queue membership must resolve Edit access.');
        System.assertEquals(true, initData.hasRelatedApprovalTask, 'A sibling approval task on the same line must be detected.');
        System.assertEquals(defaultType.DMT_External_Id__c, initData.defaultStepSelected, 'The order-zero relationship must drive the default step.');
        System.assertEquals(relatedApprovalTask.Id != null, true, 'The setup must leave a related approval task in place.');
        System.assertEquals(taskRecord.Id, loadData.get('taskId'), 'loadData must return the active task id on the happy path.');
        System.assertEquals(false, loadData.get('finishStep'), 'loadData must compute finishStep for the close-task state.');
        System.assertEquals(false, loadData.get('returnToProposalDisabled'), 'loadData must enable return to proposal for approval tasks.');
        System.assertEquals(1, ((List<Object>) loadData.get('toTask')).size(), 'loadData must expose one destination task.');
        System.assertEquals(1, ((List<Object>) loadData.get('relatedTasks')).size(), 'loadData must return sibling case tasks.');
    }

    @IsTest
    static void testGetCloseTaskInitialDataThrowsOnMissingCase() {
        String missingCaseId = fakeCaseId();
        Boolean threwNull = false;
        Boolean threwMissing = false;
        Boolean threwNoTask = false;
        Map<String, Object> missingLoadData;
        Map<String, Object> noTaskLoadData;

        Test.startTest();
        try {
            DMT_ApprovalTemplate_Controller.getCloseTaskInitialData(null);
        } catch (AuraHandledException ex) {
            threwNull = true;
            System.assertEquals('recordId is required.', ex.getMessage(), 'Null recordId must surface the expected error.');
        }

        try {
            DMT_ApprovalTemplate_Controller.getCloseTaskInitialData(missingCaseId);
        } catch (AuraHandledException ex) {
            threwMissing = true;
            System.assertEquals('Case not found.', ex.getMessage(), 'Missing Case must surface the expected error.');
        }

        DMT_Line__c line = DMT_Test_DataFactory.generateTestTreasuryLines();
        Case noTaskCase = DMT_UTIL.createCaseRecord(new Map<Schema.SObjectField, Object>{
            Case.DMT_Line__c => line.Id,
            Case.OwnerId => UserInfo.getUserId()
        });
        missingLoadData = DMT_ApprovalTemplate_Controller.loadData(missingCaseId);
        noTaskLoadData = DMT_ApprovalTemplate_Controller.loadData(noTaskCase.Id);
        try {
            DMT_ApprovalTemplate_Controller.getCloseTaskInitialData(noTaskCase.Id);
        } catch (AuraHandledException ex) {
            threwNoTask = true;
            System.assertEquals('No active Task found.', ex.getMessage(), 'A Case without an active Task must raise an AuraHandledException.');
        }
        Test.stopTest();

        System.assert(threwNull, 'Null recordId must raise an AuraHandledException.');
        System.assert(threwMissing, 'Missing Case must raise an AuraHandledException.');
        System.assert(threwNoTask, 'A Case without an active Task must raise an AuraHandledException.');
        System.assertEquals('norecord', missingLoadData.get('taskId'), 'Missing Cases must return the no-record payload.');
        System.assertEquals('norecord', noTaskLoadData.get('taskId'), 'Cases without an open task must return the no-record payload.');
    }

    @IsTest
    static void testSaveStepUpdatesTaskAndCase() {
        DMT_Line__c line = DMT_Test_DataFactory.generateTestTreasuryLines();
        Case caseRecord = DMT_UTIL.createCaseRecord(new Map<Schema.SObjectField, Object>{
            Case.DMT_Line__c => line.Id,
            Case.OwnerId => UserInfo.getUserId()
        });
        DMT_Task_Type__c taskType = taskTypesByExternalId().get('1');
        Task taskRecord = createPendingTask(caseRecord.Id, taskType.Id, UserInfo.getUserId());

        Map<String, Object> records = new Map<String, Object>{
            'taskId' => taskRecord.Id,
            'caseId' => caseRecord.Id,
            'caseStatus' => 'In Progress',
            'stepResult' => 'Yes',
            'comments' => 'UT comment'
        };

        Test.startTest();
        DMT_ApprovalTemplate_Controller.saveStep(JSON.serialize(records));
        Test.stopTest();

        Assert.areEqual('Yes', [SELECT DMT_Step_Result__c FROM Task WHERE Id = :taskRecord.Id].DMT_Step_Result__c, 'saveStep must persist the step result on Task.');
        Assert.areEqual('In Progress', [SELECT Status FROM Case WHERE Id = :caseRecord.Id].Status, 'saveStep must update Case status.');
    }

    // Changes beeen made for 4794: Verify configured Line fields load and persist through Save.
    @IsTest
    static void testConfiguredLineFieldLoadsAndSaves() {
        if (Schema.getGlobalDescribe().get('DMT_Task_Field_Config__c') == null) {
            return;
        }

        DMT_Line__c line = DMT_Test_DataFactory.generateTestTreasuryLines();
        line.Allowed__c = false;
        update line;
        Case caseRecord = DMT_UTIL.createCaseRecord(new Map<Schema.SObjectField, Object>{
            Case.DMT_Line__c => line.Id,
            Case.OwnerId => UserInfo.getUserId()
        });
        DMT_Task_Type__c taskType = taskTypesByExternalId().get('1');
        Task taskRecord = createPendingTask(caseRecord.Id, taskType.Id, UserInfo.getUserId());
        createApprovalFieldConfig(taskType.Id, 'TL', 'DMT_Line__c.Allowed__c', 'Allowed', 'Checkbox');

        Test.startTest();
        Map<String, Object> loadedData = DMT_ApprovalTemplate_Controller.loadData(caseRecord.Id);
        List<Object> configuredFields = (List<Object>) loadedData.get('configurableFields');
        System.assertEquals(1, configuredFields.size(), 'The current task/template field configuration must be loaded.');
        Map<String, Object> configuredField = (Map<String, Object>) configuredFields[0];
        System.assertEquals('DMT_Line__c.Allowed__c', configuredField.get('apiName'));
        System.assertEquals(false, configuredField.get('value'), 'The current Line value must be returned.');

        Map<String, Object> records = new Map<String, Object>{
            'taskId' => taskRecord.Id,
            'caseId' => caseRecord.Id,
            'caseStatus' => 'In Progress',
            'stepResult' => 'Yes',
            'customFieldValues' => new Map<String, Object>{ 'DMT_Line__c.Allowed__c' => true }
        };
        DMT_ApprovalTemplate_Controller.saveStep(JSON.serialize(records));
        Test.stopTest();

        System.assertEquals(true, [SELECT Allowed__c FROM DMT_Line__c WHERE Id = :line.Id].Allowed__c,
            'Save must persist the configured field on its related Line.');

        SObject updatedLine = Database.queryWithBinds(
            'SELECT DMT_Line_Approval_Template_Change__c FROM DMT_Line__c WHERE Id = :lineId',
            new Map<String, Object>{ 'lineId' => line.Id },
            AccessLevel.SYSTEM_MODE
        );
        String changeStamp = (String) updatedLine.get('DMT_Line_Approval_Template_Change__c');
        String changeStampPrefix = UserInfo.getUserId() + '_';
        System.assert(
            changeStamp != null && changeStamp.startsWith(changeStampPrefix),
            'The Line change stamp must start with the acting user Id and an underscore.'
        );
        Datetime parsedChangeDate = Datetime.valueOf(changeStamp.substring(changeStampPrefix.length()));
        System.assertNotEquals(null, parsedChangeDate, 'The change stamp must end in yyyy-MM-dd HH:mm:ss.');
    }

    // Changes been made for CIBGLOBALD-4794 v2: Cover configured Opportunity persistence in the controller suite without changing Opportunity trigger tests.
    @IsTest
    static void testConfiguredOpportunityFieldSavesAndSkipsUnchangedValue() {
        if (Schema.getGlobalDescribe().get('DMT_Task_Field_Config__c') == null) {
            return;
        }

        // Changes been made for CIBGLOBALD-4794 v2: Keep the Opportunity outside Ready to close so this test isolates controller persistence.
        Opportunity opp = DMT_Test_DataFactory.generateOpportunity(
            new Map<Schema.SObjectField, Object>{ Opportunity.StageName => 'Proposal' }
        );
        // Changes been made for CIBGLOBALD-4794 v2: Query the generated Opportunity name because the test factory returns a partial SObject.
        String originalOpportunityName = [SELECT Name FROM Opportunity WHERE Id = :opp.Id].Name;
        Case caseRecord = DMT_Util.createCaseRecord(new Map<Schema.SObjectField, Object>{
            Case.OwnerId => UserInfo.getUserId(),
            Case.Opportunity_Id__c => opp.Id
        });
        DMT_Task_Type__c taskType = taskTypesByExternalId().get('1');
        Task taskRecord = createPendingTask(caseRecord.Id, taskType.Id, UserInfo.getUserId());
        createApprovalFieldConfig(taskType.Id, 'TO', 'Opportunity.Name', 'Opportunity Name', 'Text');

        Map<String, Object> records = new Map<String, Object>{
            'taskId' => taskRecord.Id,
            'caseId' => caseRecord.Id,
            'caseStatus' => 'In Progress',
            'stepResult' => 'Yes',
            'customFieldValues' => new Map<String, Object>{ 'Opportunity.Name' => originalOpportunityName }
        };

        // Changes been made for CIBGLOBALD-4794 v2: Confirm an unchanged Opportunity value avoids replacement-task creation.
        Test.startTest();
        DMT_ApprovalTemplate_Controller.saveStep(JSON.serialize(records));
        System.assertEquals(1, [SELECT COUNT() FROM Task WHERE WhatId = :caseRecord.Id],
            'Saving an unchanged Opportunity value must not create another approval Task.');

        // Changes been made for CIBGLOBALD-4794 v2: Confirm changed configured Opportunity values persist through the controller.
        String changedName = 'Changed by Approval Template';
        records.put('customFieldValues', new Map<String, Object>{ 'Opportunity.Name' => changedName });
        DMT_ApprovalTemplate_Controller.saveStep(JSON.serialize(records));
        Test.stopTest();

        System.assertEquals(changedName, [SELECT Name FROM Opportunity WHERE Id = :opp.Id].Name,
            'The configured Opportunity value must be persisted.');
        System.assertEquals(1, [SELECT COUNT() FROM Task WHERE WhatId = :caseRecord.Id],
            'An Opportunity outside Ready to close must not restart its approval Task.');
    }

    // Changes beeen made for 4794: Verify configured Line fields persist through Save and Close.
    @IsTest
    static void testConfiguredLineFieldSaveAndClose() {
        if (Schema.getGlobalDescribe().get('DMT_Task_Field_Config__c') == null) {
            return;
        }

        DMT_Line__c line = DMT_Test_DataFactory.generateTestTreasuryLines();
        line.Allowed__c = false;
        update line;
        Case caseRecord = DMT_UTIL.createCaseRecord(new Map<Schema.SObjectField, Object>{
            Case.DMT_Line__c => line.Id,
            Case.OwnerId => UserInfo.getUserId()
        });
        DMT_Task_Type__c taskType = taskTypesByExternalId().get('1');
        Task taskRecord = createPendingTask(caseRecord.Id, taskType.Id, UserInfo.getUserId());
        createApprovalFieldConfig(taskType.Id, 'TL', 'DMT_Line__c.Allowed__c', 'Allowed', 'Checkbox');

        Map<String, Object> records = new Map<String, Object>{
            'taskId' => taskRecord.Id,
            'caseId' => caseRecord.Id,
            'caseStatus' => 'Finished',
            'stepResult' => 'Yes',
            'customFieldValues' => new Map<String, Object>{ 'DMT_Line__c.Allowed__c' => true }
        };

        Test.startTest();
        Map<String, Object> result = DMT_ApprovalTemplate_Controller.saveAndCloseStep(JSON.serialize(records));
        Test.stopTest();

        System.assertEquals('TRUE', result.get('saveCloseTask'), 'Save & Close must complete normally.');
        System.assertEquals(true, [SELECT Allowed__c FROM DMT_Line__c WHERE Id = :line.Id].Allowed__c,
            'Save & Close must persist the configured field before closing.');
    }

    // Changes beeen made for 4794: Verify TA values load and persist through DMT_Task_Field_Value__c.
    @IsTest
    static void testConfiguredTAFieldLoadsAndSaves() {
        if (
            Schema.getGlobalDescribe().get('DMT_Task_Field_Config__c') == null ||
            Schema.getGlobalDescribe().get('DMT_Task_Field_Value__c') == null
        ) {
            return;
        }

        DMT_Line__c line = DMT_Test_DataFactory.generateTestTreasuryLines();
        Case caseRecord = DMT_UTIL.createCaseRecord(new Map<Schema.SObjectField, Object>{
            Case.DMT_Line__c => line.Id,
            Case.OwnerId => UserInfo.getUserId()
        });
        DMT_Task_Type__c taskType = taskTypesByExternalId().get('1');
        Task taskRecord = createPendingTask(caseRecord.Id, taskType.Id, UserInfo.getUserId());
        SObject fieldConfig = createApprovalFieldConfig(taskType.Id, 'TA', null, 'TA Example', 'Text');
        Id fieldConfigId = (Id) fieldConfig.get('Id');
        String taApiName = 'TA.' + String.valueOf(fieldConfigId);
        Schema.SObjectType valueType = Schema.getGlobalDescribe().get('DMT_Task_Field_Value__c');
        SObject initialValueRecord = valueType.newSObject();
        initialValueRecord.put('DMT_TaskId__c', String.valueOf(taskRecord.Id));
        initialValueRecord.put('DMT_Field_Key__c', String.valueOf(taskType.Id));
        initialValueRecord.put('DMT_Task_Field_Config__c', fieldConfigId);
        initialValueRecord.put('DMT_Field_Value__c', 'Initial value');
        insert initialValueRecord;

        Test.startTest();
        Map<String, Object> loadedData = DMT_ApprovalTemplate_Controller.loadData(caseRecord.Id);
        List<Object> configuredFields = (List<Object>) loadedData.get('configurableFields');
        Map<String, Object> taField;
        for (Object configuredField : configuredFields) {
            Map<String, Object> fieldRow = (Map<String, Object>) configuredField;
            if (fieldRow.get('apiName') == taApiName) {
                taField = fieldRow;
                break;
            }
        }
        System.assertNotEquals(null, taField, 'TA fields must load alongside the Line template fields.');
        System.assertEquals('Initial value', taField.get('value'), 'The existing TA value must be loaded.');

        Map<String, Object> records = new Map<String, Object>{
            'taskId' => taskRecord.Id,
            'caseId' => caseRecord.Id,
            'caseStatus' => 'In Progress',
            'stepResult' => 'Yes',
            'customFieldValues' => new Map<String, Object>{ taApiName => 'TA test value' }
        };
        DMT_ApprovalTemplate_Controller.saveStep(JSON.serialize(records));
        Test.stopTest();

        List<SObject> savedValues = Database.queryWithBinds(
            'SELECT Id, DMT_TaskId__c, DMT_Field_Value__c FROM DMT_Task_Field_Value__c' +
            ' WHERE DMT_TaskId__c = :taskIdValue AND DMT_Task_Field_Config__c = :fieldConfigId LIMIT 1',
            new Map<String, Object>{ 'taskIdValue' => String.valueOf(taskRecord.Id), 'fieldConfigId' => fieldConfigId },
            AccessLevel.SYSTEM_MODE
        );
        System.assertEquals(1, savedValues.size(), 'The existing value record must be reused for the active Task.');
        System.assertEquals(initialValueRecord.get('Id'), savedValues[0].get('Id'), 'Saving must preserve the existing value record Id.');
        System.assertEquals(String.valueOf(taskRecord.Id), savedValues[0].get('DMT_TaskId__c'), 'Saving must preserve the active TaskId.');
        System.assertEquals('TA test value', savedValues[0].get('DMT_Field_Value__c'));
    }

    // Changes beeen made for 4794: Create the TA value row on first save using the Task Type key.
    @IsTest
    static void testConfiguredTAFieldCreatesValueOnSave() {
        if (
            Schema.getGlobalDescribe().get('DMT_Task_Field_Config__c') == null ||
            Schema.getGlobalDescribe().get('DMT_Task_Field_Value__c') == null
        ) {
            return;
        }

        DMT_Line__c line = DMT_Test_DataFactory.generateTestTreasuryLines();
        Case caseRecord = DMT_UTIL.createCaseRecord(new Map<Schema.SObjectField, Object>{
            Case.DMT_Line__c => line.Id,
            Case.OwnerId => UserInfo.getUserId()
        });
        DMT_Task_Type__c taskType = taskTypesByExternalId().get('1');
        Task taskRecord = createPendingTask(caseRecord.Id, taskType.Id, UserInfo.getUserId());
        SObject fieldConfig = createApprovalFieldConfig(taskType.Id, 'TA', null, 'TA First Save', 'Text');
        Id fieldConfigId = (Id) fieldConfig.get('Id');
        String taApiName = 'TA.' + String.valueOf(fieldConfigId);

        Test.startTest();
        Map<String, Object> loadedData = DMT_ApprovalTemplate_Controller.loadData(caseRecord.Id);
        List<Object> configuredFields = (List<Object>) loadedData.get('configurableFields');
        Map<String, Object> taField;
        for (Object configuredField : configuredFields) {
            Map<String, Object> fieldRow = (Map<String, Object>) configuredField;
            if (fieldRow.get('apiName') == taApiName) {
                taField = fieldRow;
                break;
            }
        }
        System.assertNotEquals(null, taField, 'TA config must load even before its value row exists.');
        System.assertEquals(null, taField.get('value'), 'A new TA field without a default starts empty.');

        Map<String, Object> records = new Map<String, Object>{
            'taskId' => taskRecord.Id,
            'caseId' => caseRecord.Id,
            'caseStatus' => 'In Progress',
            'stepResult' => 'Yes',
            'customFieldValues' => new Map<String, Object>{ taApiName => 'First saved value' }
        };
        DMT_ApprovalTemplate_Controller.saveStep(JSON.serialize(records));
        Test.stopTest();

        List<SObject> savedValues = Database.queryWithBinds(
            'SELECT Id, DMT_TaskId__c, DMT_Field_Key__c, DMT_Field_Value__c, DMT_Task_Field_Config__c' +
            ' FROM DMT_Task_Field_Value__c WHERE DMT_TaskId__c = :taskIdValue' +
            ' AND DMT_Task_Field_Config__c = :fieldConfigId LIMIT 1',
            new Map<String, Object>{ 'taskIdValue' => String.valueOf(taskRecord.Id), 'fieldConfigId' => fieldConfigId },
            AccessLevel.SYSTEM_MODE
        );
        System.assertEquals(1, savedValues.size(), 'First save must create one TA value row.');
        System.assertEquals(String.valueOf(taskRecord.Id), savedValues[0].get('DMT_TaskId__c'));
        System.assertEquals(String.valueOf(taskType.Id), savedValues[0].get('DMT_Field_Key__c'));
        System.assertEquals(fieldConfigId, savedValues[0].get('DMT_Task_Field_Config__c'));
        System.assertEquals('First saved value', savedValues[0].get('DMT_Field_Value__c'));
    }

    // Changes beeen made for 4794: Apply only Picklist defaults present in configured options.
    @IsTest
    static void testConfiguredPicklistDefaults() {
        if (
            Schema.getGlobalDescribe().get('DMT_Task_Field_Config__c') == null ||
            Schema.getGlobalDescribe().get('DMT_Task_Field_Value__c') == null
        ) {
            return;
        }

        DMT_Line__c line = DMT_Test_DataFactory.generateTestTreasuryLines();
        Case caseRecord = DMT_UTIL.createCaseRecord(new Map<Schema.SObjectField, Object>{
            Case.DMT_Line__c => line.Id,
            Case.OwnerId => UserInfo.getUserId()
        });
        DMT_Task_Type__c taskType = taskTypesByExternalId().get('1');
        Task taskRecord = createPendingTask(caseRecord.Id, taskType.Id, UserInfo.getUserId());
        List<Map<String, String>> picklistOptions = new List<Map<String, String>>{
            new Map<String, String>{ 'label' => 'First', 'value' => '1' },
            new Map<String, String>{ 'label' => 'Second', 'value' => '2' }
        };

        SObject validDefaultConfig = createApprovalFieldConfig(taskType.Id, 'TA', null, 'Valid default', 'Picklist');
        validDefaultConfig.put('DMT_Default_Value__c', '2');
        validDefaultConfig.put('DMT_Picklist_Options__c', JSON.serialize(picklistOptions));
        update validDefaultConfig;

        SObject invalidDefaultConfig = createApprovalFieldConfig(taskType.Id, 'TA', null, 'Invalid default', 'Picklist');
        invalidDefaultConfig.put('DMT_Default_Value__c', '3');
        invalidDefaultConfig.put('DMT_Picklist_Options__c', JSON.serialize(picklistOptions));
        update invalidDefaultConfig;

        Test.startTest();
        Map<String, Object> loadedData = DMT_ApprovalTemplate_Controller.loadData(caseRecord.Id);
        Test.stopTest();

        Map<String, Object> fieldByApiName = new Map<String, Object>();
        for (Object configuredField : (List<Object>) loadedData.get('configurableFields')) {
            Map<String, Object> fieldRow = (Map<String, Object>) configuredField;
            fieldByApiName.put((String) fieldRow.get('apiName'), fieldRow.get('value'));
        }
        System.assertEquals('2', fieldByApiName.get('TA.' + String.valueOf(validDefaultConfig.get('Id'))),
            'A valid configured option must be used as the default.');
        // Changes been made for CIBGLOBALD-4794 v2: Accept Salesforce's null normalization for blank Text values.
        Object invalidDefaultValue = fieldByApiName.get('TA.' + String.valueOf(invalidDefaultConfig.get('Id')));
        System.assert(invalidDefaultValue == null || String.isBlank(String.valueOf(invalidDefaultValue)),
            'A default not present in the options must not be used.');
    }

    // Changes beeen made for 4794: Reject configured Percent values above 100 percent.
    @IsTest
    static void testConfiguredPercentRejectsValuesAbove100() {
        if (
            Schema.getGlobalDescribe().get('DMT_Task_Field_Config__c') == null ||
            Schema.getGlobalDescribe().get('DMT_Task_Field_Value__c') == null
        ) {
            return;
        }

        DMT_Line__c line = DMT_Test_DataFactory.generateTestTreasuryLines();
        Case caseRecord = DMT_UTIL.createCaseRecord(new Map<Schema.SObjectField, Object>{
            Case.DMT_Line__c => line.Id,
            Case.OwnerId => UserInfo.getUserId()
        });
        DMT_Task_Type__c taskType = taskTypesByExternalId().get('1');
        Task taskRecord = createPendingTask(caseRecord.Id, taskType.Id, UserInfo.getUserId());
        SObject fieldConfig = createApprovalFieldConfig(taskType.Id, 'TA', null, 'Percent limit', 'Percent');
        SObject taskValue = Schema.getGlobalDescribe().get('DMT_Task_Field_Value__c').newSObject();
        taskValue.put('DMT_TaskId__c', String.valueOf(taskRecord.Id));
        taskValue.put('DMT_Task_Field_Config__c', fieldConfig.get('Id'));
        taskValue.put('DMT_Field_Value__c', '0.5');
        insert taskValue;

        Map<String, Object> records = new Map<String, Object>{
            'taskId' => taskRecord.Id,
            'caseId' => caseRecord.Id,
            'caseStatus' => 'In Progress',
            'stepResult' => 'Yes',
            'customFieldValues' => new Map<String, Object>{
                'TA.' + String.valueOf(fieldConfig.get('Id')) => 1.01
            }
        };

        Boolean didRejectValue = false;
        Test.startTest();
        try {
            DMT_ApprovalTemplate_Controller.saveStep(JSON.serialize(records));
        } catch (AuraHandledException exceptionInstance) {
            // Changes been made for CIBGLOBALD-4794 v2: Assert rejection without relying on Aura's exposed error text.
            didRejectValue = true;
        }
        Test.stopTest();

        System.assertEquals(true, didRejectValue, 'A value above 100% must not be saved.');
    }

    // Changes beeen made for 4794: Ignore TA values linked to a different Task Id.
    @IsTest
    static void testConfiguredTAFieldIgnoresOtherTaskId() {
        if (
            Schema.getGlobalDescribe().get('DMT_Task_Field_Config__c') == null ||
            Schema.getGlobalDescribe().get('DMT_Task_Field_Value__c') == null
        ) {
            return;
        }

        DMT_Line__c line = DMT_Test_DataFactory.generateTestTreasuryLines();
        Case caseRecord = DMT_UTIL.createCaseRecord(new Map<Schema.SObjectField, Object>{
            Case.DMT_Line__c => line.Id,
            Case.OwnerId => UserInfo.getUserId()
        });
        DMT_Task_Type__c taskType = taskTypesByExternalId().get('1');
        Task previousTask = createPendingTask(caseRecord.Id, taskType.Id, UserInfo.getUserId());
        previousTask.Status = 'Completed';
        update previousTask;
        createPendingTask(caseRecord.Id, taskType.Id, UserInfo.getUserId());
        SObject fieldConfig = createApprovalFieldConfig(taskType.Id, 'TA', null, 'TA Example', 'Text');
        SObject valueRecord = Schema.getGlobalDescribe().get('DMT_Task_Field_Value__c').newSObject();
        valueRecord.put('DMT_TaskId__c', String.valueOf(previousTask.Id));
        valueRecord.put('DMT_Task_Field_Config__c', fieldConfig.get('Id'));
        valueRecord.put('DMT_Field_Value__c', 'Previous task value');
        insert valueRecord;

        Test.startTest();
        Map<String, Object> loadedData = DMT_ApprovalTemplate_Controller.loadData(caseRecord.Id);
        Test.stopTest();

        String taApiName = 'TA.' + String.valueOf(fieldConfig.get('Id'));
        for (Object configuredField : (List<Object>) loadedData.get('configurableFields')) {
            Map<String, Object> fieldRow = (Map<String, Object>) configuredField;
            System.assertNotEquals(taApiName, fieldRow.get('apiName'), 'A TA field tied to another Task must not load.');
        }
    }

    // Changes beeen made for 4794: Normalize Required strings and default unknown values to N.
    @IsTest
    static void testConfiguredRequiredFlagNormalization() {
        if (
            Schema.getGlobalDescribe().get('DMT_Task_Field_Config__c') == null ||
            Schema.getGlobalDescribe().get('DMT_Task_Field_Value__c') == null
        ) {
            return;
        }

        DMT_Line__c line = DMT_Test_DataFactory.generateTestTreasuryLines();
        Case caseRecord = DMT_UTIL.createCaseRecord(new Map<Schema.SObjectField, Object>{
            Case.DMT_Line__c => line.Id,
            Case.OwnerId => UserInfo.getUserId()
        });
        DMT_Task_Type__c taskType = taskTypesByExternalId().get('1');
        Task taskRecord = createPendingTask(caseRecord.Id, taskType.Id, UserInfo.getUserId());
        Map<String, Boolean> expectedRequiredByApiName = new Map<String, Boolean>();
        Map<String, String> rawRequiredValues = new Map<String, String>{
            'Y' => 'Y',
            'YES' => 'YES',
            'N' => 'N',
            'NO' => 'NO',
            'BLANK' => '',
            'UNKNOWN' => 'enabled'
        };

        for (String testKey : rawRequiredValues.keySet()) {
            SObject fieldConfig = createApprovalFieldConfig(taskType.Id, 'TA', null, 'Required ' + testKey, 'Text');
            fieldConfig.put('DMT_Required__c', rawRequiredValues.get(testKey));
            update fieldConfig;
            expectedRequiredByApiName.put(
                'TA.' + String.valueOf(fieldConfig.get('Id')),
                testKey == 'Y' || testKey == 'YES'
            );

            SObject valueRecord = Schema.getGlobalDescribe().get('DMT_Task_Field_Value__c').newSObject();
            valueRecord.put('DMT_TaskId__c', String.valueOf(taskRecord.Id));
            valueRecord.put('DMT_Task_Field_Config__c', fieldConfig.get('Id'));
            valueRecord.put('DMT_Field_Value__c', 'Test value');
            insert valueRecord;
        }

        Test.startTest();
        Map<String, Object> loadedData = DMT_ApprovalTemplate_Controller.loadData(caseRecord.Id);
        Test.stopTest();

        for (Map<String, Object> configuredField : (List<Map<String, Object>>) loadedData.get('configurableFields')) {
            String apiName = (String) configuredField.get('apiName');
            if (expectedRequiredByApiName.containsKey(apiName)) {
                System.assertEquals(expectedRequiredByApiName.get(apiName), configuredField.get('required'),
                    'Required normalization failed for ' + apiName + '.');
            }
        }
    }

    @IsTest
    static void testSaveAndCloseStep() {
        DMT_Line__c line = DMT_Test_DataFactory.generateTestTreasuryLines();
        Case caseRecord = DMT_UTIL.createCaseRecord(new Map<Schema.SObjectField, Object>{
            Case.DMT_Line__c => line.Id,
            Case.OwnerId => UserInfo.getUserId()
        });
        DMT_Task_Type__c taskType = taskTypesByExternalId().get('1');
        Task taskRecord = createPendingTask(caseRecord.Id, taskType.Id, UserInfo.getUserId());

        Map<String, Object> records = new Map<String, Object>{
            'taskId' => taskRecord.Id,
            'caseId' => caseRecord.Id,
            'caseStatus' => 'Finished',
            'stepResult' => 'Yes'
        };

        Test.startTest();
        Map<String, Object> result = DMT_ApprovalTemplate_Controller.saveAndCloseStep(JSON.serialize(records));
        Test.stopTest();

        Assert.areEqual('TRUE', result.get('saveCloseTask'), 'saveAndCloseStep must signal success.');
        Assert.areEqual('Finished', [SELECT Status FROM Case WHERE Id = :caseRecord.Id].Status, 'saveAndCloseStep must update the Case to Finished.');
    }

    @IsTest
    static void saveAndCloseStepReturnsFreshButtonState() {
        DMT_Line__c line = DMT_Test_DataFactory.generateTestTreasuryLines();
        Case caseRecord = DMT_UTIL.createCaseRecord(new Map<Schema.SObjectField, Object>{
            Case.DMT_Line__c => line.Id,
            Case.OwnerId => UserInfo.getUserId()
        });
        DMT_Task_Type__c taskType = taskTypesByExternalId().get('1');
        Task taskRecord = createPendingTask(caseRecord.Id, taskType.Id, UserInfo.getUserId());
        String recordsJson = JSON.serialize(new Map<String, Object>{
            'taskId' => taskRecord.Id,
            'caseId' => caseRecord.Id,
            'stepResult' => 'Yes',
            'comments' => 'Closed comments',
            'Committee_Label' => 'Closed committee',
            'caseStatus' => 'In Progress'
        });

        Test.startTest();
        Map<String, Object> result = DMT_ApprovalTemplate_Controller.saveAndCloseStep(recordsJson);
        Test.stopTest();

        System.assertEquals('TRUE', result.get('saveCloseTask'), 'saveAndCloseStep must return the saveCloseTask flag.');
        System.assertEquals(false, result.get('buttonDisabled'), 'Button must be enabled after saving a step result.');
        Task updatedTask = [SELECT Description, DMT_Step_Result__c, DMT_Committee_Label__c FROM Task WHERE Id = :taskRecord.Id];
        System.assertEquals('Closed comments', updatedTask.Description, 'Task comments must be persisted.');
        System.assertEquals('Yes', updatedTask.DMT_Step_Result__c, 'Task result must be persisted.');
        System.assertEquals('Closed committee', updatedTask.DMT_Committee_Label__c, 'Task committee label must be persisted.');
    }

    @IsTest
    static void testReturnToProposalMovesLineToDraft() {
        Group approverGroup;
        System.runAs(new User(Id = UserInfo.getUserId())) {
            approverGroup = DMT_UTIL.createGroupRecord(
                new Map<Schema.SObjectField, Object>{
                    Group.Name => 'UT Return Approver Group',
                    Group.DeveloperName => 'UT_Return_Approver_Grp',
                    Group.Type => 'Queue'
                }
            );
            DMT_Test_DataFactory.generateQueueSObjectsForCaseAndTask(approverGroup.Id);
        }
        createApprover(
            new Map<Schema.SObjectField, Object>{
                DMT_Approver__c.Name => 'UT Return Approver',
                DMT_Approver__c.DMT_External_Id__c => 'UT_RETURN_APPROVER',
                DMT_Approver__c.DMT_Group__c => approverGroup.DeveloperName
            }
        );
        DMT_Line__c line = DMT_Test_DataFactory.generateTestTreasuryLines();
        Case caseRecord = DMT_UTIL.createCaseRecord(new Map<Schema.SObjectField, Object>{
            Case.DMT_Line__c => line.Id,
            Case.OwnerId => UserInfo.getUserId()
        });
        DMT_Task_Type__c taskType = taskTypesByExternalId().get('1');
        Task selectedTask = createPendingTask(caseRecord.Id, taskType.Id, approverGroup.Id);
        DMT_Line__c proposalLine = DMT_Test_DataFactory.generateTestOtherLines();
        Case proposalCase = DMT_UTIL.createCaseRecord(new Map<Schema.SObjectField, Object>{
            Case.DMT_Line__c => proposalLine.Id,
            Case.OwnerId => UserInfo.getUserId()
        });
        Task proposalTask = createPendingTask(proposalCase.Id, taskType.Id, approverGroup.Id);

        Map<String, Object> context = new Map<String, Object>{
            'DMT_LineOpportunity__c' => 'L',
            'LineId' => line.Id
        };
        Map<String, Object> proposalContext = new Map<String, Object>{
            'DMT_LineOpportunity__c' => 'L',
            'LineId' => proposalLine.Id
        };

        Test.startTest();
        DMT_ApprovalTemplate_Controller.returnToProposal(
            caseRecord.Id, selectedTask.Id, JSON.serialize(new Map<String, Object>()), JSON.serialize(context), 'Draft'
        );
        DMT_ApprovalTemplate_Controller.returnToProposal(
            proposalCase.Id, proposalTask.Id, JSON.serialize(new Map<String, Object>()), JSON.serialize(proposalContext), 'Proposal'
        );
        Test.stopTest();

        Assert.areEqual('Draft', [SELECT Status__c FROM DMT_Line__c WHERE Id = :line.Id].Status__c, 'Line must move to Draft when returning to proposal.');
        Assert.areEqual('Finished', [SELECT Status FROM Case WHERE Id = :caseRecord.Id].Status, 'Case must be finished after returnToProposal.');
        DMT_Line__c updatedProposalLine = [SELECT Status__c, Allowed__c FROM DMT_Line__c WHERE Id = :proposalLine.Id];
        Assert.areEqual('Proposal', updatedProposalLine.Status__c, 'Proposal status must use the dedicated line update branch.');
        Assert.areEqual(false, updatedProposalLine.Allowed__c, 'The temporary Allowed flag must be reset after moving back to Proposal.');
        Assert.areEqual('Finished', [SELECT Status FROM Case WHERE Id = :proposalCase.Id].Status, 'The proposal Case must also be finished.');
    }

    @IsTest
    static void testCloseTaskWithApproverInsertsNextStepTask() {
        Group approverGroup;
        System.runAs(new User(Id = UserInfo.getUserId())) {
            approverGroup = DMT_UTIL.createGroupRecord(
                new Map<Schema.SObjectField, Object>{
                    Group.Name => 'UT Close Approver Group',
                    Group.DeveloperName => 'UT_Close_Approver_Grp',
                    Group.Type => 'Queue'
                }
            );
            DMT_Test_DataFactory.generateQueueSObjectsForCaseAndTask(approverGroup.Id);
        }

        DMT_Approver__c approver = createApprover(
            new Map<Schema.SObjectField, Object>{
                DMT_Approver__c.Name => 'UT Close Approver',
                DMT_Approver__c.DMT_External_Id__c => 'UT_CLOSE_APPROVER',
                DMT_Approver__c.DMT_Group__c => approverGroup.DeveloperName});
                
        DMT_Approver__c reloadedApprover = [SELECT Id, DMT_Group__c, DMT_External_Id__c FROM DMT_Approver__c WHERE Id = :approver.Id LIMIT 1];
        if (reloadedApprover.DMT_Group__c != approverGroup.DeveloperName) {
            reloadedApprover.DMT_Group__c = approverGroup.DeveloperName;
            update reloadedApprover;
        }

        DMT_Line__c line = DMT_Test_DataFactory.generateTestTreasuryLines();
        Case caseRecord = DMT_UTIL.createCaseRecord(new Map<Schema.SObjectField, Object>{
            Case.DMT_Line__c => line.Id,
            Case.OwnerId => UserInfo.getUserId()
        });
        Map<String, DMT_Task_Type__c> taskTypes = taskTypesByExternalId();
        DMT_Task_Type__c currentType = taskTypes.get('1');
        DMT_Task_Type__c nextType = taskTypes.get('6');
        Task taskRecord = createPendingTask(caseRecord.Id, currentType.Id, approverGroup.Id);
        createTaskRelationship(currentType.Id, 1, nextType.Id);

        Test.startTest();
        DMT_ApprovalTemplate_Controller.CloseTaskResult result =
            DMT_ApprovalTemplate_Controller.executeCloseTask(
                caseRecord.Id,
                taskRecord.Id,
                nextType.DMT_External_Id__c,
                approver.DMT_External_Id__c
            );
        Test.stopTest();

        Case updatedCase = [SELECT Status, OwnerId FROM Case WHERE Id = :caseRecord.Id];
        Task updatedCurrentTask = [SELECT Status FROM Task WHERE Id = :taskRecord.Id];
        List<Task> nextTasks = [
            SELECT Id, OwnerId, DMT_Task_Type__c, Status
            FROM Task
            WHERE WhatId = :caseRecord.Id AND DMT_Task_Type__c = :nextType.Id
        ];

        System.assertEquals(true, result.success, 'Close task flow should succeed.');
        System.assertEquals('Pending', updatedCase.Status, 'Case should move to Pending.');
        System.assertEquals(approverGroup.Id, updatedCase.OwnerId, 'Case owner should move to the approver queue.');
        System.assertEquals('Completed', updatedCurrentTask.Status, 'Current task should be completed.');
        System.assertEquals(1, nextTasks.size(), 'One next-step task should be created.');
        System.assertEquals(approverGroup.Id, nextTasks[0].OwnerId, 'Next task should be assigned to the approver queue.');
    }

    // Changes been made for CIBGLOBALD-4794 v2: Reject a close request when a configured-field save replaced the active approval Task.
    @IsTest
    static void executeCloseTaskRejectsReplacedApprovalTask() {
        DMT_Line__c line = DMT_Test_DataFactory.generateTestTreasuryLines();
        Case caseRecord = DMT_Util.createCaseRecord(new Map<Schema.SObjectField, Object>{
            Case.DMT_Line__c => line.Id,
            Case.OwnerId => UserInfo.getUserId()
        });
        DMT_Task_Type__c taskType = taskTypesByExternalId().get('1');
        Task staleTask = createPendingTask(caseRecord.Id, taskType.Id, UserInfo.getUserId());
        Test.setCreatedDate(staleTask.Id, Datetime.now().addMinutes(-1));
        createPendingTask(caseRecord.Id, taskType.Id, UserInfo.getUserId());

        Boolean rejected = false;
        Test.startTest();
        try {
            DMT_ApprovalTemplate_Controller.executeCloseTask(
                caseRecord.Id,
                staleTask.Id,
                taskType.DMT_External_Id__c,
                'UT_APPROVER'
            );
        } catch (AuraHandledException expectedException) {
            rejected = true;
        }
        Test.stopTest();

        System.assertEquals(true, rejected, 'A stale approval Task must not be used to route the Case.');
    }

    @IsTest
    static void testGetApproversForStepBlankReturnsEmpty() {
        Id nullRecordId = null;
        String blankStep = '';
        Boolean threw = false;
        Test.startTest();
        try {
            DMT_ApprovalTemplate_Controller.getCloseTaskApprovers(nullRecordId, blankStep);
        } catch (AuraHandledException e) {
            threw = true;
        }
        Test.stopTest();

        Assert.isTrue(threw, 'Blank step selection must raise an AuraHandledException.');
    }

    @IsTest
    static void approverAndValidationHelpersCoverEmptyAndMissingBranches() {
        DMT_Line__c line = DMT_Test_DataFactory.generateTestTreasuryLines();
        Case caseRecord = DMT_UTIL.createCaseRecord(new Map<Schema.SObjectField, Object>{
            Case.DMT_Line__c => line.Id,
            Case.OwnerId => UserInfo.getUserId()
        });
        DMT_Task_Type__c currentType = taskTypesByExternalId().get('1');
        createPendingTask(caseRecord.Id, currentType.Id, UserInfo.getUserId());

        Test.startTest();
        try {
            DMT_ApprovalTemplate_Controller.getCloseTaskApprovers(null, currentType.DMT_External_Id__c);
            System.assert(false, 'Expected AuraHandledException for null recordId');
        } catch (AuraHandledException ex) {
            System.assertEquals('recordId is required.', ex.getMessage(), 'Null recordId must raise the expected error.');
        }

        try {
            DMT_ApprovalTemplate_Controller.getCloseTaskApprovers(caseRecord.Id, null);
            System.assert(false, 'Expected AuraHandledException for blank stepSelected');
        } catch (AuraHandledException ex) {
            System.assertEquals('stepSelected is required.', ex.getMessage(), 'Blank stepSelected must raise the expected error.');
        }

        try {
            DMT_ApprovalTemplate_Controller.getCloseTaskApprovers(caseRecord.Id, 'DOES_NOT_EXIST');
            System.assert(false, 'Expected AuraHandledException for missing task type');
        } catch (AuraHandledException ex) {
            System.assertEquals('Selected Task Type not found.', ex.getMessage(), 'Unknown external id must raise the expected error.');
        }

        String validationMessage = DMT_ApprovalTemplate_Controller.extractValidationMessage('plain validation message');
        Test.stopTest();

        System.assertEquals(
            'There is an incorrect value in the line, which is why the approval process cannot be completed.',
            validationMessage,
            'Validation message must be normalized from the raw text.'
        );
    }

    @IsTest
    static void getApproversForStepWithRelationshipReturnsApproverList() {
        DMT_Line__c line = DMT_Test_DataFactory.generateTestTreasuryLines();
        Case caseRecord = DMT_UTIL.createCaseRecord(new Map<Schema.SObjectField, Object>{
            Case.DMT_Line__c => line.Id,
            Case.OwnerId => UserInfo.getUserId()
        });
        Map<String, DMT_Task_Type__c> taskTypes = taskTypesByExternalId();
        DMT_Task_Type__c fromType = taskTypes.get('1');
        DMT_Task_Type__c toType = taskTypes.get('6');
        toType.DMT_Approver_Field__c = 'DMT_Approver__c';
        toType.DMT_ApprovalEdit__c = true;
        update toType;
        createPendingTask(caseRecord.Id, fromType.Id, UserInfo.getUserId());
        createTaskRelationship(fromType.Id, 1, toType.Id);
        String approverExternalId = 'UT_APPROVER_' + String.valueOf(Math.abs(Crypto.getRandomLong()));
        DMT_Approver__c approver = createApprover(
            new Map<Schema.SObjectField, Object>{
                DMT_Approver__c.Name => 'UT Approver',
                DMT_Approver__c.DMT_External_Id__c => approverExternalId
            }
        );
        Case relatedCase = DMT_UTIL.createCaseRecord(new Map<Schema.SObjectField, Object>{
            Case.DMT_Line__c => line.Id,
            Case.OwnerId => UserInfo.getUserId()
        });
        createPendingTask(relatedCase.Id, toType.Id, UserInfo.getUserId());
        createTaskApproverRelationship(approver.Id, toType.Id);

        Test.startTest();
        DMT_ApprovalTemplate_Controller.TaskSelectionDTO result =
            DMT_ApprovalTemplate_Controller.getCloseTaskApprovers(caseRecord.Id, toType.DMT_External_Id__c);
        Test.stopTest();

        System.assertEquals(1, result.approvers.size(), 'The selected task type should return one approver.');
        System.assertEquals(approverExternalId, result.approvers[0].value, 'The approver external id must be returned as the value.');
        System.assertEquals(true, result.showApprovers, 'Without approval-line state, the approver selector must stay visible.');
    }

    @IsTest
    static void testSaveStepThrowsAuraHandledExceptionOnBadJson() {
        Boolean threw = false;
        Test.startTest();
        try {
            DMT_ApprovalTemplate_Controller.saveStep('not valid json');
        } catch (AuraHandledException e) {
            threw = true;
        }
        Test.stopTest();

        Assert.isTrue(threw, 'Malformed JSON input must surface as an AuraHandledException.');
    }

    @IsTest
    static void testSaveAndCloseStepThrowsOnBadJson() {
        Boolean threw = false;
        Test.startTest();
        try {
            DMT_ApprovalTemplate_Controller.saveAndCloseStep('not valid json');
        } catch (AuraHandledException e) {
            threw = true;
        }
        Test.stopTest();

        Assert.isTrue(threw, 'Malformed JSON input must surface as an AuraHandledException.');
    }

    @IsTest
    static void testFinishCaseConditionThrowsOnBadJson() {
        String fakeCaseIdValue = fakeCaseId();
        String nullTaskId = null;
        Boolean threw = false;
        Group approverGroup;
        System.runAs(new User(Id = UserInfo.getUserId())) {
            approverGroup = DMT_UTIL.createGroupRecord(
                new Map<Schema.SObjectField, Object>{
                    Group.Name => 'UT Finish Approver Group',
                    Group.DeveloperName => 'UT_Finish_Approver_Grp',
                    Group.Type => 'Queue'
                }
            );
            DMT_Test_DataFactory.generateQueueSObjectsForCaseAndTask(approverGroup.Id);
        }
        createApprover(
            new Map<Schema.SObjectField, Object>{
                DMT_Approver__c.Name => 'UT Finish Approver',
                DMT_Approver__c.DMT_External_Id__c => 'UT_FINISH_APPROVER',
                DMT_Approver__c.DMT_Group__c => approverGroup.DeveloperName
            }
        );
        DMT_Line__c line = DMT_Test_DataFactory.generateTestTreasuryLines();
        Case caseRecord = DMT_UTIL.createCaseRecord(new Map<Schema.SObjectField, Object>{
            Case.DMT_Line__c => line.Id,
            Case.OwnerId => UserInfo.getUserId()
        });
        DMT_Task_Type__c currentType = taskTypesByExternalId().get('1');
        Task currentTask = createPendingTask(caseRecord.Id, currentType.Id, approverGroup.Id);
        Task relatedTask = createPendingTask(caseRecord.Id, currentType.Id, UserInfo.getUserId());
        // Changes been made for CIBGLOBALD-4794 v2: Keep the current Task latest without changing the related-task insertion order.
        Test.setCreatedDate(relatedTask.Id, Datetime.now().addMinutes(-1));
        Map<String, Object> context = new Map<String, Object>{
            'DMT_LineOpportunity__c' => 'L',
            'LineId' => line.Id
        };

        Test.startTest();
        DMT_ApprovalTemplate_Controller.finishCaseCondition(caseRecord.Id, currentTask.Id, '{}', JSON.serialize(context));
        try {
            DMT_ApprovalTemplate_Controller.finishCaseCondition(fakeCaseIdValue, nullTaskId, '{}', 'not valid json');
        } catch (AuraHandledException e) {
            threw = true;
        }
        Test.stopTest();

        Assert.isTrue(threw, 'Malformed JSON input must surface as an AuraHandledException.');
        Assert.areEqual('Finished', [SELECT Status FROM Case WHERE Id = :caseRecord.Id].Status, 'finishCaseCondition must finish the Case on the happy path.');
        Assert.areEqual('Finished', [SELECT Status FROM Task WHERE Id = :currentTask.Id].Status, 'finishCaseCondition must finish the current task through the related-task finisher.');
        Assert.areEqual('Finished', [SELECT Status FROM Task WHERE Id = :relatedTask.Id].Status, 'finishCaseCondition must finish sibling tasks on the same Case.');
    }

    @IsTest
    static void testReturnToProposalThrowsOnBadJson() {
        String fakeCaseIdValue = fakeCaseId();
        String nullTaskId = null;
        Boolean threw = false;
        Test.startTest();
        try {
            DMT_ApprovalTemplate_Controller.returnToProposal(fakeCaseIdValue, nullTaskId, '{}', 'not valid json', 'Draft');
        } catch (AuraHandledException e) {
            threw = true;
        }
        Test.stopTest();

        Assert.isTrue(threw, 'Malformed JSON input must surface as an AuraHandledException.');
    }

    @IsTest
    static void testCloseTaskWithApproverThrowsOnBadJson() {
        String fakeCaseIdValue = fakeCaseId();
        Id nullTaskId = null;
        Boolean threw = false;
        Test.startTest();
        try {
            DMT_ApprovalTemplate_Controller.executeCloseTask(fakeCaseIdValue, nullTaskId, 'not valid json', '{}');
        } catch (AuraHandledException e) {
            threw = true;
        }
        Test.stopTest();

        Assert.isTrue(threw, 'Malformed JSON input must surface as an AuraHandledException.');
    }

    @IsTest
    static void testGetApproversForStepWithoutRelationshipReturnsEmpty() {
        DMT_Line__c line = DMT_Test_DataFactory.generateTestTreasuryLines();
        Case caseRecord = DMT_UTIL.createCaseRecord(new Map<Schema.SObjectField, Object>{
            Case.DMT_Line__c => line.Id,
            Case.OwnerId => UserInfo.getUserId()
        });
        DMT_Task_Type__c stepType = taskTypesByExternalId().get('1');

        Test.startTest();
        DMT_ApprovalTemplate_Controller.TaskSelectionDTO selection =
            DMT_ApprovalTemplate_Controller.getCloseTaskApprovers(caseRecord.Id, stepType.DMT_External_Id__c);
        Test.stopTest();

        Assert.areEqual(0, selection.approvers.size(), 'Without a task-approver relationship, no approvers should be returned.');
    }

    @IsTest
    static void closeTaskWithApproverUpdatesTaskAndCaseStatus() {
        DMT_Approver__c approver = createApprover(
            new Map<Schema.SObjectField, Object>{
                DMT_Approver__c.Name => 'UT Close Approver',
                DMT_Approver__c.DMT_External_Id__c => 'UT_CLOSE_APPROVER'
            }
        );
        DMT_Approver__c reloadedApprover = [SELECT Id, DMT_Group__c, DMT_External_Id__c FROM DMT_Approver__c WHERE Id = :approver.Id LIMIT 1];
        Group approverGroup = [SELECT Id, DeveloperName FROM Group WHERE DeveloperName = :reloadedApprover.DMT_Group__c LIMIT 1];
        String missingApproverExternalId = 'UT_MISSING_APPROVER_' + approver.Id;
        String missingTaskTypeExternalId = 'UT_MISSING_TASK_TYPE_' + approver.Id;
        System.runAs(new User(Id = UserInfo.getUserId())) {
            if ([SELECT COUNT() FROM QueueSobject WHERE QueueId = :approverGroup.Id AND SobjectType = 'Task'] == 0) {
                DMT_UTIL.createQueueSObjectRecord(new Map<Schema.SObjectField, Object>{QueueSobject.QueueId => approverGroup.Id, QueueSobject.SobjectType => 'Task'});
            }
            if ([SELECT COUNT() FROM QueueSobject WHERE QueueId = :approverGroup.Id AND SobjectType = 'Case'] == 0) {
                DMT_UTIL.createQueueSObjectRecord(new Map<Schema.SObjectField, Object>{QueueSobject.QueueId => approverGroup.Id, QueueSobject.SobjectType => 'Case'});
            }
        }

        DMT_Line__c line = DMT_Test_DataFactory.generateTestTreasuryLines();
        Case caseRecord = DMT_UTIL.createCaseRecord(new Map<Schema.SObjectField, Object>{
            Case.DMT_Line__c => line.Id,
            Case.OwnerId => UserInfo.getUserId()
        });
        Map<String, DMT_Task_Type__c> taskTypes = taskTypesByExternalId();
        DMT_Task_Type__c currentType = taskTypes.get('1');
        DMT_Task_Type__c nextType = taskTypes.get('6');
        Task taskRecord = createPendingTask(caseRecord.Id, currentType.Id, approverGroup.Id);
        createTaskRelationship(currentType.Id, 1, nextType.Id);

        Test.startTest();
        DMT_ApprovalTemplate_Controller.CloseTaskResult result =
            DMT_ApprovalTemplate_Controller.executeCloseTask(
                caseRecord.Id,
                taskRecord.Id,
                nextType.DMT_External_Id__c,
                approver.DMT_External_Id__c
            );
        Test.stopTest();

        Case updatedCase = [SELECT Status, OwnerId FROM Case WHERE Id = :caseRecord.Id];
        Task updatedCurrentTask = [SELECT Status FROM Task WHERE Id = :taskRecord.Id];
        List<Task> nextTasks = [
            SELECT Id, OwnerId, DMT_Task_Type__c, Status
            FROM Task
            WHERE WhatId = :caseRecord.Id AND DMT_Task_Type__c = :nextType.Id
        ];

        System.assertEquals(true, result.success, 'Close task flow should succeed.');
        System.assertEquals('Pending', updatedCase.Status, 'Case should move to Pending.');
        System.assertEquals(approverGroup.Id, updatedCase.OwnerId, 'Case owner should move to the approver queue.');
        System.assertEquals('Completed', updatedCurrentTask.Status, 'Current task should be completed.');
        System.assertEquals(1, nextTasks.size(), 'One next-step task should be created.');
        System.assertEquals(approverGroup.Id, nextTasks[0].OwnerId, 'Next task should be assigned to the approver queue.');
    }

    @IsTest
    static void testExecuteCloseTaskFlowValidatesRequiredParameters() {
        DMT_Line__c line = DMT_Test_DataFactory.generateTestTreasuryLines();
        Case caseRecord = DMT_UTIL.createCaseRecord(new Map<Schema.SObjectField, Object>{
            Case.DMT_Line__c => line.Id,
            Case.OwnerId => UserInfo.getUserId()
        });
        DMT_Task_Type__c currentType = taskTypesByExternalId().get('1');
        Task taskRecord = createPendingTask(caseRecord.Id, currentType.Id, UserInfo.getUserId());

        DMT_Approver__c approver = createApprover(
            new Map<Schema.SObjectField, Object>{
                DMT_Approver__c.Name => 'UT Validation Approver',
                DMT_Approver__c.DMT_External_Id__c => 'UT_VALIDATION_APPROVER'
            }
        );

        Boolean threwCase = false;
        Boolean threwTask = false;
        Boolean threwStep = false;
        Boolean threwApprover = false;

        Test.startTest();
        try {
            DMT_TaskApprovalFlowService.executeCloseTaskFlow(null, taskRecord.Id, currentType.DMT_External_Id__c, approver.DMT_External_Id__c);
        } catch (AuraHandledException ex) {
            threwCase = true;
            System.assertEquals('Case Id is required.', ex.getMessage(), 'Null caseId must be rejected.');
        }

        try {
            DMT_TaskApprovalFlowService.executeCloseTaskFlow(caseRecord.Id, null, currentType.DMT_External_Id__c, approver.DMT_External_Id__c);
        } catch (AuraHandledException ex) {
            threwTask = true;
            System.assertEquals('Current Task Id is required.', ex.getMessage(), 'Null currentTaskId must be rejected.');
        }

        try {
            DMT_TaskApprovalFlowService.executeCloseTaskFlow(caseRecord.Id, taskRecord.Id, '', approver.DMT_External_Id__c);
        } catch (AuraHandledException ex) {
            threwStep = true;
            System.assertEquals('You must select a Task.', ex.getMessage(), 'Blank stepSelected must be rejected.');
        }

        try {
            DMT_TaskApprovalFlowService.executeCloseTaskFlow(caseRecord.Id, taskRecord.Id, currentType.DMT_External_Id__c, '');
        } catch (AuraHandledException ex) {
            threwApprover = true;
            System.assertEquals('You must select an Approver.', ex.getMessage(), 'Blank approverSelected must be rejected.');
        }
        Test.stopTest();

        System.assert(threwCase, 'The flow must validate a null case id.');
        System.assert(threwTask, 'The flow must validate a null current task id.');
        System.assert(threwStep, 'The flow must validate a blank step selection.');
        System.assert(threwApprover, 'The flow must validate a blank approver selection.');
    }

    @IsTest
    static void testExecuteCloseTaskFlowThrowsWhenApproverOrTaskTypeMissing() {
        DMT_Line__c line = DMT_Test_DataFactory.generateTestTreasuryLines();
        Case caseRecord = DMT_UTIL.createCaseRecord(new Map<Schema.SObjectField, Object>{
            Case.DMT_Line__c => line.Id,
            Case.OwnerId => UserInfo.getUserId()
        });
        DMT_Task_Type__c currentType = taskTypesByExternalId().get('1');
        Task taskRecord;

        DMT_Approver__c approver = createApprover(
            new Map<Schema.SObjectField, Object>{
                DMT_Approver__c.Name => 'UT Missing Branch Approver',
                DMT_Approver__c.DMT_External_Id__c => 'UT_MISSING_BRANCH_APPROVER'
            }
        );
        DMT_Approver__c reloadedApprover = [SELECT Id, DMT_Group__c, DMT_External_Id__c FROM DMT_Approver__c WHERE Id = :approver.Id LIMIT 1];
        Group approverGroup = [SELECT Id, DeveloperName FROM Group WHERE DeveloperName = :reloadedApprover.DMT_Group__c LIMIT 1];
        System.runAs(new User(Id = UserInfo.getUserId())) {
            if ([SELECT COUNT() FROM QueueSobject WHERE QueueId = :approverGroup.Id AND SobjectType = 'Task'] == 0) {
                DMT_UTIL.createQueueSObjectRecord(new Map<Schema.SObjectField, Object>{QueueSobject.QueueId => approverGroup.Id, QueueSobject.SobjectType => 'Task'});
            }
            if ([SELECT COUNT() FROM QueueSobject WHERE QueueId = :approverGroup.Id AND SobjectType = 'Case'] == 0) {
                DMT_UTIL.createQueueSObjectRecord(new Map<Schema.SObjectField, Object>{QueueSobject.QueueId => approverGroup.Id, QueueSobject.SobjectType => 'Case'});
            }
        }
        taskRecord = createPendingTask(caseRecord.Id, currentType.Id, approverGroup.Id);
        String missingApproverExternalId = approver.DMT_External_Id__c + '_NOT_FOUND';
        String missingTaskTypeExternalId = currentType.DMT_External_Id__c + '_NOT_FOUND';

        Boolean threwMissingApprover = false;
        Boolean threwMissingTaskType = false;

        Test.startTest();
        try {
            DMT_TaskApprovalFlowService.executeCloseTaskFlow(caseRecord.Id, taskRecord.Id, currentType.DMT_External_Id__c, missingApproverExternalId);
        } catch (AuraHandledException ex) {
            threwMissingApprover = true;
        }

        try {
            DMT_TaskApprovalFlowService.executeCloseTaskFlow(caseRecord.Id, taskRecord.Id, missingTaskTypeExternalId, approver.DMT_External_Id__c);
        } catch (AuraHandledException ex) {
            threwMissingTaskType = true;
        }
        Test.stopTest();

        System.assert(threwMissingApprover, 'The flow must reject an unknown approver.');
        System.assert(threwMissingTaskType, 'The flow must reject an unknown task type.');
    }
}