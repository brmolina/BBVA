# CIBGLOBALD-4872 - Bulk Request (send to Approval) of renewed IFIS Treasury Lines - Plan

(Revised 2026-12-10 after the refuter review; see "Refuter review" at the end.)

## What the user does
Deal Management (DMT_Page), IFIS client, tab "Treasury - Settlement & Other Lines", Multi-actions: new action
**Request**. The table keeps only the lines that can be requested, the user ticks them and confirms. A progress modal
shows each line moving (polling every 5 s, as dmt_bulk_import); the user can close it and keep working. At the end
the table refreshes (tree selection kept) and the user gets an email with the full report.

## Rules settled
- Action visible only when the workspace says IFIS (`isIfiCustomer`, already passed to dmtLinesManagementContent).
- Selectable lines: TreasurySettlement, `DMT_Is_IFI__c = true`, Status Draft, `DMT_Parent_Line__c` filled (renewed).
  The LWC filters the rows it already has; the backend checks the same again, plus edit access per line
  (`UserRecordAccess.HasEditAccess`) and no Pending item of another run on the same line.
- Per line: Draft -> Proposal -> Approval (validation rule Go_through_each_step forbids Draft -> Approval), Passport
  refresh, then the first approval feature is started.
- Feature rule (`selectFirstApprovalFeature`, explicit): approval features only; skip features with
  autoWorkflowRequest = 'Y' (the trigger starts those); skip finished features; first Business by orderNumber, else
  first Risk. RED workflowMandatory: enforced like the manual Request if the saved Passport carries it (checked at
  implementation; if it does not, reported to you as a difference). `startCaseInternal` already refuses a feature
  that has a Case.
- Any failure -> the line goes back to the status it had when the user clicked (Draft today), only if our run moved
  it; the report shows the step and the reason. Failures are also logged with `DMT_LogExceptionPayload`.
  A line that reached Approval and is moved back to Draft triggers the existing Line_Back_To_Draft_Notification
  email (DMT_CloseWonNotificationService), same as any manual move back to Draft.
- Constants: chunk size 50 lines; max lines per click `null` = no limit (one chained Queueable, so no enqueue
  limit applies; volume only lengthens the run: ~10-15 min per 50 lines).
- Context-agnostic service (Line now, Opportunity pluggable later); only Lines are built.

## Flow
1. **Table data (no new Apex call):** the rows come from `DMT_ExtractOpportunityByClientMapper` (line query +
   `toLineMap`). Add `DMT_Parent_Line__c` and `DMT_Is_IFI__c` there. `dmtLinesManagementContent` gets
   `prepareRequest` (pattern of `prepareRenew`) that marks only eligible rows as selectable.
2. **Controller** `DMT_BulkRequestController` (with sharing): `startRequest(lineIds)` re-checks eligibility, edit
   access and Pending items, creates one `DMT_Bulk_Request_Item__c` per line (Pending, original status), enqueues
   ONE Queueable that processes chunk 1 and chains itself for the next chunk (no parallel chunks, one Queueable at a
   time). Returns the run Id. `getRequestStatus(runId)` feeds the modal.
3. **Chunk Queueable** (`DMT_BulkRequestChunkJob`, without sharing - system process, access checked in step 2):
   - re-read the lines; only lines still in their original status go on (others: Failed, "status changed");
   - `deferFlush`, savepoint, remember the buffer index; update to Proposal, then to Approval (`allOrNone = true`);
   - row errors -> roll back, trim the buffer to the index, mark those lines Failed (step + message), redo without
     them (max 3 rounds; after that every remaining line Failed);
   - exception with no row (uncaught trigger exception) -> roll back, trim, and the chain switches to one line per
     Queueable for this chunk, so only the bad line fails;
   - after the committed round: walk `DMT_AsyncOrchestrator.payloadBuffer` from the remembered index; every
     `DMT_PassportPayload` of our lines gets `bulkRequestRunId`. Our lines with no such payload (the trigger did not
     refresh them) get one enqueued by us with the run Id. No change to `DMT_Line_Helper` or the trigger;
   - `resumeFlush` in try/catch: if it fails (flex queue full), the chunk's lines are restored and Failed
     (step Async);
   - completion check (below), then chain the next chunk.
4. **Linear second part:** in `DMT_Passport_Handler.handlePassportIntegration`, only when `payload.bulkRequestRunId`
   is set: call `DMT_BulkRequestService.afterPassportRefresh(recordId, runId, ok, message)` on the success path
   (ok = `outMap.get('result') != false`) and in the catch before `throw e` (ok = false, e.g. no Passport, HPG
   `lastDate()` failure). Same transaction, so the Case always starts after the refresh. Other refreshes unchanged;
   our method catches its own exceptions.
