/**
 * CIBGLOBALD-5255 - Tests of the data a renderer declares (DMT_DataRequirementRenderer) and that
 * DMT_ViewController.loadDataForComponents loads once per view: the sector head approval Task of the
 * Opportunity client renderers (DMT_NBC_OppClientRenderer_IBF / _GTB / _GTB_Local), reached through the
 * NBC Client, GTB Global Client and GTB Local NBC Client delegators. Renderers never query.
 * The wrapper is built from DMT_View_Selector.getOpportunityWithRelatedData, as DMT_ViewController.loadRelatedData does.
 */
@IsTest
private class DMT_RendererDataRequirementsTest {
    private static final DMT_UtilTestClass DMT_UTIL = new DMT_UtilTestClass();
    private static final String SECTOR_HEAD_APPROVER_NAME = 'UT Sector Head';
    private static final String SECTOR_HEAD_YES_FLAG = 'UT Approved';
    private static final String SECTOR_HEAD_NO_FLAG = 'UT Rejected';
    private static final String SECTOR_HEAD_NA_FLAG = 'UT Not Applicable';
    private static final String IBF = 'IB&F';
    private static final String GTB = 'GTB';
    private static final String EXTENSION_RCF_TL = 'Extension RCF & TL';
    private static final String KEY = DMT_ViewController.DATA_SECTOR_HEAD_APPROVAL_TASK;
    private static final String NOT_LOADED_MESSAGE = KEY + ' not loaded by DMT_ViewController.loadDataForComponents';

    @IsTest
    static void loadsSectorHeadTaskOnceForTheViewAndRendersItsResult() {
        Opportunity opp = DMT_Test_DataFactory.generateOpportunity(new Map<Schema.SObjectField, Object>{ Opportunity.DMT_Product_Area__c => IBF });
        String groupDeveloperName = createClientWithSectorHead(opp.Id);
        createSectorHeadQueue(groupDeveloperName);
        createCompletedApprovalTask(opp.Id, groupDeveloperName);
        DMT_ViewController.LineDataWrapper data = buildWrapper(opp.Id);
        // IB&F with Extension RCF & TL: NBC Client and GTB Global Client both route to the GTB renderer, both need the Task
        data.opportunity.DMT_Capital_Action__c = EXTENSION_RCF_TL;
        Set<String> componentNames = new Set<String>{ 'NBC Client', 'GTB Global Client' };

        Test.startTest();
        Integer queriesStart = Limits.getQueries();
        DMT_ViewController.loadDataForComponents(data, componentNames);
        Integer queriesFirstLoad = Limits.getQueries() - queriesStart;
        DMT_ViewController.loadDataForComponents(data, componentNames);
        Integer queriesSecondLoad = Limits.getQueries() - queriesStart - queriesFirstLoad;
        Integer queriesBeforeRender = Limits.getQueries();
        String result = new DMT_NBC_ClientRenderer().renderHtml(data);
        Integer queriesRender = Limits.getQueries() - queriesBeforeRender;
        Test.stopTest();

        Assert.areEqual(1, queriesFirstLoad, 'Two components needing the sector head Task must cost one query.');
        Assert.areEqual(0, queriesSecondLoad, 'A requirement already loaded must not be queried again.');
        Assert.areEqual(0, queriesRender, 'renderHtml must not query.');
        Assert.isTrue(data.loadedDataRequirements.contains(KEY), 'The requirement must be marked as loaded.');
        Assert.isNotNull(data.sectorHeadApprovalTask, 'The completed approval Task of the sector head group must be loaded.');
        Assert.areEqual('Yes', data.sectorHeadApprovalTask.DMT_Step_Result__c, 'The loaded Task is the completed one with result Yes.');
        Assert.isTrue(result.contains(' - ' + SECTOR_HEAD_YES_FLAG), 'Sector Head must show the Yes flag of the loaded Task: ' + result);
    }

