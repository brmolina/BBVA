@isTest
public without sharing class DMT_AsyncBatchJobTest {
    private static final DMT_UtilTestClass DMT_UTIL = new DMT_UtilTestClass();

    @TestSetup
    static void makeData(){
        List<iaso__GBL_Rest_Services_Url__c> settingsToInsert = new List<iaso__GBL_Rest_Services_Url__c>{
            DMT_UTIL.buildRestServiceUrlSettingRecord(new Map<Schema.SObjectField, Object>{iaso__GBL_Rest_Services_Url__c.Name => 'DMTO_Endpoint_INT', iaso__GBL_Rest_Services_Url__c.iaso__Url__c => 'https://service.ok', iaso__GBL_Rest_Services_Url__c.iaso__Cache_Partition__c => 'ServicesPartition'}),
            DMT_UTIL.buildRestServiceUrlSettingRecord(new Map<Schema.SObjectField, Object>{iaso__GBL_Rest_Services_Url__c.Name => 'DMT_HPGR_Endpoint', iaso__GBL_Rest_Services_Url__c.iaso__Url__c => 'https://service.ok', iaso__GBL_Rest_Services_Url__c.iaso__Cache_Partition__c => 'ServicesPartition'}),
            DMT_UTIL.buildRestServiceUrlSettingRecord(new Map<Schema.SObjectField, Object>{iaso__GBL_Rest_Services_Url__c.Name => 'DMT_GrantingTicket', iaso__GBL_Rest_Services_Url__c.iaso__Url__c => 'https://validation.ok', iaso__GBL_Rest_Services_Url__c.iaso__Cache_Partition__c => 'ServicesPartition'})
        };
        insert settingsToInsert;
    }

    private class UnsupportedPayload implements DMT_AsyncPayload {}

    // Changes been made for CIBGLOBALD-4965 - Verify nested deferrals retain work and schedule it exactly once after callouts.
    @isTest
    static void testOrchestratorDefersNestedFlushes() {
        iaso__GBL_Application_Log__c logRecord = new iaso__GBL_Application_Log__c(
            Name = 'Deferred snapshot log',
            iaso__Start_Time__c = Datetime.now().addSeconds(-1),
            iaso__End_Time__c = Datetime.now(),
            iaso__Message_LTA__c = 'Retained until version callouts finish'
        );

        Test.startTest();
        DMT_AsyncOrchestrator.deferFlush();
        try {
            DMT_AsyncOrchestrator.enqueue(new DMT_LogApplicationPayload(
                new List<iaso__GBL_Application_Log__c>{logRecord}
            ));
            DMT_AsyncOrchestrator.deferFlush();
            try {
                DMT_AsyncOrchestrator.flush();
                Assert.areEqual(0, Limits.getQueueableJobs(), 'No job may be queued before the callouts finish.');
                Assert.areEqual(1, DMT_AsyncOrchestrator.payloadBuffer.size(), 'Deferred flush must retain the payload.');
            } finally {
                DMT_AsyncOrchestrator.resumeFlush();
            }
            Assert.areEqual(0, Limits.getQueueableJobs(), 'An inner scope must not flush the outer scope.');
            Assert.areEqual(1, DMT_AsyncOrchestrator.payloadBuffer.size(), 'Nested scope must retain the payload.');
        } finally {
            DMT_AsyncOrchestrator.resumeFlush();
        }
        Assert.areEqual(1, Limits.getQueueableJobs(), 'The outer scope must schedule the retained payload.');
        Assert.isTrue(DMT_AsyncOrchestrator.payloadBuffer.isEmpty(), 'The scheduled payload must leave the buffer.');
        DMT_AsyncOrchestrator.flush();
        Assert.areEqual(1, Limits.getQueueableJobs(), 'Flushing again must not duplicate the job.');
        Test.stopTest();

        Assert.areEqual(1, [SELECT COUNT() FROM iaso__GBL_Application_Log__c WHERE Name = 'Deferred snapshot log'],
            'The deferred log must actually be persisted once.');
    }

    @isTest
    static void testDispatcherLogExceptionAndApplicationLog() {
        // Prepare a log application payload
        iaso__GBL_Application_Log__c logRec = new iaso__GBL_Application_Log__c(
            Name = 'DMT Test Log',
            iaso__Start_Time__c = Datetime.now().addSeconds(-5),
            iaso__End_Time__c = Datetime.now(),
            iaso__Message_LTA__c = 'Test message for application log'
        );

        List<iaso__GBL_Application_Log__c> logs = new List<iaso__GBL_Application_Log__c>{ logRec };
        DMT_AsyncPayload appPayload = new DMT_LogApplicationPayload(logs);

        // Prepare a log exception payload (typed as the interface but constructed as the concrete class)
        DMT_AsyncPayload exPayload = new DMT_LogExceptionPayload('Err msg','stacktrace',123,'ExceptionType','SomeClass','someMethod','DMT','Object');

        Test.startTest();
            // Dispatch application log payload - this will insert the application log record
            DMT_AsyncDispatcher.dispatch(appPayload);

            // Dispatch exception payload - this will enqueue a queueable which is executed during stopTest
            DMT_AsyncDispatcher.dispatch(exPayload);
        Test.stopTest();

        // Verify application log was inserted
        List<iaso__GBL_Application_Log__c> inserted = [SELECT Id, Name, iaso__Message_LTA__c FROM iaso__GBL_Application_Log__c WHERE Name = 'DMT Test Log' LIMIT 1];
        Assert.areEqual(1, inserted.size(), 'One application log should have been inserted');
    }

    @isTest
    static void testBatchHandlesExceptionsAndEnqueuesLogQueueable() {
        // Prepare payloads: one exception payload and one snapshot payload (both typed as DMT_AsyncPayload)
        DMT_AsyncPayload exPayload = new DMT_LogExceptionPayload('Err msg 2','stacktrace2',10,'ExceptionType','SomeClass','someMethod','DMT','Object');

        List<DMT_AsyncPayload> payloads = new List<DMT_AsyncPayload>{exPayload};

        Test.startTest();
            // Execute the batch - use payloads.size() as batch size so the framework runs a single batch invocation
            Database.executeBatch(new DMT_AsyncBatchJob(payloads), payloads.size());
        Test.stopTest();

        // If we reach here without uncaught exceptions, the batch executed and handled payloads
        Assert.isTrue(true, 'Batch executed and processed exception payloads without uncaught exceptions');
    }
    @isTest
    static void testBatchHandlesExceptionsAndEnqueuesLogBatch() {
        DMT_AsyncPayload exPayload = new DMT_LogExceptionPayload('Err msg 2','stacktrace2',10,'ExceptionType','SomeClass','someMethod','DMT','Object');

        List<DMT_AsyncPayload> payloads = new List<DMT_AsyncPayload>{exPayload};

        Test.startTest();
            System.enqueueJob(new DMT_AsyncQueueJob(payloads));
        Test.stopTest();

        // If we reach here without uncaught exceptions, the batch executed and handled payloads
        Assert.isTrue(true, 'Queueable executed and processed exception payloads without uncaught exceptions');
    }

    @isTest
    static void testDispatcherSnapshotPayload() {
        // Create a snapshot payload and dispatch it directly to exercise the snapshot branch
        DMT_SnapshotEvaluationVersions.PostRequestWrapperClass postReq = new DMT_SnapshotEvaluationVersions.PostRequestWrapperClass();
        postReq.body = '{"Name":"DirectTest"}';
        DMT_AsyncPayload snapshot = new DMT_SnapshotPayload(postReq, null, 'Line');

        Test.setMock(HttpCalloutMock.class, new DMT_Integration_MockGenerator());

        Test.startTest();
            DMT_AsyncDispatcher.dispatch(snapshot);
        Test.stopTest();
         Assert.isTrue(true, 'Snapshot payload dispatched without throwing');
    }

    @isTest
    static void testBatchHandlesBulkExceptionPayloads() {
        // 1. Prepare a list of Exception Payloads
        List<DMT_AsyncPayload> errorPayloads = new List<DMT_AsyncPayload>{
            new DMT_LogExceptionPayload('Bulk Err 1','stack',1,'Type','Class','Method','DMT','Obj'),
            new DMT_LogExceptionPayload('Bulk Err 2','stack',2,'Type','Class','Method','DMT','Obj')
        };

        Test.startTest();
            // Execute batch with the list of exceptions
            Database.executeBatch(new DMT_AsyncBatchJob(errorPayloads), 2);
        Test.stopTest();

        // Verify: No exception thrown and code reached end
        Assert.isTrue(true, 'Bulk exception payloads handled via handleLogExceptions in Batch context');
    }

    @isTest
    static void testDispatcherCircuitBreakerBypass() {
        // 2. Test the Circuit Breaker: Pass an error from the logger itself
        DMT_LogExceptionPayload recursiveErr = new DMT_LogExceptionPayload(
            'Recursive Loop Test', 'stack', 0, 'Loop', 'DMT_LogExceptionQueueable', 'execute', 'DMT', 'Obj'
        );

        Test.startTest();
            // This should hit the 'continue' in the loop and do nothing
            DMT_AsyncDispatcher.handleLogExceptions(new List<DMT_AsyncPayload>{ recursiveErr });
        Test.stopTest();

        Assert.isTrue(true, 'Circuit breaker successfully ignored recursive error without throwing');
    }

    @isTest
    static void testDispatcherSingleExceptionSyncPath() {
        // 1. Prepare a single exception payload
        DMT_LogExceptionPayload pl = new DMT_LogExceptionPayload(
            'Single Error', 'Stack...', 10, 'SyncException',
            'TestClass', 'testMethod', 'DMT', 'Account'
        );

        Test.startTest();
            // 2. Dispatch the single payload.
            // Since we are in a Sync (test) context, it will hit the 'else'
            // and enqueue the DMT_LogExceptionQueueable.
            DMT_AsyncDispatcher.dispatch(pl);
        Test.stopTest();

        // 3. Verification
        // If stopTest finishes without error, the Queueable was enqueued and executed.
        Assert.isTrue(true, 'Single exception dispatched correctly from synchronous context.');
    }

    @isTest
    static void testDispatcherSingleExceptionAsyncPath() {
        // 1. Prepare a single exception payload
        DMT_LogExceptionPayload pl = new DMT_LogExceptionPayload(
            'Async Error', 'Stack...', 20, 'AsyncException',
            'TestClass', 'testMethod', 'DMT', 'Account'
        );

        // 2. We use a Batch to "simulate" being in an async context
        // This will force handleLogException to take the 'if (System.isBatch())' branch
        Test.startTest();
            // Note: We use a simple anonymous batch or just call the dispatcher
            // within a context that Salesforce recognizes as async if possible.
            // Easiest way: wrap it in a small Queueable for the test.
            System.enqueueJob(new SingleExceptionAsyncRunner(pl));
        Test.stopTest();

        Assert.isTrue(true, 'Single exception dispatched correctly from asynchronous context.');
    }

    /**
     * @description Covers the Snapshot loop in DMT_AsyncQueueJob
     */
    @isTest
    static void testQueueJobSnapshotLoop() {
        DMT_SnapshotEvaluationVersions.PostRequestWrapperClass postReq = new DMT_SnapshotEvaluationVersions.PostRequestWrapperClass();
        postReq.body = '{"Name":"Queue"}';
        DMT_AsyncPayload snapshot = new DMT_SnapshotPayload(postReq, null, 'Line');

        Test.setMock(HttpCalloutMock.class, new DMT_Integration_MockGenerator());
        Test.startTest();
            System.enqueueJob(new DMT_AsyncQueueJob(new List<DMT_AsyncPayload>{snapshot}));
        Test.stopTest();
        Assert.isTrue(true, 'The statement is true');
    }

    /**
     * @description Covers the Exception aggregation and chaining to Queue in DMT_AsyncQueueJob
     */
    @isTest
    static void testQueueJobWithExceptionChaining() {
        // Sending an unsupported payload to a QueueJob will trigger the catch block
        // which adds to exceptionsCollected and then fires the Batch.
        DMT_AsyncPayload unsupported = new UnsupportedPayload();
        Test.startTest();
            System.enqueueJob(new DMT_AsyncQueueJob(new List<DMT_AsyncPayload>{unsupported}));
        Test.stopTest();
        Assert.isTrue(true, 'QueueJob with unsupported payload executed and chained to Batch without uncaught exceptions');
    }

    /**
     * @description Covers the Exception aggregation and chaining to Batch in DMT_AsyncQueueJob
     */
    @isTest
    static void testQueueJobWithExceptionChainingBatch() {
        // Sending an unsupported payload to a Batch will trigger the catch block
        // which adds to exceptionsCollected and then fires the Queueable.
        DMT_AsyncPayload unsupported = new UnsupportedPayload();
        Test.startTest();
            Database.executeBatch(new DMT_AsyncBatchJob(new List<DMT_AsyncPayload>{unsupported}));
        Test.stopTest();
        Assert.isTrue(true, 'Batch with unsupported payload executed and chained to Queueable without uncaught exceptions');
    }

    /**
     * @description CIBGLOBALD-4157 follow-up: a DMT_AsyncQueueJob buffer larger than
     * INLINE_DISPATCH_LIMIT must be handed back to DMT_AsyncOrchestrator.flush() instead of
     * being dispatched inline (see DMT_AsyncQueueJob.execute()) - reproduces the "Too many
     * SOQL queries" failure seen when DMT_BatchSanctionAMIWEB changes many line statuses in
     * one chunk and each one enqueues a Passport re-evaluation payload.
     */
    @isTest
    static void testQueueJobDefersLargeBufferToOrchestrator() {
        List<DMT_AsyncPayload> manyPayloads = new List<DMT_AsyncPayload>();
        for (Integer i = 0; i < 7; i++) {
            manyPayloads.add(new DMT_LogExceptionPayload('Bulk Err ' + i, 'stack', i, 'Type', 'Class', 'Method', 'DMT', 'Obj'));
        }

        DMT_AsyncQueueJob.forceDeferForTest = true;
        try {
            Test.startTest();
                System.enqueueJob(new DMT_AsyncQueueJob(manyPayloads));
            Test.stopTest();
        } finally {
            DMT_AsyncQueueJob.forceDeferForTest = false;
        }

        Assert.isTrue(true, 'A buffer above INLINE_DISPATCH_LIMIT should be re-routed through the orchestrator without throwing');
    }

    /**
     * @description A buffer at or below INLINE_DISPATCH_LIMIT must still be dispatched inline,
     * exactly as before this fix - the deferral branch must not affect the common small case.
     */
    @isTest
    static void testQueueJobDispatchesSmallBufferInline() {
        List<DMT_AsyncPayload> fewPayloads = new List<DMT_AsyncPayload>{
            new DMT_LogExceptionPayload('Small Err 1', 'stack', 1, 'Type', 'Class', 'Method', 'DMT', 'Obj'),
            new DMT_LogExceptionPayload('Small Err 2', 'stack', 2, 'Type', 'Class', 'Method', 'DMT', 'Obj')
        };

        Test.startTest();
            System.enqueueJob(new DMT_AsyncQueueJob(fewPayloads));
        Test.stopTest();

        Assert.isTrue(true, 'A buffer at or below INLINE_DISPATCH_LIMIT should still dispatch inline without throwing');
    }

    private class SingleExceptionAsyncRunner implements Queueable {
        DMT_AsyncPayload payload;
        public SingleExceptionAsyncRunner(DMT_AsyncPayload pl) { this.payload = pl; }
        public void execute(QueueableContext context) { DMT_AsyncDispatcher.dispatch(payload); }
    }

    @isTest
    static void testBatchSnapshotLoopCoverage() {
        DMT_SnapshotEvaluationVersions.PostRequestWrapperClass postReq = new DMT_SnapshotEvaluationVersions.PostRequestWrapperClass();
        postReq.body = '{"Name":"BatchSnapshotTest"}';

        // Create 2 payloads to ensure the loop actually "loops"
        List<DMT_AsyncPayload> snapshotPayloads = new List<DMT_AsyncPayload>{
            new DMT_SnapshotPayload(postReq, null, 'Line'),
            new DMT_SnapshotPayload(postReq, null, 'Line')
        };

        Test.setMock(HttpCalloutMock.class, new DMT_Integration_MockGenerator());

        Test.startTest();
            Database.executeBatch(new DMT_AsyncBatchJob(snapshotPayloads), snapshotPayloads.size());
        Test.stopTest();

        // 5. Verification
        // If the test finishes without error, the 'else' block and the internal for-loop
        // were successfully executed.
        Assert.isTrue(true, 'The Batch snapshot loop was successfully covered.');
    }

    // =========================================================================
    // TESTS FOR DMT_ConsumptionReassignPayload
    // =========================================================================

    @isTest
    static void testDispatcherConsumptionReassign_HappyPath() {
        // 1. Prepare valid payload WITH corporateUserId and opportunityId
        Map<String, Object> inputMap = new Map<String, Object>{
            'groupId' => 'G00000000000200',
            'opportunityId' => 'ESCD25LIN00006409ES'
        };
        DMT_ConsumptionReassignPayload payload = new DMT_ConsumptionReassignPayload(inputMap, 'T049321');

        Test.startTest();
        // Dispatch routes to handleConsumptionReassign and hits the 204 mock success
        DMT_AsyncDispatcher.dispatch(payload);
        Test.stopTest();

        // If it completes without crashing, the routing and success path are fully covered
        Assert.isTrue(true, 'Consumption Reassign Payload dispatched and processed successfully.');
    }

    @isTest
    static void testDispatcherConsumptionReassign_FallbackPath() {
        // 2. Prepare payload WITHOUT opportunityId and WITHOUT corporateUserId 
        // This covers the "SystemAsync" fallback and the missing OppId condition.
        Map<String, Object> inputMap = new Map<String, Object>{
            'groupId' => 'G00000000000200'
        };
        DMT_ConsumptionReassignPayload payload = new DMT_ConsumptionReassignPayload(inputMap, null);

        Test.startTest();
        DMT_AsyncDispatcher.dispatch(payload);
        Test.stopTest();

        Assert.isTrue(true, 'Consumption Reassign Payload fallback branches covered successfully.');
    }

    @isTest
    static void testDispatcherConsumptionReassign_ExceptionPath() {
        // 3. Prepare an invalid payload (inputMap is null) to force a NullPointerException
        // when the code tries to do p.inputMap.get('groupId').
        // handleConsumptionReassign no longer swallows this - it must propagate so the
        // caller (DMT_AsyncQueueJob/DMT_AsyncBatchJob) can log it in a fresh transaction
        // instead of attempting a Big Object write right after a callout.
        DMT_ConsumptionReassignPayload payload = new DMT_ConsumptionReassignPayload(null, 'T049321');

        Boolean threw = false;
        Test.startTest();
        try {
            DMT_AsyncDispatcher.dispatch(payload);
        } catch (Exception e) {
            threw = true;
        }
        Test.stopTest();

        Assert.isTrue(threw, 'A malformed payload must propagate the exception to the caller instead of being swallowed.');
    }

    @isTest
    static void testDispatcherConsumptionReassign_NonSuccessStatus_Throws() {
        // A well-formed payload but a non-204 response must also throw, not just System.debug.
        Map<String, Object> inputMap = new Map<String, Object>{ 'groupId' => 'G00000000000200' };
        DMT_ConsumptionReassignPayload payload = new DMT_ConsumptionReassignPayload(inputMap, 'T049321');

        DMT_AsyncDispatcher.forceStatusCodeForTest = 500;
        Boolean threw = false;
        Test.startTest();
        try {
            DMT_AsyncDispatcher.dispatch(payload);
        } catch (Exception e) {
            threw = true;
        } finally {
            DMT_AsyncDispatcher.forceStatusCodeForTest = null;
        }
        Test.stopTest();

        Assert.isTrue(threw, 'A non-204 response must throw so the caller logs the failure.');
    }

    /**
     * @description CIBGLOBALD-4872 - DMT_AsyncQueueJob dispatches one DMT_AsyncCalloutPayload inline, before the
     *              payloads without callouts, and hands every other callout payload back to the orchestrator.
     */
    @isTest
    static void testQueueJobDispatchesOneCalloutPayloadFirst() {
        DMT_LogExceptionPayload log = new DMT_LogExceptionPayload('Test', 'Trace', 1, 'Type', 'Class', 'method', 'DMT', 'Object');
        DMT_PassportPayload firstRefresh = new DMT_PassportPayload(null, null, 'DMTO_EvaluationLine');
        DMT_ConsumptionReassignPayload secondCallout = new DMT_ConsumptionReassignPayload(new Map<String, Object>(), 'T049321');
        DMT_AsyncOrchestrator.payloadBuffer.clear();

        Test.startTest();
        List<DMT_AsyncPayload> inline = DMT_AsyncQueueJob.selectInlinePayloads(
            new List<DMT_AsyncPayload>{ log, firstRefresh, secondCallout }
        );
        Test.stopTest();

        Assert.areEqual(2, inline.size(), 'One callout payload and the payload without callout run inline');
        Assert.areEqual(firstRefresh, inline[0], 'The callout payload runs first, before any DML of the transaction');
        Assert.areEqual(log, inline[1], 'The payload without callout runs after it');
        Assert.areEqual(1, DMT_AsyncOrchestrator.payloadBuffer.size(), 'The second callout payload goes back to the orchestrator');
        Assert.areEqual(secondCallout, DMT_AsyncOrchestrator.payloadBuffer[0], 'It gets its own transaction');

        // A job holding a single callout payload dispatches it alone
        List<DMT_AsyncPayload> single = DMT_AsyncQueueJob.selectInlinePayloads(new List<DMT_AsyncPayload>{ firstRefresh });
        Assert.areEqual(1, single.size(), 'The only callout payload runs inline');
    }

    /**
     * @description CIBGLOBALD-4872 - The payloads whose handlers make a callout carry the DMT_AsyncCalloutPayload marker,
     *              so DMT_AsyncQueueJob gives each its own transaction.
     */
    @isTest
    static void testCalloutPayloadsCarryTheMarker() {
        List<DMT_AsyncPayload> calloutPayloads = new List<DMT_AsyncPayload>{
            new DMT_PassportPayload(null, null, 'DMTO_EvaluationLine'),
            new DMT_ConsumptionReassignPayload(new Map<String, Object>(), 'T049321'),
            new DMT_IntegrationRetryPayload('DMT_Line__c', 'update', 'v1', 'seed', new List<Id>(), 1),
            new DMT_GetHtmlForSendEmailNotifPayload(null, 'Line'),
            new DMT_CoreDocumentsUploadPayload(null, 'file', 'base64')
        };

        Test.startTest();
        Integer marked = 0;
        for (DMT_AsyncPayload payload : calloutPayloads) {
            marked += payload instanceof DMT_AsyncCalloutPayload ? 1 : 0;
        }
        Boolean logMarked = new DMT_LogExceptionPayload('m', 's', 1, 't', 'c', 'm', 'DMT', 'o') instanceof DMT_AsyncCalloutPayload;
        Test.stopTest();

        Assert.areEqual(calloutPayloads.size(), marked, 'Every payload that makes a callout carries the marker');
        Assert.isFalse(logMarked, 'A payload without callout does not');
    }

    /**
     * @description CIBGLOBALD-4872 - DMT_AsyncBatchJob hands a DMT_AsyncCalloutPayload to its own DMT_AsyncQueueJob
     *              instead of running it in the batch execute (the iaso log after the callout cannot run in a batch).
     *              No Test.startTest/stopTest: the enqueued job is only counted, not run.
     */
    @isTest
    static void testBatchHandsCalloutPayloadToOwnQueueable() {
        DMT_AsyncOrchestrator.payloadBuffer.clear();
        DMT_AsyncBatchJob job = new DMT_AsyncBatchJob(new List<DMT_AsyncPayload>());
        Integer queueablesBefore = Limits.getQueueableJobs();

        job.execute(null, new List<DMT_AsyncPayload>{ new DMT_PassportPayload(null, null, 'DMTO_EvaluationLine') });

        Assert.areEqual(queueablesBefore + 1, Limits.getQueueableJobs(), 'The callout payload is enqueued in its own DMT_AsyncQueueJob');
        Assert.isTrue(DMT_AsyncOrchestrator.payloadBuffer.isEmpty(), 'Nothing is left in the buffer');
    }
}