5. **afterPassportRefresh** (inside `deferFlush` / `resumeFlush` in a finally, so the batch item makes ONE flush =
   one Queueable, the async limit in a batch execute):
   - refresh failed -> restore the original status (`DMT_DraftStatusService.moveToDraft` for Draft), item Failed
     (step Passport);
   - refresh ok -> `selectFirstApprovalFeature`, then `startCaseInternal(..., deferTaskStatus = true)` (same as the
     public `startCase`) under a savepoint; not started -> rollback, restore, item Failed (step Case, its message);
     started -> item Done;
   - completion check.
6. **Completion check** (end of every chunk job AND every afterPassportRefresh): lock the run's items
   (`FOR UPDATE`); all finished and email not sent -> send the report, then mark it sent (a failed send leaves it
   unsent for the next check and is logged). Items of a run with no activity (LastModifiedDate of its items) for 2 hours count as Failed (step
   Timeout: a LimitException or an aborted batch cannot be caught). A run with no activity at all is finished by a
   scheduled path that calls the same check (invocable), so every run ends even with the modal closed.
7. **Feature selection in DMT_Case_Steps_Controller (one place):** the selection block of the private
   `processFirstBusinessApprovalFeature` moves to public `selectFirstApprovalFeature(wrapper, externalId, options)`;
   `processFirstBusinessApprovalFeature` calls it with its current behaviour (no auto/finished/RED filters) and
   keeps its Opportunity + StartCaseQueueable path. Its existing tests in DMT_Case_Steps_Controller_Test must stay
   green unchanged.
8. **Email:** sent by our service with the existing public `DMT_SendEmailService_Selector.getOrgWideEmailByDisplayName`
   (Global Desktop Notification) - see decision B. HTML body: totals + one row per line (name escaped, result,
   step, reason).
9. **Progress modal** (new LWC `dmt_bulk_request_progress`): polls `getRequestStatus` every 5 s; stops when every
   item is finished (Timeout included) and fires the existing `pubsub DMT_MarcoGeneral / LineManagement
   REFRESH_DATA`.
10. **Cleanup:** flow `DMT_Bulk_Request_Item_Cleanup` deletes each item 24 hours after its run's report email is sent
    (`DMT_Summary_Sent__c` set true). DONE in DEV.

## Why each risk is closed
| Risk found | How it is closed |
|---|---|
| Case start before the Passport refresh | Case start runs inside the Passport refresh transaction, after the save |
| Batch execute allows one Queueable; extra flushes drop payloads silently | Our hook runs inside deferFlush/resumeFlush: one flush per item; dry-run test asserts `Limits.getQueueableJobs() <= 1` |
| Partial save re-runs the trigger, duplicate payloads | Savepoint + allOrNone + buffer trimmed before each retry |
| Uncaught trigger exception names no row | Chain falls back to one line per Queueable for that chunk |
| Line left in Approval without a Case | Every failure after the status change restores the original status; Case start under a savepoint |
| Run never finishes (all failed in chunk, flush error, LimitException) | Completion check at end of each chunk too; resumeFlush caught; 2-hour Timeout rule |
| Double click / two users on the same lines | Pending-item check at start; status re-read in the chunk; restore only what we changed |
| Read-only user pushing lines | Edit access checked per line in startRequest |
| Duplicate Case for autoWorkflowRequest features | Those features skipped; startCaseInternal refuses a feature that has a Case |
| Too many async jobs | One chained Queueable at a time |
| Two report emails / lost email | FOR UPDATE + sent flag set after a successful send |
| Statics not undone by rollback (Line_Helper caches) | Caches hold reference data (users, terms, products) unchanged by the rolled-back status; verified in the dry-run retry test |
| Result rows piling up | Flow deletes each row 24 hours after the report email |

## Governor limits: how they are verified
- Measured so far: only the sync status change (50 lines: 29 SOQL, 1.9 s CPU; 200 lines: 49 SOQL, 4.2 s CPU).
- Dry run before every deploy: test methods log `Limits` (SOQL, DML, CPU, heap, Queueables) after a 50-line chunk
  with one forced failure + retry (assert buffer size and Queueables after the retry), and after the Passport
  handler hook (callout mocked): feature selection, `startCaseInternal`, Case/Task triggers, item update, email.
- Tests cannot show: the real callout + iaso log insert, the real async order, real Passport JSON size. After the
  deploy: one line end to end in DEV, then 50 lines with one forced failure, Limits logged in the real transactions.
- Still to read at implementation: `invokeMethod`, `DMT_Passport_Helper.createCase/createTask`, Case/Task triggers
  (callouts, flushes, direct enqueues).
- Fallback if the Passport transaction is tight: start the Case in its own queued item enqueued right after the
  Passport save (order kept, fresh limits).

## Components
New (ours):
- Object `DMT_Bulk_Request_Item__c` (OWD Private, owner = user): `DMT_Run_Id__c` (Text, External Id for the
  index), `DMT_Record_Id__c` (Text 18), `DMT_Original_Status__c`, `DMT_Step__c`, `DMT_Status__c`, `DMT_Error__c`
  (Long Text), `DMT_Summary_Sent__c`.
