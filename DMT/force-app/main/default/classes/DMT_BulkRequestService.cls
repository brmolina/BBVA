/**
 * @description CIBGLOBALD-4872 - Bulk Request: sends Draft Treasury Settlement and Other Products Lines to Approval from
 *              Deal Management (Request in the Multi-actions of dmtLinesManagementContent, Save and Request in
 *              dmt_modify_modal) and starts their first approval Case.
 *              Chain per run:
 *              1. startRequest: checks each record, creates one DMT_Bulk_Request_Item__c per record, enqueues
 *                 DMT_BulkRequestChunkJob.
 *              2. processChunk (one chunk of CHUNK_SIZE records per Queueable): Draft -> Proposal -> Approval in one
 *                 transaction (validation rule Go_through_each_step). The Line trigger queues its Passport refreshes
 *                 in DMT_AsyncOrchestrator; the run keeps the Approval-step refresh of each record, stamps it with
 *                 the run Id and drops the Proposal-step one (both would evaluate the record in Approval). A line the
 *                 trigger does not refresh (missing data for the Passport) fails and stays in Draft.
 *              3. afterPassportRefresh: called by DMT_Passport_Handler.handlePassportIntegration in the same
 *                 transaction as the refresh, so the Case always starts after the Passport is saved. Starts the
 *                 first approval feature (DMT_Case_Steps_Controller.getApprovalFeaturesInRequestOrder +
 *                 DMT_Passport_Handler.startCaseInternal), or restores the original status on failure.
 *              4. checkCompletion: when every item is finished, sends the report email to the user who started
 *                 the run. Items are deleted 24 hours later by the flow DMT_Bulk_Request_Item_Cleanup.
 *              Context-agnostic by record Id: only DMT_Line__c is supported today; Opportunity Ids get a Failed item
 *              (not available yet).
 *              Queries: DMT_BulkRequest_Selector.
 *              without sharing: system process; the user's edit access is checked in startRequest by the Lines tab
 *              rule (DMT_LinesBulkActionController.getEditableLineIds).
 */