    @IsTest
    static void noSectorHeadMarksTheRequirementLoadedWithoutQuery() {
        Opportunity opp = DMT_Test_DataFactory.generateOpportunity(new Map<Schema.SObjectField, Object>{ Opportunity.DMT_Product_Area__c => IBF });
        DMT_UTIL.createOpportunityClientRecord(opp.Id);
        DMT_ViewController.LineDataWrapper data = buildWrapper(opp.Id);

        Test.startTest();
        Integer queriesStart = Limits.getQueries();
        DMT_ViewController.loadDataForComponents(data, new Set<String>{ 'NBC Client' });
        Integer queriesLoad = Limits.getQueries() - queriesStart;
        String result = new DMT_NBC_ClientRenderer().renderHtml(data);
        Test.stopTest();

        Assert.areEqual(0, queriesLoad, 'No sector head group means no Task query.');
        Assert.isTrue(data.loadedDataRequirements.contains(KEY), 'The requirement must be marked as loaded.');
        Assert.isNull(data.sectorHeadApprovalTask, 'No Task without a sector head group.');
        Assert.isFalse(result.contains(NOT_LOADED_MESSAGE), 'The renderer must find the requirement loaded: ' + result);
    }

    @IsTest
    static void gtbGlobalClientOnIbfLoadsNothingBecauseTheSectionShowsTheGtbWarning() {
        Opportunity opp = DMT_Test_DataFactory.generateOpportunity(new Map<Schema.SObjectField, Object>{ Opportunity.DMT_Product_Area__c => IBF });
        String groupDeveloperName = createClientWithSectorHead(opp.Id);
        createSectorHeadQueue(groupDeveloperName);
        createCompletedApprovalTask(opp.Id, groupDeveloperName);
        DMT_ViewController.LineDataWrapper data = buildWrapper(opp.Id);

        Test.startTest();
        Integer queriesStart = Limits.getQueries();
        DMT_ViewController.loadDataForComponents(data, new Set<String>{ 'GTB Global Client' });
        Integer queriesLoad = Limits.getQueries() - queriesStart;
        String result = new DMT_GTB_Global_ClientRenderer().renderHtml(data);
        Test.stopTest();

        Assert.areEqual(0, queriesLoad, 'GTB Global Client on IB&F shows the GTB warning and must not load the Task.');
        Assert.isTrue(data.loadedDataRequirements.isEmpty(), 'Nothing must be marked as loaded.');
        Assert.isTrue(result.contains('only available for opportunities with Product Area GTB'), 'The section shows the GTB warning: ' + result);
    }

    @IsTest
    static void componentsWithoutRequirementLoadNothing() {
        Opportunity opp = DMT_Test_DataFactory.generateOpportunity(new Map<Schema.SObjectField, Object>{ Opportunity.DMT_Product_Area__c => IBF });
        createClientWithSectorHead(opp.Id);
        DMT_ViewController.LineDataWrapper data = buildWrapper(opp.Id);
        // Not a DMT Opportunity record type: the three delegators route to no renderer
        data.recordTypeId = null;

        Test.startTest();
        Integer queriesStart = Limits.getQueries();
        DMT_ViewController.loadDataForComponents(data, new Set<String>{ 'NBC Client', 'GTB Global Client', 'GTB Local NBC Client', 'Page Break', 'UT Unknown Component' });
        Integer queriesLoad = Limits.getQueries() - queriesStart;
        Test.stopTest();

        Assert.areEqual(0, queriesLoad, 'No component of the view needs the sector head Task.');
        Assert.isTrue(data.loadedDataRequirements.isEmpty(), 'Nothing must be marked as loaded.');
    }

