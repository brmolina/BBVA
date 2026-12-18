/**
 * ================================================================================
 *                          DMT_OwnerNotificationServiceTest 
 * ================================================================================
 * author:    DMT
 * @description Tests for DMT_OwnerNotificationService:
 *              Owner subscription synchronization, "Opportunity Ready to Close" and
 *              "Opportunity Rejected by Risk" notifications. Emails are verified via the @TestVisible
 *              sentEmailsCapture of DMT_CloseWonNotificationService, and the template is injected
 *              via testTemplateOverride.
 */
@IsTest
private class DMT_OwnerNotificationServiceTest {

    private static final DMT_UtilTestClass DMT_UTIL = new DMT_UtilTestClass();
    private static final String RISK_APPROVER_ID = 'TestExternalIdDATAFACTORY1';
    private static final String BUSINESS_APPROVER_ID = 'TestExternalIdDATAFACTORY32';

    // ─── Helpers ──────────────────────────────────────────────────────────────

    // Clears static state and forces the test email template
    private static void resetEmailState() {
        DMT_CloseWonNotificationService.sentEmailsCapture.clear();
        DMT_CloseWonNotificationService.alreadyNotified.clear();
        DMT_CloseWonNotificationService.testTemplateOverride = new EmailTemplate();
    }

    // Test Opportunity with Account and Owner
    private static Opportunity createOpp() {
        Opportunity opp = DMT_Test_DataFactory.generateOpportunity();
        return [SELECT Id, AccountId, OwnerId, StageName FROM Opportunity WHERE Id = :opp.Id LIMIT 1];
    }

    // Deletes the subscriptions created when the Opportunity is inserted
    private static void clearSubscriptions(Opportunity opp) {
        delete [SELECT Id FROM DMT_NotificationSubscription__c WHERE Client__c = :opp.AccountId];
    }

    // Inserts a subscription of the given type for the Opportunity Owner
    private static void subscribeOwner(Opportunity opp, String subscriptionType) {
        DMT_UTIL.createNotificationSubscriptionRecord(new Map<Schema.SObjectField, Object>{
            DMT_NotificationSubscription__c.User__c => opp.OwnerId,
            DMT_NotificationSubscription__c.Client__c => opp.AccountId,
            DMT_NotificationSubscription__c.Type__c => subscriptionType
        });
    }

    // Inserts a global subscription (no Client) of the given type for the Owner
    private static void subscribeOwnerGlobally(Opportunity opp, String subscriptionType) {
        DMT_UTIL.createNotificationSubscriptionRecord(new Map<Schema.SObjectField, Object>{
            DMT_NotificationSubscription__c.User__c => opp.OwnerId,
            DMT_NotificationSubscription__c.Type__c => subscriptionType
        });
    }

    // Passport JSON with one approval feature and its approver
    private static String buildPassportJson(String featureId, String approverExternalId) {
        return '{"data":{"opportunityId":"OPP-TEST","features":[{"id":"' + featureId
            + '","name":"Feature test","passportSanction":"approval","tasks":[{"id":"6","name":"Approval test","approvers":[{"id":"'
            + approverExternalId + '","name":"Approver test"}]}]}]}}';
    }

    // Dispatches the payloads buffered by the async orchestrator synchronously
    private static void dispatchBufferedPayloads() {
        List<DMT_AsyncPayload> payloads = new List<DMT_AsyncPayload>(DMT_AsyncOrchestrator.payloadBuffer);
        DMT_AsyncOrchestrator.payloadBuffer.clear();
        for (DMT_AsyncPayload payload : payloads) {
            DMT_AsyncDispatcher.dispatch(payload);
        }
    }