public without sharing class DMT_BulkRequestService {

    // Records per chunk transaction (measured in DEV: 50 Lines ~30 SOQL, ~2 s CPU for both status changes)
    public static final Integer CHUNK_SIZE = 50;
    // Maximum records per run; null = no limit (chunks run one after the other)
    public static final Integer MAX_RECORDS = null;
    // Rounds a chunk retries after dropping the records that failed
    public static final Integer MAX_ROUNDS = 3;
    // A run with no activity for this many hours finishes its pending items as Timeout
    public static final Integer TIMEOUT_HOURS = 2;
    // Minutes before the first completion check once every chunk has been processed; each later check waits one
    // minute more (2, 3, 4...), up to WATCHDOG_MAX_DELAY_MINUTES (DMT_BulkRequestChunkJob.watchdogDelayMinutes)
    public static final Integer WATCHDOG_FIRST_DELAY_MINUTES = 2;
    public static final Integer WATCHDOG_MAX_DELAY_MINUTES = 10;

    public static final String STATUS_PENDING = 'Pending';
    public static final String STATUS_DONE = 'Done';
    public static final String STATUS_FAILED = 'Failed';

    public static final String STEP_START = 'Start';
    public static final String STEP_PROPOSAL = 'Proposal';
    public static final String STEP_APPROVAL = 'Approval';
    public static final String STEP_PASSPORT = 'Passport';
    public static final String STEP_CASE = 'Case';
    public static final String STEP_ASYNC = 'Async';
    public static final String STEP_TIMEOUT = 'Timeout';

    // Record types that can be requested (Treasury Settlement and Other Products Lines)
    private static final Set<String> LINE_RECORD_TYPES = new Set<String>{ 'TreasurySettlement', 'OtherProducts' };
    private static final String MESSAGE_OPPORTUNITY_NOT_AVAILABLE = 'Bulk Request is not available for Opportunities yet.';
    private static final String MESSAGE_NOT_REFRESHED = 'The Passport cannot be evaluated: the line is missing the '
        + 'data it needs (amount, last level or risk terms).';
    private static final String SENDER_DISPLAY_NAME = 'Global Desktop Notification';
    private static final String WORKFLOW_MANDATORY = 'workflowMandatory';
    private static final String VALIDATION_RED = 'RED';
    private static final String AUTO_WORKFLOW_YES = 'Y';
    // Requested manually only: the manual Request makes an extra callout after the Case (DMT_Create_PAWIF)
    private static final String FEATURE_NEEDS_MANUAL_REQUEST = 'Portfolio Alignment Simulation';

    // ---------------------------------------------------------------------------------------------------------
    // 1. Start
    // ---------------------------------------------------------------------------------------------------------

    /**
     * @description CIBGLOBALD-4872 - Starts a run for the selected records. A record that cannot be requested
     *              gets a Failed item with the reason, so the report lists it.
     * @param recordIds Selected records (DMT_Line__c; Opportunity not implemented yet).
     * @return The run Id.
     */
    public static String startRequest(List<Id> recordIds) {
        // Selection order kept, duplicates and nulls dropped
        List<Id> requested = new List<Id>();
        Set<Id> seen = new Set<Id>{ null };
        for (Id recordId : recordIds == null ? new List<Id>() : recordIds) {
            if (seen.add(recordId)) {
                requested.add(recordId);
            }
        }
        if (requested.isEmpty()) {
            throw new BulkRequestException('Select at least one line.');
        }
        if (MAX_RECORDS != null && requested.size() > MAX_RECORDS) {
            throw new BulkRequestException('Select at most ' + MAX_RECORDS + ' lines.');
        }

        String runId = UUID.randomUUID().toString();
        Map<Id, DMT_Line__c> lineById = new Map<Id, DMT_Line__c>(
            DMT_BulkRequest_Selector.getLinesByIds(new Set<Id>(requested))
        );
        Map<Id, String> reasonByRecord = getRejectionReasons(requested, lineById);

        List<DMT_Bulk_Request_Item__c> items = new List<DMT_Bulk_Request_Item__c>();
        List<Id> toProcess = new List<Id>();
        for (Id recordId : requested) {
            String reason = reasonByRecord.get(recordId);
            items.add(new DMT_Bulk_Request_Item__c(
                DMT_Run_Id__c = runId,
                DMT_Record_Id__c = recordId,
                DMT_Original_Status__c = lineById.get(recordId)?.Status__c,
                DMT_Step__c = STEP_START,
                DMT_Status__c = reason == null ? STATUS_PENDING : STATUS_FAILED,
                DMT_Error__c = reason
            ));
            if (reason == null) {
                toProcess.add(recordId);
            }
        }
        insert as system items;

        if (!toProcess.isEmpty()) {
            System.enqueueJob(new DMT_BulkRequestChunkJob(runId, toProcess));
        } else {
            checkCompletion(runId);
            DMT_AsyncOrchestrator.flush();
        }
        return runId;
    }

    /**
     * @description CIBGLOBALD-4872 - Reason why each record cannot be requested (no entry = it can): Treasury
     *              Settlement or Other Products Line in Draft, editable by the user, not in a Pending item of another
     *              run. Opportunity: not implemented yet.
     * @param lineById The requested Lines (DMT_BulkRequest_Selector.getLinesByIds).
     */
    private static Map<Id, String> getRejectionReasons(List<Id> recordIds, Map<Id, DMT_Line__c> lineById) {
        Map<Id, String> reasonByRecord = new Map<Id, String>();
        Set<Id> editableIds = getEditableIds(lineById.values());
        Set<String> busyIds = new Set<String>();
        for (DMT_Bulk_Request_Item__c item : DMT_BulkRequest_Selector.getPendingItemsByRecordIds(toStrings(recordIds))) {
            busyIds.add(item.DMT_Record_Id__c);
        }

        Integer opportunityCount = 0;
        for (Id recordId : recordIds) {
            DMT_Line__c line = lineById.get(recordId);
            if (recordId.getSObjectType() == Opportunity.SObjectType) {
                opportunityCount++;
                reasonByRecord.put(recordId, MESSAGE_OPPORTUNITY_NOT_AVAILABLE);
            } else if (line == null) {
                reasonByRecord.put(recordId, 'Only Lines can be requested.');
            } else if (!LINE_RECORD_TYPES.contains(line.RecordType.DeveloperName) || line.Status__c != DMT_Constants.DRAFT) {
                reasonByRecord.put(recordId, 'Only Treasury and Other Products Lines in Draft can be requested (status: '
                    + line.Status__c + ').');
            } else if (!editableIds.contains(recordId)) {
                reasonByRecord.put(recordId, 'You do not have edit access to this line.');
            } else if (busyIds.contains(String.valueOf(recordId))) {
                reasonByRecord.put(recordId, 'The line is already being requested in another run.');
            }
        }
        if (opportunityCount > 0) {
            System.debug(LoggingLevel.INFO, 'DMT_BulkRequestService: bulk Request not implemented for Opportunity ('
                + opportunityCount + ' records rejected).');
        }
        return reasonByRecord;
    }

    /**
     * @description CIBGLOBALD-4872 - Lines the running user can edit, by the rule of the Deal Management Lines tab
     *              (DMT_LinesBulkActionController.getEditableLineIds, also used to select lines and by Modify and
     *              Renew and Modify): DMT_Line_God custom permission or System Administrator, else owner or team
     *              member with Edit access.
     */
    private static Set<Id> getEditableIds(List<DMT_Line__c> lines) {
        Map<String, Id> idByLineCode = new Map<String, Id>();
        for (DMT_Line__c line : lines) {
            if (line.Line_Id__c != null) {
                idByLineCode.put(line.Line_Id__c, line.Id);
            }
        }
        Set<Id> editableIds = new Set<Id>();
        if (idByLineCode.isEmpty()) {
            return editableIds;
        }
        for (String lineCode : DMT_LinesBulkActionController.getEditableLineIds(new List<String>(idByLineCode.keySet()))) {
            editableIds.add(idByLineCode.get(lineCode));
        }
        return editableIds;
    }

    // ---------------------------------------------------------------------------------------------------------
    // 2. Chunk: status changes and Passport refresh stamping
    // ---------------------------------------------------------------------------------------------------------

    /**
     * @description CIBGLOBALD-4872 - Moves one chunk Draft -> Proposal -> Approval in one transaction. Called by
     *              DMT_BulkRequestChunkJob between DMT_AsyncOrchestrator.deferFlush and resumeFlush, so the
     *              payloads the Line trigger queues stay in the buffer until the job ends.
     *              A record that fails a status change is dropped and the chunk is redone without it (savepoint +
     *              buffer trimmed to its size before the round), at most MAX_ROUNDS times.
     * @return true when every record of a chunk of several failed in the same round: the failure is not
     *         attributable to one record (e.g. an uncaught exception in a trigger), the job retries them one by one.
     */
    public static Boolean processChunk(String runId, List<Id> recordIds) {
        Map<Id, DMT_Bulk_Request_Item__c> itemByRecord = getPendingItems(runId, recordIds);
        List<DMT_Line__c> working = new List<DMT_Line__c>();
        Map<Id, String> stepByFailed = new Map<Id, String>();
        Map<Id, String> errorByFailed = new Map<Id, String>();

        for (DMT_Line__c line : DMT_BulkRequest_Selector.getLinesByIds(itemByRecord.keySet())) {
            DMT_Bulk_Request_Item__c item = itemByRecord.get(line.Id);
            if (line.Status__c == item.DMT_Original_Status__c) {
                working.add(line);
            } else {
                stepByFailed.put(line.Id, STEP_START);
                errorByFailed.put(line.Id, 'The status changed to ' + line.Status__c + ' before the request was processed.');
            }
        }

        List<DMT_AsyncPayload> buffer = DMT_AsyncOrchestrator.payloadBuffer;
        Integer bufferStart = buffer.size();
        Boolean committed = false;
        for (Integer round = 0; round < MAX_ROUNDS && !working.isEmpty() && !committed; round++) {
            Savepoint sp = Database.setSavepoint();

            Map<Id, String> errors = updateStatus(working, DMT_Constants.PROPOSAL);
            String failedStep = STEP_PROPOSAL;
            Integer afterProposal = buffer.size();
            if (errors.isEmpty()) {
                errors = updateStatus(working, DMT_Constants.APPROVAL);
                failedStep = STEP_APPROVAL;
            }

            if (errors.isEmpty()) {
                // A line the Line trigger did not refresh (DMT_Line_Helper.updatePassport_LineStatusChanged: e.g. an
                // Other Products Line without amount, last level or risk terms) leaves the round, like a failed row
                Set<Id> notRefreshed = getLinesWithoutRefresh(working, afterProposal);
                if (notRefreshed.isEmpty()) {
                    stampPassportRefreshes(runId, working, bufferStart, afterProposal);
                    committed = true;
                    continue;
                }
                Database.rollback(sp);
                trimBuffer(bufferStart);
                List<DMT_Line__c> stillWorking = new List<DMT_Line__c>();
                for (DMT_Line__c line : working) {
                    if (notRefreshed.contains(line.Id)) {
                        stepByFailed.put(line.Id, STEP_PASSPORT);
                        errorByFailed.put(line.Id, MESSAGE_NOT_REFRESHED);
                    } else {
                        stillWorking.add(line);
                    }
                }
                working = stillWorking;
            } else {
                Database.rollback(sp);
                trimBuffer(bufferStart);
                if (errors.size() == working.size() && working.size() > 1) {
                    return true;
                }
                List<DMT_Line__c> stillWorking = new List<DMT_Line__c>();
                for (DMT_Line__c line : working) {
                    if (errors.containsKey(line.Id)) {
                        stepByFailed.put(line.Id, failedStep);
                        errorByFailed.put(line.Id, errors.get(line.Id));
                    } else {
                        stillWorking.add(line);
                    }
                }
                working = stillWorking;
            }
        }
        if (!committed) {
            for (DMT_Line__c line : working) {
                stepByFailed.put(line.Id, STEP_APPROVAL);
                errorByFailed.put(line.Id, 'Not sent to Approval: other lines of the same group kept failing.');
            }
            working.clear();
        }

        List<DMT_Bulk_Request_Item__c> toUpdate = new List<DMT_Bulk_Request_Item__c>();
        for (DMT_Line__c line : working) {
            DMT_Bulk_Request_Item__c item = itemByRecord.get(line.Id);
            item.DMT_Step__c = STEP_APPROVAL;
            toUpdate.add(item);
        }
        for (Id recordId : stepByFailed.keySet()) {
            DMT_Bulk_Request_Item__c item = itemByRecord.get(recordId);
            item.DMT_Step__c = stepByFailed.get(recordId);
            item.DMT_Status__c = STATUS_FAILED;
            item.DMT_Error__c = readableError(errorByFailed.get(recordId));
            toUpdate.add(item);
        }
        update as system toUpdate;
        return false;
    }

    /**
     * @description CIBGLOBALD-4872 - Partial save of a status change; returns the first error per failed record.
     */
    private static Map<Id, String> updateStatus(List<DMT_Line__c> lines, String status) {
        List<DMT_Line__c> toUpdate = new List<DMT_Line__c>();
        for (DMT_Line__c line : lines) {
            toUpdate.add(new DMT_Line__c(Id = line.Id, Status__c = status));
        }
        Map<Id, String> errorByRecord = new Map<Id, String>();
        List<Database.SaveResult> results = Database.update(toUpdate, false, AccessLevel.SYSTEM_MODE);
        for (Integer i = 0; i < results.size(); i++) {
            if (!results[i].isSuccess()) {
                errorByRecord.put(toUpdate[i].Id, results[i].getErrors()[0].getMessage());
            }
        }
        return errorByRecord;
    }

    /**
     * @description CIBGLOBALD-4872 - Lines with no Passport refresh queued by the Line trigger for the Approval step
     *              (buffer from the given position on).
     */
    @TestVisible
    private static Set<Id> getLinesWithoutRefresh(List<DMT_Line__c> lines, Integer afterProposal) {
        Set<Id> withoutRefresh = new Map<Id, DMT_Line__c>(lines).keySet().clone();
        List<DMT_AsyncPayload> buffer = DMT_AsyncOrchestrator.payloadBuffer;
        for (Integer i = afterProposal; i < buffer.size(); i++) {
            if (buffer[i] instanceof DMT_PassportPayload) {
                withoutRefresh.remove(((DMT_PassportPayload) buffer[i]).recordId);
            }
        }
        return withoutRefresh;
    }

    /**
     * @description CIBGLOBALD-4872 - In the payloads the Line trigger queued for this chunk: drops the Passport
     *              refreshes of the Proposal step and stamps the ones of the Approval step with the run Id (one per
     *              line). Other payloads are kept as they are.
     */
    @TestVisible
    private static void stampPassportRefreshes(String runId, List<DMT_Line__c> lines, Integer bufferStart, Integer afterProposal) {
        Map<Id, DMT_Line__c> lineById = new Map<Id, DMT_Line__c>(lines);
        List<DMT_AsyncPayload> buffer = DMT_AsyncOrchestrator.payloadBuffer;
        List<DMT_AsyncPayload> kept = new List<DMT_AsyncPayload>();
        Set<Id> refreshed = new Set<Id>();

        for (Integer i = 0; i < buffer.size(); i++) {
            DMT_AsyncPayload payload = buffer[i];
            Boolean ourRefresh = i >= bufferStart && payload instanceof DMT_PassportPayload
                && lineById.containsKey(((DMT_PassportPayload) payload).recordId);
            if (ourRefresh && i < afterProposal) {
                continue;
            }
            if (ourRefresh) {
                DMT_PassportPayload refresh = (DMT_PassportPayload) payload;
                if (refreshed.contains(refresh.recordId)) {
                    continue;
                }
                refresh.bulkRequestRunId = runId;
                refreshed.add(refresh.recordId);
            }
            kept.add(payload);
        }
        buffer.clear();
        buffer.addAll(kept);
    }

    /**
     * @description CIBGLOBALD-4872 - Removes from the orchestrator buffer what was queued after the given size
     *              (payloads of a rolled-back round; a savepoint does not undo static variables).
     */
    public static void trimBuffer(Integer size) {
        List<DMT_AsyncPayload> buffer = DMT_AsyncOrchestrator.payloadBuffer;
        while (buffer.size() > size) {
            buffer.remove(buffer.size() - 1);
        }
    }

    /**
     * @description CIBGLOBALD-4872 - The chunk's status changes could not be dispatched (DMT_AsyncOrchestrator
     *              flush failed, e.g. flex queue full): the job rolled them back; its items end as Failed.
     */
    public static void failChunk(String runId, List<Id> recordIds, Exception e) {
        logException(e, 'failChunk');
        List<DMT_Bulk_Request_Item__c> items = getPendingItems(runId, recordIds).values();
        for (DMT_Bulk_Request_Item__c item : items) {
            item.DMT_Step__c = STEP_ASYNC;
            item.DMT_Status__c = STATUS_FAILED;
            item.DMT_Error__c = readableError('The Passport refresh could not be queued: ' + e.getMessage());
        }
        update as system items;
    }

    // ---------------------------------------------------------------------------------------------------------
    // 3. After the Passport refresh: first approval Case
    // ---------------------------------------------------------------------------------------------------------

    /**
     * @description CIBGLOBALD-4872 - Called by DMT_Passport_Handler.handlePassportIntegration, in the refresh
     *              transaction, for a refresh stamped with a run Id (success path and catch block). Starts the first
     *              approval feature or restores the record's original status. Inside deferFlush / resumeFlush: a
     *              batch execute may enqueue one Queueable, so everything queued here is flushed once. Never throws.
     */
    public static void afterPassportRefresh(Id recordId, String runId, Boolean refreshOk, String message) {
        DMT_AsyncOrchestrator.deferFlush();
        try {
            List<DMT_Bulk_Request_Item__c> items = getPendingItems(runId, new List<Id>{ recordId }).values();
            if (items.isEmpty()) {
                return;
            }
            DMT_Bulk_Request_Item__c item = items[0];
            if (refreshOk) {
                requestFirstFeature(item);
            } else {
                failAndRestore(item, STEP_PASSPORT, 'The Passport could not be refreshed'
                    + (String.isBlank(message) ? '.' : ': ' + message));
            }
            update as system item;
            checkCompletion(runId);
        } catch (Exception e) {
            logException(e, 'afterPassportRefresh');
        } finally {
            DMT_AsyncOrchestrator.resumeFlush();
        }
    }

    /**
     * @description CIBGLOBALD-4872 - Reason of a failed Passport refresh for the report and the progress modal: the
     *              evaluation service's own messages (serviceResponse set by DMT_Passport_Helper.callPassportService,
     *              {"messages":[{"message": ...}]}), else the generic message of the refresh.
     * @param outMap Output map of the refresh (DMT_Passport_Handler.handlePassportIntegration).
     */
    public static String refreshFailureMessage(Map<String, Object> outMap) {
        String fallback = outMap == null ? null : (String) outMap.get('message');
        Object body = outMap == null ? null : outMap.get('serviceResponse');
        if (body == null) {
            return fallback;
        }
        try {
            List<String> texts = new List<String>();
            Map<String, Object> parsed = (Map<String, Object>) JSON.deserializeUntyped(String.valueOf(body));
            for (Object entry : (List<Object>) parsed.get('messages')) {
                Object text = ((Map<String, Object>) entry).get('message');
                if (text != null) {
                    texts.add(String.valueOf(text));
                }
            }
            return texts.isEmpty() ? fallback : String.join(texts, '; ');
        } catch (Exception e) {
            // Not the expected JSON: the generic message is reported
            return fallback;
        }
    }

    /**
     * @description CIBGLOBALD-4872 - Same rule as the manual Request on the Passport (dmt_passport,
     *              dmt_feature_with_workflow): the first approval feature not finished, Business before Risk by
     *              orderNumber; it must have a valid workflow (no RED workflowMandatory validation, feature rules of
     *              DMT_Rules_Feature). A feature that already has a Case, or that the auto-workflow starts
     *              (autoWorkflowRequest = 'Y'), is not started again: the item ends Done.
     */
    private static void requestFirstFeature(DMT_Bulk_Request_Item__c item) {
        Id recordId = Id.valueOf(item.DMT_Record_Id__c);
        List<Passport__c> passports = DMT_Case_Steps_Selector.getPassportsByLineIds(new Set<Id>{ recordId });
        if (passports.isEmpty() || String.isBlank(passports[0].DMT_Passport_Save__c)) {
            failAndRestore(item, STEP_PASSPORT, 'The line has no saved Passport.');
            return;
        }
        DMT_PassportLineWrapper wrapper = DMT_PassportLineWrapper.parseLinePassport(passports[0].DMT_Passport_Save__c);
        List<DMT_Case_Steps_Controller.DMT_CaseFeatureWrapper> features =
            DMT_Case_Steps_Controller.getApprovalFeaturesInRequestOrder(wrapper);

        // Latest approval Case per feature (the selector orders by CreatedDate DESC)
        Map<String, Case> latestCaseByFeature = new Map<String, Case>();
        for (Case approvalCase : DMT_Case_Steps_Selector.getApprovalCasesByLineIds(new Set<Id>{ recordId })) {
            if (!latestCaseByFeature.containsKey(approvalCase.DMT_Feature_Id__c)) {
                latestCaseByFeature.put(approvalCase.DMT_Feature_Id__c, approvalCase);
            }
        }

        DMT_Case_Steps_Controller.DMT_CaseFeatureWrapper candidate;
        for (DMT_Case_Steps_Controller.DMT_CaseFeatureWrapper feature : features) {
            Case latest = latestCaseByFeature.get(feature.featureId);
            if (latest == null || latest.Status != DMT_Constants.FINISHED) {
                candidate = feature;
                break;
            }
        }
        if (features.isEmpty()) {
            failAndRestore(item, STEP_CASE, 'No request could be created: the Passport returned no approval feature with '
                + 'a workflow for this line. Review the line and its client data and refresh the Passport.');
            return;
        }
        if (candidate == null) {
            failAndRestore(item, STEP_CASE, 'No request could be created: every approval feature of this line is '
                + 'already finished.');
            return;
        }
        if (latestCaseByFeature.containsKey(candidate.featureId)) {
            markDone(item, 'Approval already requested: ' + candidate.featureName + '.');
            return;
        }
        if (candidate.autoWorkflowRequest == AUTO_WORKFLOW_YES) {
            markDone(item, 'Approval requested automatically: ' + candidate.featureName + '.');
            return;
        }
        String workflowError = getWorkflowError(recordId, wrapper, candidate.featureId);
        if (workflowError != null) {
            failAndRestore(item, STEP_CASE, candidate.featureName + ' cannot be requested: ' + workflowError);
            return;
        }
        if (candidate.featureName == FEATURE_NEEDS_MANUAL_REQUEST) {
            failAndRestore(item, STEP_CASE, candidate.featureName + ' must be requested from the line page.');
            return;
        }

        List<Map<String, Object>> nextTasks = new List<Map<String, Object>>(candidate.taskList);
        if (!nextTasks.isEmpty()) {
            nextTasks.remove(0);
        }
        Savepoint sp = Database.setSavepoint();
        Map<String, Object> result = DMT_Passport_Handler.startCaseInternal(candidate.externalLineid,
            candidate.approverId, candidate.taskId, nextTasks, candidate.featureId, candidate.featureName, '',
            candidate.passportSanction, true);
        if (result.get('success') == true) {
            markDone(item, 'Approval requested: ' + candidate.featureName + '.');
        } else {
            Database.rollback(sp);
            failAndRestore(item, STEP_CASE, candidate.featureName + ' could not be requested: ' + result.get('message'));
        }
    }

    /**
     * @description CIBGLOBALD-4872 - Why the feature's workflow cannot be requested, or null when it can: a RED
     *              workflowMandatory validation in the Passport, or an invalid workflow in the feature rules
     *              (DMT_Rules_Feature.getAllsValidate, the check the Passport component runs before showing Request).
     */
    private static String getWorkflowError(Id recordId, DMT_PassportLineWrapper wrapper, String featureId) {
        for (DMT_PassportLineWrapper.Feature feature : wrapper.data.features) {
            if (feature.id != featureId || feature.validations == null) {
                continue;
            }
            for (DMT_PassportLineWrapper.Validation validation : feature.validations) {
                if (validation.state == VALIDATION_RED && validation.name != null
                    && validation.name.contains(WORKFLOW_MANDATORY)) {
                    return validation.message;
                }
            }
        }
        Map<String, Object> resultByFeature = (Map<String, Object>) JSON.deserializeUntyped(
            DMT_Rules_Feature.getAllsValidate(String.valueOf(recordId), null, new List<String>{ featureId })
        );
        Map<String, Object> featureResult = (Map<String, Object>) resultByFeature.get(featureId);
        Map<String, Object> workflow = featureResult == null ? null : (Map<String, Object>) featureResult.get('workflow');
        if (workflow != null && workflow.get('isValid') == false) {
            return String.valueOf(workflow.get('message'));
        }
        return null;
    }

    private static void markDone(DMT_Bulk_Request_Item__c item, String message) {
        item.DMT_Step__c = STEP_CASE;
        item.DMT_Status__c = STATUS_DONE;
        item.DMT_Error__c = message;
    }

    private static void failAndRestore(DMT_Bulk_Request_Item__c item, String step, String message) {
        item.DMT_Step__c = step;
        item.DMT_Status__c = STATUS_FAILED;
        item.DMT_Error__c = readableError(message);
        restoreOriginalStatus(new List<DMT_Bulk_Request_Item__c>{ item });
    }

    /**
     * @description CIBGLOBALD-4872 - Failure reason as stored on the item (progress modal and report email): the text
     *              before an HTML page that a service or the gateway returned instead of a message (e.g. the
     *              hierarchy-positions 403 page), so the page source never reaches the user.
     * @param message Failure reason, possibly ending with the HTML body of a service response.
     */
    @TestVisible
    private static String readableError(String message) {
        if (message == null) {
            return null;
        }
        Integer htmlStart = message.toLowerCase().indexOf('<!doctype');
        if (htmlStart < 0) {
            htmlStart = message.toLowerCase().indexOf('<html');
        }
        if (htmlStart < 0) {
            return message;
        }
        return message.left(htmlStart).trim().removeEnd(':').trim() + ' (the service answered with an error page).';
    }

    /**
     * @description CIBGLOBALD-4872 - Puts each record back to the status it had when the run started, when the run
     *              moved it. Draft goes through DMT_DraftStatusService.moveToDraft (bypasses NotBackFromApproval
     *              with Allowed__c, as the approvers' return to Draft does).
     */
    private static void restoreOriginalStatus(List<DMT_Bulk_Request_Item__c> items) {
        Map<Id, String> originalById = new Map<Id, String>();
        for (DMT_Bulk_Request_Item__c item : items) {
            originalById.put(Id.valueOf(item.DMT_Record_Id__c), item.DMT_Original_Status__c);
        }
        List<Id> toDraft = new List<Id>();
        for (DMT_Line__c line : DMT_BulkRequest_Selector.getLinesByIds(originalById.keySet())) {
            String original = originalById.get(line.Id);
            if (line.Status__c != original && original == DMT_Constants.DRAFT) {
                toDraft.add(line.Id);
            }
        }
        if (!toDraft.isEmpty()) {
            DMT_DraftStatusService.moveToDraft(toDraft, null);
        }
    }

    // ---------------------------------------------------------------------------------------------------------
    // 4. Completion, timeout and report email
    // ---------------------------------------------------------------------------------------------------------

    /**
     * @description CIBGLOBALD-4872 - Finishes the run when no item is Pending: sends the report email once (items
     *              locked FOR UPDATE, DMT_Summary_Sent__c set on every item). Pending items of a run with no
     *              activity for TIMEOUT_HOURS end as Timeout and their records are restored.
     * @return true when the run is finished.
     */
    public static Boolean checkCompletion(String runId) {
        Integer pendingCount = 0;
        Datetime lastActivity;
        for (AggregateResult row : DMT_BulkRequest_Selector.getItemTotalsByStatus(runId)) {
            if ((String) row.get('status') == STATUS_PENDING) {
                pendingCount = (Integer) row.get('total');
            }
            Datetime rowLast = (Datetime) row.get('lastChange');
            lastActivity = lastActivity == null || rowLast > lastActivity ? rowLast : lastActivity;
        }
        if (lastActivity == null) {
            return true;
        }
        Boolean timedOut = pendingCount > 0 && lastActivity < currentTime().addHours(-TIMEOUT_HOURS);
        if (pendingCount > 0 && !timedOut) {
            return false;
        }

        // Lock first (FOR UPDATE cannot be combined with ORDER BY), then read in creation order for the report
        Map<Id, DMT_Bulk_Request_Item__c> locked = new Map<Id, DMT_Bulk_Request_Item__c>(
            DMT_BulkRequest_Selector.lockItemsOfRun(runId)
        );
        List<DMT_Bulk_Request_Item__c> items = DMT_BulkRequest_Selector.getItemsByIds(locked.keySet());
        if (items.isEmpty() || items[0].DMT_Summary_Sent__c) {
            return true;
        }

        List<DMT_Bulk_Request_Item__c> timedOutItems = new List<DMT_Bulk_Request_Item__c>();
        for (DMT_Bulk_Request_Item__c item : items) {
            if (item.DMT_Status__c == STATUS_PENDING) {
                if (!timedOut) {
                    return false;
                }
                item.DMT_Error__c = 'No progress for ' + TIMEOUT_HOURS + ' hours (last step: ' + item.DMT_Step__c + ').';
                item.DMT_Step__c = STEP_TIMEOUT;
                item.DMT_Status__c = STATUS_FAILED;
                timedOutItems.add(item);
            }
        }
        if (!timedOutItems.isEmpty()) {
            DMT_AsyncOrchestrator.deferFlush();
            try {
                restoreOriginalStatus(timedOutItems);
            } finally {
                DMT_AsyncOrchestrator.resumeFlush();
            }
        }

        sendReport(items);
        for (DMT_Bulk_Request_Item__c item : items) {
            item.DMT_Summary_Sent__c = true;
        }
        update as system items;
        return true;
    }

    /**
     * @description CIBGLOBALD-4872 - Report email to the user who started the run, from the org-wide address
     *              Global Desktop Notification (DMT_SendEmailService_Selector.getOrgWideEmailByDisplayName). A send
     *              failure is logged; the run is still finished so the completion check does not repeat.
     */
    private static void sendReport(List<DMT_Bulk_Request_Item__c> items) {
        try {
            Messaging.SingleEmailMessage email = new Messaging.SingleEmailMessage();
            email.setTargetObjectId(items[0].CreatedById);
            email.setSaveAsActivity(false);
            List<OrgWideEmailAddress> sender = DMT_SendEmailService_Selector.getOrgWideEmailByDisplayName(SENDER_DISPLAY_NAME);
            if (!sender.isEmpty()) {
                email.setOrgWideEmailAddressId(sender[0].Id);
            }
            Integer done = 0;
            for (DMT_Bulk_Request_Item__c item : items) {
                done += item.DMT_Status__c == STATUS_DONE ? 1 : 0;
            }
            email.setSubject('Bulk Request finished: ' + done + ' requested, ' + (items.size() - done) + ' failed');
            email.setHtmlBody(buildReportHtml(items, done));
            List<Messaging.SendEmailResult> results = Messaging.sendEmail(new List<Messaging.Email>{ email }, false);
            if (!results[0].isSuccess()) {
                logException(new BulkRequestException(results[0].getErrors()[0].getMessage()), 'sendReport');
            }
        } catch (Exception e) {
            logException(e, 'sendReport');
        }
    }

    @TestVisible
    private static String buildReportHtml(List<DMT_Bulk_Request_Item__c> items, Integer done) {
        Map<Id, String> nameById = getRecordNames(items);
        // Line names link to the record page (Lightning URL of this org)
        String baseUrl = URL.getOrgDomainUrl().toExternalForm() + '/lightning/r/';
        String html = '<p>The bulk Request has finished: <b>' + done + '</b> of ' + items.size()
            + ' lines were sent to Approval.</p>'
            + '<table border="1" cellpadding="4" cellspacing="0" style="border-collapse:collapse">'
            + '<tr><th>Line</th><th>Result</th><th>Step</th><th>Detail</th></tr>';
        for (DMT_Bulk_Request_Item__c item : items) {
            Id recordId = Id.valueOf(item.DMT_Record_Id__c);
            String name = nameById.containsKey(recordId) ? nameById.get(recordId) : item.DMT_Record_Id__c;
            html += '<tr><td><a href="' + baseUrl + recordId + '/view">' + name.escapeHtml4() + '</a></td><td>' + item.DMT_Status__c + '</td><td>'
                + item.DMT_Step__c + '</td><td>' + (item.DMT_Error__c == null ? '' : item.DMT_Error__c.escapeHtml4())
                + '</td></tr>';
        }
        return html + '</table>';
    }

    private static Map<Id, String> getRecordNames(List<DMT_Bulk_Request_Item__c> items) {
        Set<Id> lineIds = new Set<Id>();
        for (DMT_Bulk_Request_Item__c item : items) {
            lineIds.add(Id.valueOf(item.DMT_Record_Id__c));
        }
        Map<Id, String> nameById = new Map<Id, String>();
        for (DMT_Line__c line : DMT_BulkRequest_Selector.getLinesByIds(lineIds)) {
            nameById.put(line.Id, line.Name);
        }
        return nameById;
    }

    // ---------------------------------------------------------------------------------------------------------
    // Shared
    // ---------------------------------------------------------------------------------------------------------

    // Tests move the clock forward to reach the timeout
    @TestVisible
    private static Datetime nowForTest;

    private static Datetime currentTime() {
        return nowForTest != null ? nowForTest : Datetime.now();
    }

    private static Map<Id, DMT_Bulk_Request_Item__c> getPendingItems(String runId, List<Id> recordIds) {
        Map<Id, DMT_Bulk_Request_Item__c> itemByRecord = new Map<Id, DMT_Bulk_Request_Item__c>();
        for (DMT_Bulk_Request_Item__c item : DMT_BulkRequest_Selector.getPendingItemsOfRun(runId, toStrings(recordIds))) {
            itemByRecord.put(Id.valueOf(item.DMT_Record_Id__c), item);
        }
        return itemByRecord;
    }

    private static Set<String> toStrings(List<Id> ids) {
        Set<String> values = new Set<String>();
        for (Id value : ids) {
            values.add(String.valueOf(value));
        }
        return values;
    }

    private static void logException(Exception e, String methodName) {
        DMT_AsyncOrchestrator.enqueue(new DMT_LogExceptionPayload(e.getMessage(), e.getStackTraceString(),
            e.getLineNumber(), e.getTypeName(), 'DMT_BulkRequestService', methodName, 'DMT', 'DMT_Bulk_Request_Item__c'));
    }

    public class BulkRequestException extends Exception {}
}