    @IsTest
    static void clientRenderersUseTheLoadedTaskAndFailLoudWhenNotLoaded() {
        Opportunity ibfOpp = DMT_Test_DataFactory.generateOpportunity(new Map<Schema.SObjectField, Object>{ Opportunity.DMT_Product_Area__c => IBF });
        Opportunity gtbOpp = DMT_Test_DataFactory.generateOpportunity(new Map<Schema.SObjectField, Object>{ Opportunity.DMT_Product_Area__c => GTB });
        DMT_UTIL.createOpportunityClientRecord(ibfOpp.Id);
        DMT_UTIL.createOpportunityClientRecord(gtbOpp.Id);
        DMT_Approver__c approver = DMT_UTIL.createApproverRecord();
        DMT_ViewController.LineDataWrapper ibfData = buildWrapper(ibfOpp.Id);
        DMT_ViewController.LineDataWrapper gtbData = buildWrapper(gtbOpp.Id);
        Map<DMT_ViewRenderer, DMT_ViewController.LineDataWrapper> dataByRenderer = new Map<DMT_ViewRenderer, DMT_ViewController.LineDataWrapper>{
            new DMT_NBC_OppClientRenderer_IBF() => ibfData,
            new DMT_NBC_OppClientRenderer_GTB() => gtbData,
            new DMT_NBC_OppClientRenderer_GTB_Local() => gtbData
        };
        Map<String, String> flagByResult = new Map<String, String>{ 'Yes' => SECTOR_HEAD_YES_FLAG, 'No' => SECTOR_HEAD_NO_FLAG, 'NA' => SECTOR_HEAD_NA_FLAG };
        DMT_Task_Type__c taskType = new DMT_Task_Type__c(DMT_Yes_Flag__c = SECTOR_HEAD_YES_FLAG, DMT_No_Flag__c = SECTOR_HEAD_NO_FLAG, DMT_NA_Flag__c = SECTOR_HEAD_NA_FLAG);

        Test.startTest();
        for (DMT_ViewRenderer renderer : dataByRenderer.keySet()) {
            DMT_ViewController.LineDataWrapper data = dataByRenderer.get(renderer);
            setSectorHeadInMemory(data, approver.Id);
            data.loadedDataRequirements = new Set<String>();
            data.sectorHeadApprovalTask = null;
            String notLoaded = renderer.renderHtml(data);

            data.loadedDataRequirements.add(KEY);
            String noTask = renderer.renderHtml(data);

            Map<String, String> htmlByResult = new Map<String, String>();
            Integer queriesBeforeRender = Limits.getQueries();
            for (String stepResult : flagByResult.keySet()) {
                data.sectorHeadApprovalTask = new Task(DMT_Step_Result__c = stepResult, DMT_Task_Type__r = taskType);
                htmlByResult.put(stepResult, renderer.renderHtml(data));
            }
            Integer queriesRender = Limits.getQueries() - queriesBeforeRender;

            String rendererName = String.valueOf(renderer).substringBefore(':');
            Assert.isTrue(notLoaded.contains(NOT_LOADED_MESSAGE), rendererName + ' must fail loud when the Task was not loaded: ' + notLoaded);
            Assert.isTrue(noTask.contains(SECTOR_HEAD_APPROVER_NAME), rendererName + ' must show the approver without a Task: ' + noTask);
            Assert.isFalse(noTask.contains(SECTOR_HEAD_APPROVER_NAME + ' - '), rendererName + ' must not show a result without a Task: ' + noTask);
            for (String stepResult : flagByResult.keySet()) {
                String html = htmlByResult.get(stepResult);
                Assert.isTrue(html.contains(SECTOR_HEAD_APPROVER_NAME + ' - ' + flagByResult.get(stepResult)), rendererName + ' must show the ' + stepResult + ' flag of the loaded Task: ' + html);
            }
            Assert.areEqual(0, queriesRender, rendererName + ' renderHtml must not query.');
        }
        Test.stopTest();
    }