    // Sends rejection notifications for the approval Tasks (new result 'No', previous result empty)
    private static void sendRejections(List<Task> approvalTasks) {
        List<Task> newTasks = new List<Task>();
        Map<Id, Task> oldMap = new Map<Id, Task>();
        for (Task approvalTask : approvalTasks) {
            newTasks.add(new Task(Id = approvalTask.Id, WhatId = approvalTask.WhatId, DMT_Step_Result__c = 'No'));
            oldMap.put(approvalTask.Id, new Task(Id = approvalTask.Id, WhatId = approvalTask.WhatId));
        }
        DMT_OwnerNotificationService.sendRejectedByRiskNotifications(newTasks, oldMap);
    }

    // Copy of the Opportunity with the given stage
    private static Opportunity stageOpp(Opportunity opp, String stageName) {
        return new Opportunity(Id = opp.Id, AccountId = opp.AccountId, OwnerId = opp.OwnerId, StageName = stageName);
    }

    private static Integer countSubscriptions(Opportunity opp) {
        Integer total = [SELECT COUNT() FROM DMT_NotificationSubscription__c
                         WHERE User__c = :opp.OwnerId AND Client__c = :opp.AccountId];
        return total;
    }

    private static String ownerEmail(Opportunity opp) {
        return [SELECT Email FROM User WHERE Id = :opp.OwnerId].Email;
    }

    // ─── syncOwnerSubscriptions ───────────────────────────────────────────────

    // On insert, creates one subscription per type and does not duplicate them on repeated executions
    @IsTest
    static void testSyncOwnerSubscriptions_createsOncePerType() {
        resetEmailState();
        Opportunity opp = createOpp();
        clearSubscriptions(opp);

        Test.startTest();
        DMT_OwnerNotificationService.syncOwnerSubscriptions(new List<Opportunity>{ opp }, null);
        DMT_OwnerNotificationService.syncOwnerSubscriptions(new List<Opportunity>{ opp }, null);
        Test.stopTest();

        Integer total = [SELECT COUNT() FROM DMT_NotificationSubscription__c
                         WHERE User__c = :opp.OwnerId AND Client__c = :opp.AccountId];
        Assert.areEqual(2, total, 'Debe existir una suscripción por cada tipo (Ready to close y Rejected by Risk)');
    }

    // ─── sendReadyToCloseOppNotifications ─────────────────────────────────────
    @IsTest
    static void testReadyToClose_sendsToSubscribedOwner() {
        resetEmailState();
        Opportunity opp = createOpp();
        clearSubscriptions(opp);
        subscribeOwner(opp, 'Opp_Ready_To_Close');

        Opportunity newOpp = new Opportunity(Id = opp.Id, AccountId = opp.AccountId, OwnerId = opp.OwnerId, StageName = DMT_Constants.READYTOCLOSE);
        Opportunity oldOpp = new Opportunity(Id = opp.Id, AccountId = opp.AccountId, OwnerId = opp.OwnerId, StageName = 'Approval');
        String ownerEmail = [SELECT Email FROM User WHERE Id = :opp.OwnerId].Email;

        Test.startTest();
        DMT_OwnerNotificationService.sendReadyToCloseOppNotifications(
            new List<Opportunity>{ newOpp }, new Map<Id, Opportunity>{ opp.Id => oldOpp }
        );
        dispatchBufferedPayloads();
        Test.stopTest();

        Assert.areEqual(1, DMT_CloseWonNotificationService.sentEmailsCapture.size(),
            'Debe enviarse un único email al Owner suscrito');
        Assert.areEqual(ownerEmail,
            DMT_CloseWonNotificationService.sentEmailsCapture[0].getToAddresses()[0]);
        Assert.areEqual(1, DMT_CloseWonNotificationService.sentEmailsCapture[0].getFileAttachments().size(),
            'El email debe incluir el PDF adjunto');
    }