- Flow `DMT_Bulk_Request_Item_Cleanup`: delete 24 hours after the report email.
- Apex `DMT_BulkRequestController`, `DMT_BulkRequestService`, `DMT_BulkRequestChunkJob`, test class.
- LWC `dmt_bulk_request_progress`; Custom Labels for the new UI texts.

Changed (additions, existing paths unchanged):
- `DMT_ExtractOpportunityByClientMapper` (Jimmy in DEV, Cavir in PRE2): two fields in the line query and `toLineMap`.
- `DMT_PassportPayload` (Javier): public field `bulkRequestRunId`.
- `DMT_Passport_Handler.handlePassportIntegration`: guarded call on the success path and in the catch.
- `DMT_Case_Steps_Controller`: `selectFirstApprovalFeature` extracted from `processFirstBusinessApprovalFeature`.
- `dmtLinesManagementContent` (Alvaro): Request action, `prepareRequest`, modal open.
- Permission sets that grant the screen: controller class access, object + field access (work-branch format).
- Tests extended: DMT_Passport_Handler_test, DMT_Case_Steps_Controller_Test, the mapper's test.

Not changed any more: `DMT_Line_Helper` (beyond the validateTermGroup fix already deployed), the Line trigger,
`DMT_SendEmailService`.

Reused as is: `DMT_DraftStatusService.moveToDraft`, `DMT_Passport_Handler.startCaseInternal`,
`DMT_AsyncOrchestrator`, `DMT_SendEmailService_Selector.getOrgWideEmailByDisplayName`.

No ANS: every touched component is DMT_.

## Decisions (user 2026-12-10: go with the recommendations, code reviewed afterwards)
- A. Passport flag: tag the trigger's own payloads in the orchestrator buffer (step 3) instead of extracting a
  method from `updatePassport_LineStatusChanged` + static map. Same result (agnostic: lines the trigger does not
  refresh get our own payload), no change to DMT_Line_Helper or the Line trigger. DECIDED.
- B. Email: our service sends it with the existing public selector for the org-wide sender, no change to Irene's
  `DMT_SendEmailService`. Alternative: a new public method in her class (your earlier choice). DECIDED: selector.

## Order of work
1. Object + fields + flow, payload field, mapper fields -> DONE, deployed 0AfgN000003lwDLSAY (29/29).
2. Case_Steps extraction, service + chunk job + handler hook + tests -> dry run with the limit measurements,
   adjust -> deploy, run in DEV with renewed IFIS lines (one forced validation failure, one Passport failure),
   limits from the real transactions. (Refuter on this step: proposed to you, runs only if you confirm.)
3. Controller + progress LWC + Alvaro's component (coordinate with him first) -> deploy.
4. Permission sets.
5. End-to-end test in DEV, evidence.

## Refuter review 2026-12-10 (Sonnet, ~129k tokens, 20 tool calls, 3.5 min)
Accepted (checked in code): 1 one-Queueable limit in batch execute (`DMT_AsyncOrchestrator.flush`, else-branch
drops the buffer); 2 run never ends; 3 uncaught trigger exception has no row; 4 concurrent runs; 5 buffer tagging
instead of touching DMT_Line_Helper; 6 feature rule made explicit; 8 deferTaskStatus / refreshOk / catch path;
9 edit access; 10 async volume; 11 email via the public selector, order send-then-mark, escaping; 12 existing tests
named.
Rejected / reduced: 7 direct `System.enqueueJob` in the trigger (`CloseFatherRetryQueueable`) fires only on
Closed Won, not on Proposal/Approval/Draft; the Line_Helper caches hold reference data. Kept from 7: the
Line_Back_To_Draft_Notification email on restore (documented above).

## Change of scope 2026-12-10 (meeting with Alvaro, confirmed by the user)
- Requestable: Draft lines of TreasurySettlement and OtherProducts, editable by the user, not in another run. No IFIS or renewed filter; the Request action is not IFIS-only.
- A line the Line trigger does not refresh (OtherProducts without amount / last level / risk terms, DMT_Line_Helper.updatePassport_LineStatusChanged) is not refreshed by the run either: Failed with the reason, restored to Draft.
- "Save and Request" button in dmt_modify_modal (bulk Edit), used by Modify and Renew and Modify: saves with the existing DMT_LinesBulkActionController.saveModifiedLines and starts the run in the same transaction (DMT_BulkRequestController.saveAndRequest); the parent opens the progress modal. The single-line renew modal (dmtRenewLineModal) is not changed.
- Our own Request action stays (select Draft lines -> Request -> progress modal).
- Removed: DMT_Parent_Line__c / DMT_Is_IFI__c in DMT_ExtractOpportunityByClientMapper (no longer needed).
- To measure: an OtherProducts chunk in DEV.