    @IsTest
    static void delegatorsDeclareTheRequirementsOfTheRoutedRendererOnly() {
        Opportunity ibfOpp = DMT_Test_DataFactory.generateOpportunity(new Map<Schema.SObjectField, Object>{ Opportunity.DMT_Product_Area__c => IBF });
        Opportunity gtbOpp = DMT_Test_DataFactory.generateOpportunity(new Map<Schema.SObjectField, Object>{ Opportunity.DMT_Product_Area__c => GTB });
        DMT_UTIL.createOpportunityClientRecord(ibfOpp.Id);
        DMT_UTIL.createOpportunityClientRecord(gtbOpp.Id);
        DMT_ViewController.LineDataWrapper ibfData = buildWrapper(ibfOpp.Id);
        DMT_ViewController.LineDataWrapper gtbData = buildWrapper(gtbOpp.Id);
        DMT_ViewController.LineDataWrapper noRouteData = buildWrapper(ibfOpp.Id);
        noRouteData.recordTypeId = null;
        DMT_ViewController.LineDataWrapper extensionData = buildWrapper(ibfOpp.Id);
        extensionData.opportunity.DMT_Capital_Action__c = EXTENSION_RCF_TL;

        Test.startTest();
        Set<String> nbcIbf = new DMT_NBC_ClientRenderer().getDataRequirements(ibfData);
        Set<String> globalIbf = new DMT_GTB_Global_ClientRenderer().getDataRequirements(ibfData);
        Set<String> globalGtb = new DMT_GTB_Global_ClientRenderer().getDataRequirements(gtbData);
        Set<String> globalExtension = new DMT_GTB_Global_ClientRenderer().getDataRequirements(extensionData);
        Set<String> nbcExtension = new DMT_NBC_ClientRenderer().getDataRequirements(extensionData);
        Set<String> localGtb = new DMT_GTB_Local_ClientRenderer().getDataRequirements(gtbData);
        Set<String> nbcNoRoute = new DMT_NBC_ClientRenderer().getDataRequirements(noRouteData);
        Set<String> globalNoRoute = new DMT_GTB_Global_ClientRenderer().getDataRequirements(noRouteData);
        Set<String> localNoRoute = new DMT_GTB_Local_ClientRenderer().getDataRequirements(noRouteData);
        Set<String> nbcNull = new DMT_NBC_ClientRenderer().getDataRequirements(null);
        Set<String> globalNull = new DMT_GTB_Global_ClientRenderer().getDataRequirements(null);
        Set<String> localNull = new DMT_GTB_Local_ClientRenderer().getDataRequirements(null);
        Set<String> factoryIbf = DMT_RendererFactory.getDataRequirements(new Set<String>{ 'NBC Client', 'GTB Global Client', 'Page Break' }, ibfData);
        Test.stopTest();

        Assert.isTrue(nbcIbf.contains(KEY), 'NBC Client routes IB&F to the IBF renderer, which needs the Task.');
        Assert.isTrue(globalIbf.isEmpty(), 'GTB Global Client routes IB&F to the GTB renderer, which shows the GTB warning and needs nothing.');
        Assert.isTrue(globalGtb.contains(KEY), 'GTB Global Client routes GTB to the GTB renderer, which needs the Task.');
        Assert.isTrue(globalExtension.contains(KEY) && nbcExtension.contains(KEY), 'IB&F with Extension RCF & TL renders the GTB section, which needs the Task.');
        Assert.isTrue(localGtb.contains(KEY), 'GTB Local NBC Client routes GTB to the GTB Local renderer, which needs the Task.');
        Assert.isTrue(nbcNoRoute.isEmpty() && globalNoRoute.isEmpty() && localNoRoute.isEmpty(), 'A delegator that routes nowhere needs nothing.');
        Assert.isTrue(nbcNull.isEmpty() && globalNull.isEmpty() && localNull.isEmpty(), 'No data means no requirement.');
        Assert.areEqual(new Set<String>{ KEY }, factoryIbf, 'The factory returns each requirement once and skips names without a renderer.');
    }