    // Without an Owner subscription (opt-out), no email is sent
    @IsTest
    static void testReadyToClose_optOutSendsNothing() {
        resetEmailState();
        Opportunity opp = createOpp();
        clearSubscriptions(opp);

        Opportunity newOpp = new Opportunity(Id = opp.Id, AccountId = opp.AccountId, OwnerId = opp.OwnerId, StageName = DMT_Constants.READYTOCLOSE);
        Opportunity oldOpp = new Opportunity(Id = opp.Id, AccountId = opp.AccountId, OwnerId = opp.OwnerId, StageName = 'Approval');

        Test.startTest();
        DMT_OwnerNotificationService.sendReadyToCloseOppNotifications(
            new List<Opportunity>{ newOpp }, new Map<Id, Opportunity>{ opp.Id => oldOpp }
        );
        dispatchBufferedPayloads();
        Test.stopTest();

        Assert.areEqual(0, DMT_CloseWonNotificationService.sentEmailsCapture.size(),
            'Sin suscripción del Owner no debe enviarse email');
    }

    // A stage other than Ready to Close does not send an email
    @IsTest
    static void testReadyToClose_otherStageSendsNothing() {
        resetEmailState();
        Opportunity opp = createOpp();
        clearSubscriptions(opp);
        subscribeOwner(opp, 'Opp_Ready_To_Close');

        Opportunity newOpp = new Opportunity(Id = opp.Id, AccountId = opp.AccountId, OwnerId = opp.OwnerId, StageName = 'Approval');
        Opportunity oldOpp = new Opportunity(Id = opp.Id, AccountId = opp.AccountId, OwnerId = opp.OwnerId, StageName = 'Proposal');

        Test.startTest();
        DMT_OwnerNotificationService.sendReadyToCloseOppNotifications(
            new List<Opportunity>{ newOpp }, new Map<Id, Opportunity>{ opp.Id => oldOpp }
        );
        Test.stopTest();

        Assert.areEqual(0, DMT_CloseWonNotificationService.sentEmailsCapture.size(),
            'Solo debe enviarse al pasar a Ready to close');
    }

    // ─── sendRejectedByRiskNotifications ──────────────────────────────────────

    // Risk approver rejection sends an email to the Opportunity Owner
    @IsTest
    static void testRejectedByRisk_sendsToSubscribedOwner() {
        resetEmailState();
        DMT_Test_DataFactory.generateApproverRisk();
        Opportunity opp = createOpp();
        clearSubscriptions(opp);
        subscribeOwner(opp, 'Opp_Rejected_By_Risk');

        Task approvalTask = DMT_Test_DataFactory.generateOppApprovalTask(opp.Id, '77', buildPassportJson('77', RISK_APPROVER_ID));
        String ownerEmail = [SELECT Email FROM User WHERE Id = :opp.OwnerId].Email;

        Test.startTest();
        DMT_OwnerNotificationService.sendRejectedByRiskNotifications(
            new List<Task>{ new Task(Id = approvalTask.Id, WhatId = approvalTask.WhatId, DMT_Step_Result__c = 'No') },
            new Map<Id, Task>{ approvalTask.Id => new Task(Id = approvalTask.Id, WhatId = approvalTask.WhatId) }
        );
        Test.stopTest();

        Assert.areEqual(1, DMT_CloseWonNotificationService.sentEmailsCapture.size(),
            'Debe enviarse un email al Owner suscrito por rechazo de Risk');
        Assert.areEqual(ownerEmail,
            DMT_CloseWonNotificationService.sentEmailsCapture[0].getToAddresses()[0]);
    }