    /**
     * The delegators being deployed with this change hand every tracking call (fields, child sections, callout
     * values) to the same renderer their resolveRenderer picks, so tracking and data requirements stay aligned.
     */
    @IsTest
    static void delegatorsHandTrackingToTheRoutedRenderer() {
        Opportunity ibfOpp = DMT_Test_DataFactory.generateOpportunity(new Map<Schema.SObjectField, Object>{ Opportunity.DMT_Product_Area__c => IBF });
        Opportunity gtbOpp = DMT_Test_DataFactory.generateOpportunity(new Map<Schema.SObjectField, Object>{ Opportunity.DMT_Product_Area__c => GTB });
        DMT_UTIL.createOpportunityClientRecord(ibfOpp.Id);
        DMT_UTIL.createOpportunityClientRecord(gtbOpp.Id);
        Opportunity ibfRecord = buildWrapper(ibfOpp.Id).opportunity;
        Opportunity gtbRecord = buildWrapper(gtbOpp.Id).opportunity;
        List<DMT_ViewRenderer> delegators = new List<DMT_ViewRenderer>{ new DMT_NBC_ClientRenderer(), new DMT_GTB_Global_ClientRenderer(), new DMT_GTB_Local_ClientRenderer() };
        List<DMT_ViewRenderer> routedRenderers = new List<DMT_ViewRenderer>{ new DMT_NBC_OppClientRenderer_IBF(), new DMT_NBC_OppClientRenderer_GTB(), new DMT_NBC_OppClientRenderer_GTB_Local() };
        List<Opportunity> records = new List<Opportunity>{ ibfRecord, ibfRecord, gtbRecord };

        Test.startTest();
        for (Integer i = 0; i < delegators.size(); i++) {
            DMT_FieldTrackableRenderer delegator = (DMT_FieldTrackableRenderer) delegators[i];
            DMT_FieldTrackableRenderer routed = (DMT_FieldTrackableRenderer) routedRenderers[i];
            DMT_MultiObjectFieldTrackableRenderer delegatorByObject = (DMT_MultiObjectFieldTrackableRenderer) delegators[i];
            DMT_MultiObjectFieldTrackableRenderer routedByObject = (DMT_MultiObjectFieldTrackableRenderer) routedRenderers[i];
            DMT_CalloutTrackableRenderer delegatorCallout = (DMT_CalloutTrackableRenderer) delegators[i];
            DMT_CalloutTrackableRenderer routedCallout = (DMT_CalloutTrackableRenderer) routedRenderers[i];
            Opportunity record = records[i];
            String rendererName = String.valueOf(routedRenderers[i]).substringBefore(':');

            Assert.areEqual(routed.getTrackedFields(record), delegator.getTrackedFields(record), rendererName + ' tracked fields');
            Assert.areEqual(routedByObject.getTrackedFieldsByObject(record), delegatorByObject.getTrackedFieldsByObject(record), rendererName + ' tracked fields by object');
            Assert.areEqual(routedByObject.getChildSections(record).size(), delegatorByObject.getChildSections(record).size(), rendererName + ' child sections');
            Assert.areEqual(routedCallout.getCalloutCacheKey(record), delegatorCallout.getCalloutCacheKey(record), rendererName + ' callout cache key');
            Assert.areEqual(routedCallout.fetchLiveTrackedValues(record).keySet(), delegatorCallout.fetchLiveTrackedValues(record).keySet(), rendererName + ' live tracked values');
        }
        Test.stopTest();
    }

    // CIBGLOBALD-5255 - the real entry point: DMT_ViewController.loadComponentsForView loads the Task the routed renderer
    // declares before rendering, so the NBC Client section shows the sector head result
    @IsTest
    static void loadComponentsForViewLoadsTheSectorHeadTaskBeforeRendering() {
        Opportunity opp = DMT_Test_DataFactory.generateOpportunity(new Map<Schema.SObjectField, Object>{
            Opportunity.DMT_Product_Area__c => IBF,
            Opportunity.DMT_Capital_Action__c => EXTENSION_RCF_TL
        });
        String groupDeveloperName = createClientWithSectorHead(opp.Id);
        createSectorHeadQueue(groupDeveloperName);
        createCompletedApprovalTask(opp.Id, groupDeveloperName);

        Test.startTest();
        String response = DMT_ViewController.loadComponentsForView(opp.Id, 'Opportunity', '[{"component":"NBC Client","type":"Component"}]', null, null);
        Test.stopTest();

        Map<String, Object> result = (Map<String, Object>) JSON.deserializeUntyped(response);
        String html = (String) result.get('HTML');
        Assert.isNull(result.get('error'), 'The view must render without error: ' + result.get('error'));
        Assert.isFalse(html.contains(NOT_LOADED_MESSAGE), 'loadComponentsForView must load the Task before rendering: ' + html);
        Assert.isTrue(html.contains(' - ' + SECTOR_HEAD_YES_FLAG), 'Sector Head must show the Yes flag of the completed Task: ' + html);
    }