    // Business approver rejection does not send an email
    @IsTest
    static void testRejectedByRisk_businessApproverSendsNothing() {
        resetEmailState();
        DMT_Test_DataFactory.generateApproverBussines();
        Opportunity opp = createOpp();
        clearSubscriptions(opp);
        subscribeOwner(opp, 'Opp_Rejected_By_Risk');

        Task approvalTask = DMT_Test_DataFactory.generateOppApprovalTask(opp.Id, '78', buildPassportJson('78', BUSINESS_APPROVER_ID));

        Test.startTest();
        DMT_OwnerNotificationService.sendRejectedByRiskNotifications(
            new List<Task>{ new Task(Id = approvalTask.Id, WhatId = approvalTask.WhatId, DMT_Step_Result__c = 'No') },
            new Map<Id, Task>{ approvalTask.Id => new Task(Id = approvalTask.Id, WhatId = approvalTask.WhatId) }
        );
        Test.stopTest();

        Assert.areEqual(0, DMT_CloseWonNotificationService.sentEmailsCapture.size(),
            'Un rechazo de approver Business no debe notificarse como Rejected by Risk');
    }

    // A Task whose result is not 'No' does not send an email
    @IsTest
    static void testRejectedByRisk_resultNotNoSendsNothing() {
        resetEmailState();
        DMT_Test_DataFactory.generateApproverRisk();
        Opportunity opp = createOpp();
        clearSubscriptions(opp);
        subscribeOwner(opp, 'Opp_Rejected_By_Risk');

        Task approvalTask = DMT_Test_DataFactory.generateOppApprovalTask(opp.Id, '79', buildPassportJson('79', RISK_APPROVER_ID));

        Test.startTest();
        DMT_OwnerNotificationService.sendRejectedByRiskNotifications(
            new List<Task>{ new Task(Id = approvalTask.Id, WhatId = approvalTask.WhatId, DMT_Step_Result__c = 'Yes') },
            new Map<Id, Task>{ approvalTask.Id => new Task(Id = approvalTask.Id, WhatId = approvalTask.WhatId) }
        );
        Test.stopTest();

        Assert.areEqual(0, DMT_CloseWonNotificationService.sentEmailsCapture.size(),
            'Solo un resultado "No" debe disparar Rejected by Risk');
    }

    // Unchanged or incomplete Opportunities do not create subscriptions
    @IsTest
    static void testSyncOwnerSubscriptions_unchangedOrIncompleteSkipped() {
        resetEmailState();
        Opportunity opp = createOpp();
        clearSubscriptions(opp);
        Opportunity unchanged = stageOpp(opp, 'Approval');
        Opportunity withoutAccount = new Opportunity(Id = opp.Id, OwnerId = opp.OwnerId, StageName = 'Approval');

        Test.startTest();
        DMT_OwnerNotificationService.syncOwnerSubscriptions(null, null);
        DMT_OwnerNotificationService.syncOwnerSubscriptions(new List<Opportunity>(), null);
        DMT_OwnerNotificationService.syncOwnerSubscriptions(
            new List<Opportunity>{ unchanged }, new Map<Id, Opportunity>{ opp.Id => opp }
        );
        DMT_OwnerNotificationService.syncOwnerSubscriptions(new List<Opportunity>{ withoutAccount }, null);
        Test.stopTest();

        Assert.areEqual(0, countSubscriptions(opp),
            'Sin cambios de Owner/Account o sin Account no deben crearse suscripciones');
    }

    // Changing the Account creates the missing subscription types and keeps the existing ones
    @IsTest
    static void testSyncOwnerSubscriptions_accountChangeCreatesMissingOnly() {
        resetEmailState();
        Opportunity opp = createOpp();
        clearSubscriptions(opp);
        subscribeOwner(opp, 'Opp_Ready_To_Close');
        Account previousAccount = DMT_UTIL.createAccount();
        Opportunity previous = new Opportunity(Id = opp.Id, OwnerId = opp.OwnerId, AccountId = previousAccount.Id);

        Test.startTest();
        DMT_OwnerNotificationService.syncOwnerSubscriptions(
            new List<Opportunity>{ opp }, new Map<Id, Opportunity>{ opp.Id => previous }
        );
        Test.stopTest();

        Assert.areEqual(2, countSubscriptions(opp),
            'Debe completarse el tipo que falta sin duplicar el existente');
    }