    // CIBGLOBALD-5255 - a component that fails while declaring its data adds no requirement: the other components still
    // load theirs, and only its own section shows the error
    @IsTest
    static void aComponentFailingToDeclareItsDataDoesNotStopTheOthers() {
        Opportunity opp = DMT_Test_DataFactory.generateOpportunity(new Map<Schema.SObjectField, Object>{ Opportunity.DMT_Product_Area__c => IBF });
        String groupDeveloperName = createClientWithSectorHead(opp.Id);
        createSectorHeadQueue(groupDeveloperName);
        createCompletedApprovalTask(opp.Id, groupDeveloperName);
        DMT_Line__c line = DMT_UTIL.createLineRecord(null, new Map<Schema.SObjectField, Object>{ DMT_Line__c.Name => 'UT Line' });
        DMT_ViewController.LineDataWrapper data = buildWrapper(opp.Id);
        data.opportunity.DMT_Capital_Action__c = EXTENSION_RCF_TL;
        // Booking_Geography__c not queried: the Products delegator throws reading it
        data.line = [SELECT Id FROM DMT_Line__c WHERE Id = :line.Id WITH SYSTEM_MODE];

        Test.startTest();
        DMT_ViewController.loadDataForComponents(data, new Set<String>{ 'Products', 'NBC Client' });
        String productsHtml = new DMT_ProductsRenderer().renderHtml(data);
        String clientHtml = new DMT_NBC_ClientRenderer().renderHtml(data);
        Test.stopTest();

        Assert.isTrue(data.loadedDataRequirements.contains(KEY), 'NBC Client must still get the sector head Task.');
        Assert.isTrue(clientHtml.contains(' - ' + SECTOR_HEAD_YES_FLAG), 'NBC Client renders normally: ' + clientHtml);
        Assert.isTrue(productsHtml.startsWith('<div>Error:'), 'Products shows the error in its own section: ' + productsHtml);
    }

    /**
     * Wrapper as DMT_ViewController.loadRelatedData builds it for an Opportunity view
     * (Opportunity with related data, first client, record type).
     */
    private static DMT_ViewController.LineDataWrapper buildWrapper(Id opportunityId) {
        DMT_ViewController.LineDataWrapper data = new DMT_ViewController.LineDataWrapper();
        data.opportunity = DMT_View_Selector.getOpportunityWithRelatedData(opportunityId, 'DMT_Opportunity');
        data.recordTypeId = data.opportunity.RecordTypeId;
        if (!data.opportunity.DMT_MDE_Opportunities_Clients__r.isEmpty()) {
            data.oppClient = data.opportunity.DMT_MDE_Opportunities_Clients__r[0];
        }
        return data;
    }

    /** Sector head approver named 'Industry - Approver', as the renderers parse it, on the wrapper's client. */
    private static void setSectorHeadInMemory(DMT_ViewController.LineDataWrapper data, Id approverId) {
        data.oppClient.DMT_Sector_Head_LKP__c = approverId;
        data.oppClient.DMT_Sector_Head_LKP__r = new DMT_Approver__c(Id = approverId, Name = 'UT Industry - ' + SECTOR_HEAD_APPROVER_NAME);
    }