    // A repeated transition to Ready to close for the same Opportunity notifies only once
    @IsTest
    static void testReadyToClose_duplicateTransitionNotifiesOnce() {
        resetEmailState();
        Opportunity opp = createOpp();
        clearSubscriptions(opp);
        subscribeOwner(opp, 'Opp_Ready_To_Close');
        Opportunity newOpp = stageOpp(opp, DMT_Constants.READYTOCLOSE);
        Map<Id, Opportunity> oldMap = new Map<Id, Opportunity>{ opp.Id => stageOpp(opp, 'Approval') };

        Test.startTest();
        DMT_OwnerNotificationService.sendReadyToCloseOppNotifications(new List<Opportunity>{ newOpp }, oldMap);
        DMT_OwnerNotificationService.sendReadyToCloseOppNotifications(new List<Opportunity>{ newOpp }, oldMap);
        Integer buffered = DMT_AsyncOrchestrator.payloadBuffer.size();
        dispatchBufferedPayloads();
        Test.stopTest();

        Assert.areEqual(1, buffered, 'El mismo Opportunity no debe encolarse dos veces');
        Assert.areEqual(1, DMT_CloseWonNotificationService.sentEmailsCapture.size(),
            'Debe enviarse un único email');
    }

    // An Opportunity inserted directly in Ready to close (no previous value) is enqueued
    @IsTest
    static void testReadyToClose_insertWithReadyStageEnqueues() {
        resetEmailState();
        Opportunity opp = createOpp();
        Opportunity newOpp = stageOpp(opp, DMT_Constants.READYTOCLOSE);

        Test.startTest();
        DMT_OwnerNotificationService.sendReadyToCloseOppNotifications(
            new List<Opportunity>{ newOpp }, new Map<Id, Opportunity>()
        );
        Integer buffered = DMT_AsyncOrchestrator.payloadBuffer.size();
        dispatchBufferedPayloads();
        Test.stopTest();

        Assert.areEqual(1, buffered, 'Un alta directa en Ready to close debe encolarse');
    }

    // Null, empty or Account-less input does not enqueue anything
    @IsTest
    static void testReadyToClose_incompleteInputSendsNothing() {
        resetEmailState();
        Opportunity opp = createOpp();
        Opportunity withoutAccount = new Opportunity(Id = opp.Id, OwnerId = opp.OwnerId, StageName = DMT_Constants.READYTOCLOSE);

        Test.startTest();
        DMT_OwnerNotificationService.sendReadyToCloseOppNotifications(null, null);
        DMT_OwnerNotificationService.sendReadyToCloseOppNotifications(new List<Opportunity>(), null);
        DMT_OwnerNotificationService.sendReadyToCloseOppNotifications(
            new List<Opportunity>{ withoutAccount }, new Map<Id, Opportunity>{ opp.Id => stageOpp(opp, 'Approval') }
        );
        Integer buffered = DMT_AsyncOrchestrator.payloadBuffer.size();
        Test.stopTest();

        Assert.areEqual(0, buffered, 'No debe encolarse ninguna notificación');
    }

    // A global subscription (no Client) notifies the Owner for any Account
    @IsTest
    static void testReadyToClose_globalSubscriptionSendsEmail() {
        resetEmailState();
        Opportunity opp = createOpp();
        clearSubscriptions(opp);
        subscribeOwnerGlobally(opp, 'Opp_Ready_To_Close');

        Test.startTest();
        DMT_OwnerNotificationService.sendReadyToCloseOppNotifications(
            new List<Opportunity>{ stageOpp(opp, DMT_Constants.READYTOCLOSE) },
            new Map<Id, Opportunity>{ opp.Id => stageOpp(opp, 'Approval') }
        );
        dispatchBufferedPayloads();
        Test.stopTest();

        Assert.areEqual(1, DMT_CloseWonNotificationService.sentEmailsCapture.size(),
            'La suscripción global debe notificar al Owner');
    }

    // The HTML of a record is obtained from the version snapshot service
    @IsTest
    static void testGetRecordHtml_returnsHtmlFromSnapshot() {
        Opportunity opp = createOpp();

        Test.startTest();
        String html = DMT_OwnerNotificationService.getRecordHtml(opp.Id, 'Opportunity');
        Test.stopTest();

        Assert.areEqual('Mocked HTML Content', html, 'Debe devolverse el HTML del snapshot');
    }

    // Rendering sends the Ready to Close email with PDF to the subscribed Owner
    @IsTest
    static void testRenderReadyToClosePdf_sendsPdfToSubscribedOwner() {
        resetEmailState();
        Opportunity opp = createOpp();
        clearSubscriptions(opp);
        subscribeOwner(opp, 'Opp_Ready_To_Close');

        Test.startTest();
        DMT_OwnerNotificationService.renderReadyToClosePdf(
            new DMT_GetHtmlForSendEmailNotifPayload(opp.Id, 'Opportunity')
        );
        Test.stopTest();

        Assert.areEqual(1, DMT_CloseWonNotificationService.sentEmailsCapture.size(),
            'Debe enviarse un único email con PDF');
        Assert.areEqual(ownerEmail(opp),
            DMT_CloseWonNotificationService.sentEmailsCapture[0].getToAddresses()[0]);
    }

    // Rendering a record that does not exist sends nothing
    @IsTest
    static void testRenderReadyToClosePdf_missingRecordSendsNothing() {
        resetEmailState();

        Test.startTest();
        DMT_OwnerNotificationService.renderReadyToClosePdf(
            new DMT_GetHtmlForSendEmailNotifPayload(null, 'Opportunity')
        );
        Test.stopTest();

        Assert.areEqual(0, DMT_CloseWonNotificationService.sentEmailsCapture.size(),
            'Sin Opportunity no debe enviarse email');
    }

    // Null, non-Task or already rejected Tasks do not send Rejected by Risk emails
    @IsTest
    static void testRejectedByRisk_nullOrAlreadyRejectedSendsNothing() {
        resetEmailState();
        DMT_Test_DataFactory.generateApproverRisk();
        Opportunity opp = createOpp();
        clearSubscriptions(opp);
        subscribeOwner(opp, 'Opp_Rejected_By_Risk');
        Task approvalTask = DMT_Test_DataFactory.generateOppApprovalTask(
            opp.Id, '80', buildPassportJson('80', RISK_APPROVER_ID)
        );

        Test.startTest();
        DMT_OwnerNotificationService.sendRejectedByRiskNotifications(null, null);
        DMT_OwnerNotificationService.sendRejectedByRiskNotifications(new List<Task>(), new Map<Id, Task>());
        DMT_OwnerNotificationService.sendRejectedByRiskNotifications(
            new List<Task>{ new Task(Id = approvalTask.Id, WhatId = approvalTask.WhatId, DMT_Step_Result__c = 'No') },
            new Map<Id, Task>{ approvalTask.Id => new Task(Id = approvalTask.Id, WhatId = approvalTask.WhatId, DMT_Step_Result__c = 'No') }
        );
        Test.stopTest();

        Assert.areEqual(0, DMT_CloseWonNotificationService.sentEmailsCapture.size(),
            'Un Task ya rechazado o sin cambio de resultado no debe notificarse');
    }