    /**
     * Queue of the sector head approver group open to Case and Task owners (setup DML in runAs). The
     * DMT_Approver__c flow may already have created the group: reuse it and add only the missing object types.
     */
    private static void createSectorHeadQueue(String groupDeveloperName) {
        System.runAs(new User(Id = UserInfo.getUserId())) {
            List<Group> existing = [SELECT Id FROM Group WHERE DeveloperName = :groupDeveloperName WITH SYSTEM_MODE LIMIT 1];
            Id queueId = existing.isEmpty()
                ? DMT_UTIL.createGroupRecord(new Map<Schema.SObjectField, Object>{
                    Group.Name => groupDeveloperName,
                    Group.DeveloperName => groupDeveloperName,
                    Group.Type => 'Queue'
                }).Id
                : existing[0].Id;
            Set<String> queuedTypes = new Set<String>();
            for (QueueSobject queued : [SELECT SobjectType FROM QueueSobject WHERE QueueId = :queueId WITH SYSTEM_MODE]) {
                queuedTypes.add(queued.SobjectType);
            }
            for (String sobjectType : new List<String>{ 'Case', 'Task' }) {
                if (!queuedTypes.contains(sobjectType)) {
                    DMT_UTIL.createQueueSObjectRecord(new Map<Schema.SObjectField, Object>{
                        QueueSObject.QueueId => queueId,
                        QueueSObject.SObjectType => sobjectType
                    });
                }
            }
        }
    }

    /**
     * Client of the Opportunity with a sector head approver; returns the approver's group as stored
     * (the DMT_Approver__c flow sets DMT_Group__c to 'DMT_Approvers' + DMT_External_Id__c).
     */
    private static String createClientWithSectorHead(Id opportunityId) {
        DMT_Approver__c approver = DMT_UTIL.createApproverRecord(new Map<Schema.SObjectField, Object>{
            DMT_Approver__c.Name => 'UT Industry - ' + SECTOR_HEAD_APPROVER_NAME,
            DMT_Approver__c.DMT_External_Id__c => 'UTSH' + String.valueOf(Crypto.getRandomLong()).replace('-', '')
        });
        DMT_UTIL.createOpportunityClientRecord(opportunityId, new Map<Schema.SObjectField, Object>{
            DMT_Opportunity_Client__c.DMT_Sector_Head_LKP__c => approver.Id
        });
        return [SELECT DMT_Group__c FROM DMT_Approver__c WHERE Id = :approver.Id WITH SYSTEM_MODE].DMT_Group__c;
    }

    /** Completed approval step Task (result Yes) owned by the group's queue, on an approval Case of the Opportunity. */
    private static void createCompletedApprovalTask(Id opportunityId, String groupDeveloperName) {
        Id queueId = [SELECT Id FROM Group WHERE DeveloperName = :groupDeveloperName WITH SYSTEM_MODE LIMIT 1].Id;
        Boolean previousBypass = TriggerBypass.bypassTrigger;
        TriggerBypass.setBypass();
        try {
            DMT_Task_Type__c taskType = DMT_UTIL.createTaskTypeRecord(new Map<Schema.SObjectField, Object>{
                DMT_Task_Type__c.DMT_External_Id__c => 'UT' + groupDeveloperName,
                DMT_Task_Type__c.DMT_Yes_Flag__c => SECTOR_HEAD_YES_FLAG
            });
            Case approvalCase = DMT_UTIL.createCaseRecord(new Map<Schema.SObjectField, Object>{
                Case.opportunity_id__c => opportunityId,
                Case.RecordTypeId => DMT_UtilTestClassConstants.DEFAULT_APPROVAL_CASE_RECORD_TYPE_ID
            });
            DMT_Test_DataFactory.generateTasksWithOwner(
                queueId,
                DMT_UtilTestClassConstants.DEFAULT_TASK_STEP_RECORD_TYPE_ID,
                approvalCase.Id,
                1,
                new Map<Schema.SObjectField, Object>{
                    Task.Status => 'Completed',
                    Task.DMT_Step_Result__c => 'Yes',
                    Task.DMT_Task_Type__c => taskType.Id
                }
            );
        } finally {
            TriggerBypass.bypassTrigger = previousBypass;
        }
    }
}