    // Passports without approvers for the feature, or with a blank passport, send nothing
    @IsTest
    static void testRejectedByRisk_passportWithoutApproverSendsNothing() {
        resetEmailState();
        DMT_Test_DataFactory.generateApproverRisk();
        Opportunity opp = createOpp();
        clearSubscriptions(opp);
        subscribeOwner(opp, 'Opp_Rejected_By_Risk');
        String passportJson = '{"data":{"opportunityId":"OPP-TEST","features":['
            + '{"id":"85","name":"Feature without tasks","tasks":[]},'
            + '{"id":"86","name":"Feature without approvers","tasks":[{"id":"6","name":"Approval test","approvers":[]}]}'
            + ']}}';
        List<Task> tasks = new List<Task>{
            DMT_Test_DataFactory.generateOppApprovalTask(opp.Id, '85', passportJson),
            DMT_Test_DataFactory.generateOppApprovalTask(opp.Id, '86', passportJson),
            DMT_Test_DataFactory.generateOppApprovalTask(opp.Id, '87', passportJson)
        };

        Test.startTest();
        sendRejections(tasks);
        Test.stopTest();

        Assert.areEqual(0, DMT_CloseWonNotificationService.sentEmailsCapture.size(),
            'Sin approver de Risk para la feature no debe notificarse');
    }

    // A blank passport sends nothing
    @IsTest
    static void testRejectedByRisk_blankPassportSendsNothing() {
        resetEmailState();
        DMT_Test_DataFactory.generateApproverRisk();
        Opportunity opp = createOpp();
        clearSubscriptions(opp);
        subscribeOwner(opp, 'Opp_Rejected_By_Risk');
        Task approvalTask = DMT_Test_DataFactory.generateOppApprovalTask(opp.Id, '88', '');

        Test.startTest();
        sendRejections(new List<Task>{ approvalTask });
        Test.stopTest();

        Assert.areEqual(0, DMT_CloseWonNotificationService.sentEmailsCapture.size(),
            'Un passport vacío no debe notificarse');
    }

    // Several rejections on the same Opportunity notify the Owner only once
    @IsTest
    static void testRejectedByRisk_sameOpportunityNotifiesOnce() {
        resetEmailState();
        DMT_Test_DataFactory.generateApproverRisk();
        Opportunity opp = createOpp();
        clearSubscriptions(opp);
        subscribeOwner(opp, 'Opp_Rejected_By_Risk');
        String passportJson = buildPassportJson('90', RISK_APPROVER_ID);
        Task first = DMT_Test_DataFactory.generateOppApprovalTask(opp.Id, '90', passportJson);
        Task second = DMT_Test_DataFactory.generateOppApprovalTask(opp.Id, '90', passportJson);

        Test.startTest();
        sendRejections(new List<Task>{ first, second });
        Test.stopTest();

        Assert.areEqual(1, DMT_CloseWonNotificationService.sentEmailsCapture.size(),
            'Debe enviarse un único email por Opportunity');
    }

    // Only the Opportunity whose Owner is subscribed receives the Rejected by Risk email
    @IsTest
    static void testRejectedByRisk_onlySubscribedOpportunityNotified() {
        resetEmailState();
        DMT_Test_DataFactory.generateApproverRisk();
        Opportunity subscribedOpp = createOpp();
        clearSubscriptions(subscribedOpp);
        subscribeOwner(subscribedOpp, 'Opp_Rejected_By_Risk');
        Opportunity optedOutOpp = createOpp();
        clearSubscriptions(optedOutOpp);
        Task subscribedTask = DMT_Test_DataFactory.generateOppApprovalTask(
            subscribedOpp.Id, '91', buildPassportJson('91', RISK_APPROVER_ID)
        );
        Task optedOutTask = DMT_Test_DataFactory.generateOppApprovalTask(
            optedOutOpp.Id, '91', buildPassportJson('91', RISK_APPROVER_ID)
        );

        Test.startTest();
        sendRejections(new List<Task>{ subscribedTask, optedOutTask });
        Test.stopTest();

        Assert.areEqual(1, DMT_CloseWonNotificationService.sentEmailsCapture.size(),
            'Solo el Owner suscrito debe recibir el email');
        Assert.areEqual(ownerEmail(subscribedOpp),
            DMT_CloseWonNotificationService.sentEmailsCapture[0].getToAddresses()[0]);
    }
}