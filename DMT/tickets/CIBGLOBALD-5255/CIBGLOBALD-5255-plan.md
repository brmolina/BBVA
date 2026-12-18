# CIBGLOBALD-5255 - Separate transactions and reduce limits on the Line save: proposal and implementation plan

Status: proposal for Diego's approval (v3, after refuter run 1, see section 9). Implemented items: section 0. Before that, the
DEV alignment in F15. Requirement: CIBGLOBALD-5255-requirement.md. Facts read in the orgs on 2026-12-17 (flows
retrieved from DEV and DMTPRE2, Apex via Tooling); numbers measured in DEV with rolled-back saves (kit and raw results
in CIBGLOBALD-5255-measurements/; totals = Limits of the user's transaction, including the save itself).

---------------------------------------------------------------------------------------------------------------------
## 0. Tracking - every item, by the point number Diego has (update on every change)

Point numbers = the proposal messages (CIBGLOBALD-5255-proposal-diego.txt points 1-12, -proposal-diego-2.txt 13-14);
items found later get the next number. One item = its own mini-plan, refuter (when the user confirms), implement,
gate 5.2, bbva-qa, then DONE here with the deploy Id.

| Pt | Item | Module | Diego | Status | Evidence |
|---|---|---|---|---|---|
| 1 | Consolidation: qualify before querying | M1a | mandatory | planned | - |
| 2 | Consolidation in a dedicated Queueable | M1b | mandatory | planned | - |
| 3 | Consolidation errors to the log | M1d | mandatory | planned | - |
| 4 | AfterCreateLine scheduled path to Apex | M2d | mandatory, question on the minute | planned | - |
| 5 | Approval snapshot from the cached DMT_ViewController wrapper (one read at task creation / Close Task) | M3 | agreed | mini-plan v1 written, refuter to confirm (absorbs point 15 QA findings 1 and 3) | CIBGLOBALD-5255-point5-plan.md |
| 5a | Record read once per transaction: DMT_ViewController.getRecordWithRelatedData (cache) | M3 | agreed | planned | - |
| 5b | Tracked fields from the cached record + guard test | M3 | agreed | planned | - |
| 5c | Child sections from the record subqueries; point 15 QA findings 1, 3 | M3 | agreed | planned | - |
| 5d | Task, Case, approver, view items cached per transaction | M3 | agreed | planned | - |
| 5e | Transaction-wide component set (point 6 plugs in) | M3 | agreed | planned | - |
| 6 | NBC renderer queries (GTB, GTB Local, IBF) + MX renderer custom metadata into DMT_ViewController | M4 | agreed (Diego told 2 -> 1, message 3) | 6a+6b+6c implemented in DEV (gate passed, v5 GTB fix applied after the gate caught +1 SOQL on GTB Global Client for IB&F; 6c selector in DMT_View_Selector by user decision); DONE 2026-12-18: bbva-qa round 1 PASSED with findings -> plan v6 implemented without refuter (user): factory try/catch per component + tests, deploy 0AfgN000003qJ01SAE 88/88; bbva-qa round 2 PASSED, 3 minor findings closed without change (log enqueue not asserted, objectName '' as loadComponentsForView, no full fixed field list by design); commit message (with 15 and 16, one commit) CIBGLOBALD-5255-commit-message.txt; release dependency on Jorge's GTB classes; permission sets deployed in DEV 0AfgN000003qGerSAE | 6a+6b deploy 0AfgN000003qDx7SAE (11/11, NoTestRun: only the 10 pre-existing failures of DMT_ViewController_Test + DMT_OpportunityTriggerHandler_Test, same list before the change; post-deploy run 201/211), v5 deploy 0AfgN000003qETNSA2 16/16; new test class DMT_RendererDataRequirementsTest; S1-S6 HTML identical, net SOQL S1 -1, others 0 (measurements/CIBGLOBALD-5255-point6-after-6ab-2026-12-18.txt); 6c deploy 0AfgN000003qDp4SAE 14/14 (NoTestRun, post-deploy run 707gN000010KGzZ 215/225, the 10 pre-existing), S1-S6 after 6c: S1 54 vs 55, S2-S6 = baseline, HTML identical (measurements/CIBGLOBALD-5255-point6-after-6c-2026-12-18.txt); CIBGLOBALD-5255-point6-plan.md sections 9-10 |
| 7 | Rebuild consolidation only on change | M1c | go / no go | waiting | - |
| 8 | AfterCreateLine self-updates to the before trigger | M2a | go / no go | waiting | - |
| 9 | Rest of AfterCreateLine to the trigger, flow deactivated | M2b, M2c, M2e | go / no go | waiting | - |
| 10 | Other teams' Line validation flows to the before trigger | M5 | go / no go, separate tickets | waiting | - |
| 11 | closeFather newLines[0] | F16 | question | waiting | - |
| 12 | Which method is called repeatedly | - | question | waiting | - |
| 13 | DMT_CreateTeamMemberCase cached in the transaction (runs twice per Case update) | F18 | go / no go | waiting | - |
| 14 | SER_Case_TRIGGER queries cached (needs ANS) | F18 | go / no go | waiting | - |
| 15 | Close Task: direct child sections of the approval snapshot read as subqueries of one parent query (DMT_ApprovalChangeStep_Handler.queryDirectChildSections + childRelationshipName) | - | not in the proposal: implemented 2026-12-15 during CIBGLOBALD-4872 (Close Task 101), carried here | DONE in DEV, bbva-qa PASSED with 4 findings (1 tests, 3 describe per section: to fix; 2 coverage: rerun 51/51, 91%, no uncovered line in the new code 133-196 (131 = the old parentId null return); 4 >200 children: disproved, 205 rows OK in 1 query) | first deploy 2026-12-15 (4872); markers renamed to CIBGLOBALD-5255, deploy 0AfgN000003q3GESAY 2026-12-18, 49/49, coverage 200/219, DEV == local. Measured Close Task GTB06 57 -> 53 SOQL. Not in DMTPRE2. Baseline: org-original (pre-fix). |
| 16 | DMT_NBC_ClientRendererTest repaired: does not compile in DEV (DMT_Test_DataFactory.generateOpportunityClient removed by the 2026-12-02 test refactor), 12 tests fail in DMTPRE2 nightly after renderer changes (sector head lookup, routing) | - | not in the proposal: found 2026-12-18 implementing point 6; user: fix it | DONE 2026-12-18: bbva-qa rounds 1 and 2 PASSED; 16-1 fixed fields added (deploy 0AfgN000003qJ01SAE); commit message (with 15 and 6, one commit) CIBGLOBALD-5255-commit-message.txt | base = DMTPRE2 version (CIBGLOBALD-5255-PRE2-original/); fixes: helper reads the Opportunity + client with DMT_View_Selector.getOpportunityWithRelatedData (production fields, incl. sector head lookup); routing tests compare with the routed renderer's own declaration (no hardcoded field lists) and route GTB via IB&F + Extension RCF & TL; live-value tests set Product Area IB&F; Local-layout test points to DMT_NBC_OppClientRenderer_GTB_Local. Deploy 0AfgN000003qEMwSAM, 34/34 (was: no compile in DEV, 12 failing in DMTPRE2), org == local |
| 17 | HPG baseline freeze (DMT_CalloutTrackableFreezePayload) only for components that are compared: 4117 block back in DMT_ApprovalChangeStep_Handler.updateTaskWithStatus (lost in DEV only), single close and massive closure skip components that always reopen for the Case (approval + DMT_Always_Reopen__c) | - | not in the proposal: found 2026-12-18 (user), enhancement fix to existing process | NOT DONE (user 2026-12-18): recorded as possible side effect. In DEV only (deploy 0AfgN000003c93mSAA, Daniel Alba Diaz, 2026-11-20, unreleased PAWIF work) single close no longer freezes HPG values: Client (any Case) and NBC on passport / readytoclose Cases (DEV 39 + 3, PRE2 36 + 6 snapshots in 120 days) do not reopen on an HPG-only change. Release branch and DMTPRE2 keep the freeze. DMT_CalloutTrackableFreezePayload still used by DMT_Massive_Task_Closure_Service | CIBGLOBALD-5255-point17-plan.md |

---------------------------------------------------------------------------------------------------------------------
## 1. Summary

A single Line save today runs: 3 before-save flows, the Apex before trigger, 16 validation rules, the Apex after
trigger, 5 after-save flows, 2 scheduled paths (1 minute later, own transactions) and the triggers and flows of every
related record those touch. Three patterns make it expensive and push long transactions towards 101 SOQL:

1. **The consolidation rebuild runs when nothing changed for it.** It queries 3 to 5 times on every Line save before
   checking whether the Line qualifies, and it fully rebuilds (delete + insert + outbound integration event) on every
   save of a Closed Won Line or a Sanction Line in Approval / Ready to close, including a comment edit or taking the
   edit lock. Every Risk Line Term DML statement rebuilds it again.
2. **AfterCreateLine updates the Line it was triggered by.** Each of those updates is a second save of the Line: the
   whole trigger, the 16 validation rules and the consolidation check run again (6 to 8 SOQL and 1 DML per update).
3. **Work spread over 10 flows and the trigger, with errors hidden** behind fixed flow messages ("An error occurred
   while trying to update the Passport Records related to the Line"), which hid the real error in the CIBGLOBALD-4872
   test on 2026-12-16.

The proposal has two parts so each can be approved on its own:
- **Part A - what the ticket asks** (Diego items 1 and 2): consolidation out of the save transaction (M1a, M1b, M1d)
  and the scheduled path as async Apex (M2d).
- **Part B - optional modules, one go / no-go each**: M1c (rebuild only on change), M2a-M2c + M2e (rest of
  AfterCreateLine into the trigger, flow retired), M3 (snapshot from the cached wrapper), M4 (renderer queries),
  M5 (other owners' flows, separate tickets).

Effect on the measured saves (SOQL / DML of the user's transaction):

| Save (DEV, measured) | Today | Part A | Part A + B |
|---|---|---|---|
| Treasury Draft, edit a field | 11 / 2 | 7 / 2 | 6 / 2 |
| Treasury Draft -> Proposal | 19 / 2 | 14 / 2 | 9 / 1 |
| Treasury Proposal -> Approval | 16 / 3 | 10 / 1 | 10 / 1 |
| Treasury Approval -> Ready to close | 17 / 1 | 14 / 1 | 14 / 1 |
| Treasury Proposal -> Draft | 17 / 3 | 11 / 1 | 10 / 1 |
| Treasury currency change | 20 / 3 | 14 / 3 | 13 / 3 |
| Treasury Ready to close -> Closed Won (also closes 6 parent Lines) | 42 / 14 | 31 / 10 | 30 / 10 |
| Sanction Approval, edit a field | 14 / 5 | 7 / 2 | 6 / 2 (M1c: no async job either) |
| Sanction Approval, take the edit lock | 13 / 3 | 6 / 1 | 5 / 1 (M1c: no async job either) |
| Sanction Ready to close -> Closed Won | 24 / 5 | 17 / 2 | 16 / 2 |
| 2 Risk Line Terms, one DML | 10 / 3 | 1 / 1 + 1 job | same |
| 2 Risk Line Terms, one DML each | 18 / 6 | 2 / 2 + 2 jobs | same |
| Other Products, change Type of risk | 19 / 4 | 13 / 4 | 8 / 3 |
| Renewal Line insert | 17 / 6 | 13 / 6 | 8 / 5 |
| Insert of 20 Treasury Lines in one DML | 7 / 3 | 7 / 3 | 6 / 3 |
| Close Task (approval snapshot x2) | 53 / - | 53 / - | M3: measured in its step 0 (not estimated) |

Each figure = measured total minus the measured cost of the removed components (log attribution in
CIBGLOBALD-5255-measurements/CIBGLOBALD-5255-baseline-2026-12-17.txt); re-measured after every step. Measured as
System Administrator: for business users the Treasury validation flow adds up to 4 SOQL per status change (F10).
Bulk Import runs in batch context: there the consolidation stays synchronous (M1b), so its numbers do not change.

---------------------------------------------------------------------------------------------------------------------
## 2. How a Line save works today (DEV = DMTPRE2 in logic unless noted)

| # | Step | Component (owner, last change in DEV) | What it does |
|---|---|---|---|
| 1 | before-save flow | DMT_BeforeCreateLine (Fernando G., 2026-10-23) | client / owner / global banker resolution by origin; on Approval, Ready to close, Closed Won: 1 SOQL for the user's Team Member (approval edit flag); Booking analyst check |
| 1 | before-save flow | CheckAmountsInLine (Nagore, 2026-09-03) | OL, status change: 1 SOQL, error if amounts are lower than the Line amount |
| 1 | before-save flow | BeforeUpdateAMIWEB (David D., 2025-05-20) | AMIWEB Draft edited by the integration profile: puts back 11 prior values |
| 2 | before trigger | DMT_Line_TriggerHandler.beforeUpdate (Luis Miguel added applyFreeDeliveryRequestText today, CIBGLOBALD-5246, DEV only) | avoidPassingApproval, blockReadyToCloseWithProspectInMultiholder, fillFields, updateLastModifiedByHuman, updateStartDateOnClosedWon, setDestinationSystemOnClosedWon, validateRiskLineTermContinuity, syncApprovalTermAndEndDate, applyFreeDeliveryRequestText |
| 3 | validation rules | 16 active | |
| 4 | after trigger | DMT_Line_TriggerHandler.afterUpdate | OperationClosure, createConsolidatedLinesAfterUpdate, closeFather, createLineVersionSnapshot, syncCustomAssociationName, handleCancelChange, updatePassport_LineStatusChanged, enqueueRecalculateApprovals, restartApprovalTasksOnLineResubmission, enqueueAutoWorkflowOnStatusChange, notifications, DMT_AsyncOrchestrator.flush. No afterInsert. |
| 5 | after-save flow | AfterCreateLine (last change Diego, 2026-12-02; DEV v24, DMTPRE2 v21, same logic) | see 2.1 |
| 5 | after-save flow | DMT_TRSR_Line_Validations (Fernando G., 2026-10-06) | Treasury status change: up to 4 SOQL, 11 custom errors; skipped for System Administrator and DMT_Line_God |
| 5 | after-save flow | DMT_OTHER_Line_Validations (Cavir, 2026-11-18) | Other Products status change: 3 custom errors, no SOQL. Entry filter: DEV 'Status != Draft', DMTPRE2 'Status != Active' |
| 5 | after-save flow | DMT_Validate_Line_Final_Status_Change (Anibal, 2026-05-22) | to Ready to close / Closed: custom metadata check, 1-2 SOQL. DEV has an extra 'template != OP' filter |
| 5 | after-save flow | Unlock_DMT_Line (Bruno, 2026-06-15) | when the edit lock is taken: 1 minute later clears it = one more full Line save in its own transaction |
| 6 | roll-up re-save | 5 roll-up summaries from Risk Line Term (DMT_RollupAmount__c SUM, 4 MAX) | a Risk Line Term change that changes a roll-up saves the Line again (platform) |
| async | after-save flow, create | DMT_Assign_Line_Participants_By_UO (Javier, 2026-09-28) | async path: DMT_AssignParticipantsByUO, also called synchronously by AfterCreateLine (idempotent) |
| daily | scheduled flow | DMT_TreasurySingularSchedule (Anibal) | Lines with DMT_SingularCon__c: DMT_TaxonomyMultipleProducts on their terms, then toggles DMT_Update_Singular__c to force a consolidation rebuild. DEV 12:30 'TEST BORRAR', DMTPRE2 01:00 |
| screen | screen flows | DMT_Cancel_Line, DMT_DeleteGodLines (Globals) | update the Line and then read / update its consolidated lines (see 4.0) |

### 2.1 AfterCreateLine, element by element
Entry: after save, create and update, no entry filter.

Insert, origin not AMIWEB:
- Treasury / Other Products: Get_Line_Passport_RecordType_Id (1 SOQL) -> Create_Passport -> renewal (DMT_Parent_Line__c
  set): UpdateParentLineId (**updates $Record**: DMT_Parent_Code__c) -> copy the parent's multiholder Custom Associations
  and their clients (1 + 1 SOQL per association, in a loop; 2 inserts) -> Get_Coverage_Client_Team (1 SOQL) -> loop ->
  Create_Team_Members -> Assign_Participants_By_UO (Apex action, 2 SOQL).
- Sanction: nothing. AMIWEB: nothing.

Update, origin not AMIWEB:
- Other Products, Type of risk (DMT_LastLevelId__c) changed: taxonomy label (1 SOQL) -> Update_LastLevel_Id (Risk Line
  Terms) -> Update_last_level_label (**updates $Record**).
- Treasury, currency changed: Update_risk_Currencies (Risk Line Terms; changes the roll-ups, so the Line is saved again)
  -> Update_Custom_Association_Clients.
- Sanction: Erasable_false assigns $Record.DMT_IsErasable__c = false with no update element after it (appears to have
  no effect; fillFields already sets it when the approval date is set; proven or disproven by the test in 5.1).
- Then, when Status, Closed and Line Lock did not change: Passport_Is_Obsoleted_Passport_Save on all the Line's
  Passports (1 SOQL + 1 DML + Passport trigger + one DMT_Task__e event) = on almost every field edit.
- When Status changed: to Proposal -> Save_date_of_Proposal (**updates $Record**); from Closed -> Update_Won_Lost_Field
  (**updates $Record**); Proposal -> Draft -> Update_Related_Cases (DMT_IsInRevision__c); to Closed Won ->
  Update_Team_member_risk_edit_Closed (AccessLevel Edit for approval-edit members); Approval -> Ready to close, OP,
  Sanction -> Copy_1_of_Update_start_date_in_OP (**updates $Record**: Start = today, End = today + term).
- 12 elements have a fault path that throws a fixed custom error (the Line save fails); the others fail with the
  platform error (the save fails too).

Scheduled path 'True_deleted_Lines', 1 minute after LastModifiedDate, own transaction (no entry filter):
- Ready to close, not PE, not OP -> DMT_ProspectValidation (Apex action) -> no Prospect -> Update_to_Closed_Won
  (**updates $Record**: Status Closed, Closed Won; this save runs the full trigger and flows again).
- Always: Get_consolidated (consolidated lines with g_line_status_type__c = TD) -> Line TD -> delete them and delete
  the Line. TD is set by Bulk Import (DMT_BulkImportBatch) and DMT_DeleteGodLines.

---------------------------------------------------------------------------------------------------------------------
## 3. Findings (evidence: CIBGLOBALD-5255-measurements/)

F1. **Consolidation queries before it knows it has work.** createConsolidatedLine runs getAllRiskLineTermsByLine,
    getLineProductItemsByLine, getProductsByCode, getCachedUsersByIds, getpreviousConsoLines before its qualifying
    loop: 3-5 SOQL on every Line save that builds nothing (Treasury Draft edit: 4 of 11; Approval -> Ready to close:
    3 of 17; Other Products Type of risk: 4 + 2 in the second save).
F2. **Consolidation rebuilds when nothing it uses changed.** Qualifying condition:
    `(status in set && status changed) || Update_Singular changed || Closed Won || approval date changed ||
    (Sanction && Ready to close) || (Sanction && Approval) || IFI golden change`. Sanction Approval comment edit:
    7 SOQL + 3 DML (delete 3, insert 3, DMT_Integration_Event__e) of 14 / 5; taking the edit lock the same.
    DMTPRE2 last 30 days: 12 Lines, 449 consolidated rows deleted, two Treasury Lines about 15 rebuilds each.
F3. **Risk Line Term DML rebuilds once per statement** (DMTPRE2 CIBGLOBALD-4709, now also in DEV): 2 terms in one DML
    10 / 3; one DML each 18 / 6, 2 rebuilds, 2 outbound events. afterDelete does not refresh.
F4. **Consolidation DML failures are swallowed**: `catch (DmlException e) {}` around insert + delete.
F5. **AfterCreateLine re-saves the Line**: Save_date_of_Proposal (Draft -> Proposal: 6 SOQL + 1 DML), Update_last_level_label
    (6 + 1), UpdateParentLineId (renewal insert: 8 + 1), Update_Won_Lost_Field, Copy_1_of_Update_start_date_in_OP,
    Update_to_Closed_Won (scheduled). Each re-save runs the before trigger, the validation rules, the after trigger
    and the consolidation check again (the status-based after-trigger methods do not re-run: old status = new).
F6. **Passport flag on almost every edit**: 1 SOQL + 1 DML + Passport trigger + DMT_Task__e event per edit.
F7. **Scheduled path after Line saves**: no entry filter; a separate transaction 1 minute after Line saves although
    it only acts on Ready to close and TD Lines. Runs per save is checked live in step 0.
F8. **The edit lock is three Line saves**: take, release, and Unlock_DMT_Line 1 minute later (11-13 SOQL each; on
    Sanction Approval also a consolidation rebuild + outbound event).
F9. **Participants assigned twice on insert** (sync in AfterCreateLine + async flow; idempotent: 2 SOQL + 1 async
    transaction for nothing).
F10. **Validations run after all the work** (3 after-save validation flows; on failure all after-trigger work is
    rolled back; TRSR adds up to 4 SOQL for business users, skipped for admins).
F11. **Hidden flow queries**: $Record.RecordType / $Record.Client__r references cost 1 SOQL per flow interview.
F12. **Fixed error messages hide the cause** (12 custom errors in AfterCreateLine, 5 in DMT_BeforeCreateLine).
F13. **Approval snapshot queries per task**: about 9 SOQL per snapshot, 2 per Close Task; fix 1 in DEV (57 -> 53).
F14. **Renderers query inside renderHtml**: DMT_NBC_OppClientRenderer_GTB / _GTB_Local / _IBF, 2 SOQL per render.
F15. **Drift DEV vs DMTPRE2**: DMT_Risk_Line_Term_TriggerHandler (aligned to DMTPRE2 on 2026-12-17, deploy
    0AfgN000003phUFSAY), DMT_OTHER_Line_Validations and DMT_Validate_Line_Final_Status_Change filters,
    DMT_TreasurySingularSchedule schedule, DMT_Line_TriggerHandler / DMT_Line_Helper (CIBGLOBALD-5246 today, 5134),
    DMT_AsyncOrchestrator / DMT_AsyncQueueJob / DMT_AsyncBatchJob (CIBGLOBALD-4872 versions, not yet in DMTPRE2).
F16. **closeFather uses newLines[0]** (DMT_Line_Helper.closeFather: `DMT_Line__c triggeringLine = newLines[0]`): in a
    multi-Line save only the first Line drives the Treasury expiry. Existing anti-pattern (rule 4.3): reported, fixed
    only if Diego wants it in this ticket.
F18. **A Case update costs about 34 SOQL** (CIBGLOBALD-5255-case-update-soql-101-in-tests.md, 2026-12-18, found in
    the 5228 build fix: DMT_Case_Steps_Controller_Test hit 101 only in deploy validations):
    DMT_CreateTeamMemberCase (invocable from Case_After_Trigger_Flow, Javier 2026-10-20) runs twice per Case update with
    the same 6 queries (12); the Case flow updates the Line, which fires the Line trigger (8, of which 4 are the
    consolidation queries removed by M1a); SER_Case_TRIGGER 6 (not DMT, ANS); startNextCaseApproval 4. SER_Case_TRIGGER (User x3, RecordType, DMT_Line__c, PermissionSetAssignment): proposed to
    cache per transaction, needs ANS approval (user 2026-12-18: ANS only blocks the Opportunity trigger and its flows).
    Fix inside DMT_CreateTeamMemberCase (ours): cache its 6 answers per transaction / skip a Case already processed in
    the transaction (-6 SOQL per Case update), without touching the Case flow (Case is shared). Which Line field the
    Case flow writes, and whether that Line save needs the trigger work, is checked in its step.
    DMT_Case_Steps_Controller_Test.makeData spends 53 SOQL (test architecture note for the safety net).
F17. **DMT_AsyncOrchestrator is not a fit for 'one job per transaction'** (refuter, verified): flush() sends the
    buffer to a batch (flex queue) when it holds more than one payload or a Queueable was already enqueued; in batch /
    future context only one enqueue is possible and a second flush is dropped with a debug line; the buffer survives
    Database.rollback. There is no end-of-transaction hook in Apex.

---------------------------------------------------------------------------------------------------------------------
## 4. Proposal

### 4.0 Readers and writers of DMT_Consolidated_Line__c (why async needs care)
| Component | What it does with consolidated lines | Under async consolidation |
|---|---|---|
| DMT_Consolidated_Line_PETrigger -> DMT_IntegrationEventHandler | publishes the outbound event on insert | moves into the job (same content, seconds later) |
| DMT_Cancel_Line (screen flow, Expired branch) | updates the Line End_Date__c, then reads its rows and sets gf_to_date__c | reads the old rows; the job then replaces them. The job's rows must carry the same gf_to_date__c (derived from the Line), and the job locks the rows (FOR UPDATE) to avoid 'entity is deleted' races. Test case in 5.1 |
| DMT_DeleteGodLines (screen flow) | sets the rows to TD, then the Line to TD | today a qualifying Line is rebuilt first (TD rows deleted), then the scheduled path deletes the Line. Async: one job does rebuild, then TD delete, in that order (M1b + M2d in the same job). Test case for TD on a Closed Won and on a Draft Line |
| DMT_LinesBulkActionController (processDisconnect, getAutoByLineIds; FOR UPDATE on rows) | updates g_multioperation_ind_type__c | the job takes the same row lock; whichever runs second sees the other's result. Test case |
| DMT_ConsolidatedLineService, DMT_RiskPositionLine_Helper, DMT_Passport_Selector.getConsolidatedById (FOR UPDATE), DMT_TreasuryReportController, DMT_BatchConsolidateLines, DMT_DeleteConsolidateLineBatch | read / write rows outside the Line save | unaffected by the timing; listed for the QA run |
Searched in the org during step 0 (MetadataComponentDependency failed in DEV; Tooling body search of all classes and
flow retrieves are used instead), so the table is complete before M1b starts.

### Part A - what the ticket asks

**M1a - Decide before querying** (F1). Split createConsolidatedLine into `qualify(newLines, oldMap) -> Set<Id>` (no
SOQL) and `rebuild(Set<Id>)` (queries + DML). Why: removes 3-5 SOQL from every non-qualifying save. Behaviour: none.

**M1b - Consolidation outside the save transaction** (Diego item 1, F3, F17).
- Collect the qualified Line Ids in a static Set from every entry point: Line afterUpdate, Risk Line Term
  afterInsert / afterUpdate (refreshSanctionConsolidatedLinesForRiskTerms), and the parents saved by closeFather
  (their nested trigger adds to the same Set).
- Enqueue at the end of the OUTERMOST Line / Risk Line Term trigger context (a static depth counter; the nested
  closeFather save does not enqueue), as ONE dedicated Queueable (DMT_ConsolidationQueueable), not through the
  DMT_AsyncOrchestrator buffer, so it is never turned into a flex-queue batch or merged with the Passport, snapshot or
  workflow payloads. Each separate DML statement is its own trigger context, so N separate statements give N small
  jobs (not 1); one statement with N rows gives 1 job.
- **Batch and future context** (Bulk Import, DMT_BatchSanctionAMIWEB, the daily singular schedule): keep today's
  synchronous rebuild (no enqueue possible beyond one), so nothing is lost there. Queueable context: enqueue if the
  limit allows, otherwise synchronous. Each branch logged.
- **Rollback**: the Set is cleared when the trigger context ends; Bulk Import (savepoints) is synchronous anyway.
  Whether Salesforce discards a Queueable enqueued before Database.rollback is tested in step 0 (DEV, live).
- **The job**: re-reads the Lines WITH SYSTEM_MODE with the full field list that the build reads (derived from
  createConsolidatedLine / mapCommonFields / per-product blocks in this step, not later: the existing
  refreshSanctionConsolidatedLines query misses DMT_Is_IFI__c, the waiver fields and DMT_RecordTypeName__c), locks the
  Lines and their consolidated rows (FOR UPDATE), calls rebuild() (the qualification already happened in the
  trigger), publishes the event, and then (M2d) the TD / Closed Won actions for the same Lines.
- rebaseSanctionRiskTermsOnClosedWon stays synchronous (it changes the dates the rebuild reads).
Behaviour: consolidated lines and the outbound event arrive seconds after the save instead of inside it.

**M1d - Log failures** (F4). The empty catch becomes DMT_LogExceptionPayload via DMT_AsyncOrchestrator (enqueue +
flush outside the trigger, rulebook 5.4). Behaviour: none for the user.

**M2d - Scheduled path as async Apex** (Diego item 2).
- The trigger adds to the same job the Lines that are Ready to close (not PE, not OP) or TD; the job re-reads them
  WITH SYSTEM_MODE and applies the same rules in this order: rebuild (M1b) -> prospect check
  (DMT_Line_Helper.getLineIdsWithProspectInClientOrMultiholder, bulk) -> Closed Won -> TD: delete TD rows and the Line.
- The scheduled path is removed from AfterCreateLine (new version) in the same deploy.
- Running user: the Queueable runs as the user who saved. In both orgs the Closed Won Lines show real users as last
  modifier (no Automated Process user), so the scheduled path most likely runs as the triggering user too; confirmed
  in the step 0 live check, and the Closed Won save is run as a business user in 5.1.
Behaviour: Closed Won / TD deletion seconds after the save instead of 1 minute later.

### Part B - optional modules (one go / no-go each)

**M1c - Rebuild only when a consolidated value changes** (F2). The job compares the rows it would build with the
stored rows and skips delete / insert / event when they are identical (or, cheaper, the trigger qualifies only when a
field read by the build changed). Why: lock, comment and unrelated edits stop deleting and re-sending identical rows.
Behaviour: the integration no longer receives identical re-sends. **Diego decision.**

**M2a - AfterCreateLine Line field updates -> before trigger** (F5): Save_date_of_Proposal, Update_Won_Lost_Field,
Copy_1_of_Update_start_date_in_OP, Update_last_level_label, UpdateParentLineId (before insert), Erasable_false only if
5.1 proves an effect. Placed first in beforeUpdate (before syncApprovalTermAndEndDate and
validateRiskLineTermContinuity, which read the dates). Known differences, each checked before the step:
- before-save flows (DMT_BeforeCreateLine, CheckAmountsInLine) run earlier and still see the old values of these 5
  fields (today they see the new values on the second save);
- the after-trigger methods see the new values in the first pass (e.g. Closed__c cleared when leaving Closed):
  createLineVersionSnapshot, handleCancelChange, updatePassport_LineStatusChanged and the notification services are
  read before the step and covered by the characterization tests;
- validation rules evaluate the same ISCHANGED in the single pass (e.g. AvoidEditNotDraft on Start_Date__c /
  DMT_LastLevelId__c): checked rule by rule for the 5 fields.
Why: no second save (-6 to -8 SOQL, -1 DML per occurrence).

**M2b - AfterCreateLine related-record updates -> after trigger** (Passport flag, Related Cases, Team member access,
Risk Line Term currency + Custom Association clients, Risk Line Term last level). Error semantics kept: an error fails
the Line save as the flow does today (addError with the real message) and is also logged. Why: ordered, bulk, real
messages (F12). The currency change still re-saves the Line through the roll-ups (platform).

**M2c - AfterCreateLine insert path -> afterInsert (new)**: Passport (record type from Schema), renewal multiholder copy
(no query in a loop), coverage team members, one participants call (F9: Diego / Javier choose sync or the async flow).
Note: TriggerBypass.bypassTrigger skips the trigger but not flows; after this step a bypassed insert no longer gets a
Passport / team members (only tests and scripts use the bypass: checked in the org before the step).

**M2e - Deactivate AfterCreateLine** after M2a-M2d; kept inactive one release as rollback.

**M3 - Approval snapshot from the cached DMT_ViewController wrapper** (F13): one wrapper read per record per
transaction, view items cached by queue, Close Task passes the approver it resolved; renderers take everything from
the wrapper. Measured in its own step 0; same snapshot content compared field by field.

**M4 - Renderer queries into DMT_ViewController** (F14, rulebook 3.8): 2 SOQL per render -> 0.

**M5 - Other teams' Line flows** (separate tickets, owners' approval):
| Flow | Proposal | Why | Priority |
|---|---|---|---|
| DMT_TRSR_Line_Validations | before trigger validation, same checks and messages | fails before the after-trigger work | medium |
| DMT_Validate_Line_Final_Status_Change | before trigger, custom metadata via getAll() | same | medium |
| DMT_OTHER_Line_Validations | before trigger or validation rules | fix the DEV/DMTPRE2 filter drift first | low |
| DMT_BeforeCreateLine | before trigger, one place with fillFields (both write owner fields) | order, one owner | low |
| CheckAmountsInLine, BeforeUpdateAMIWEB | keep | cheap | - |
| Unlock_DMT_Line | keep; with M1c lock saves stop rebuilding | a lock without saving the Line is a separate design | - |
| DMT_TreasurySingularSchedule | keep (batch context: synchronous rebuild, M1b) | - | - |

---------------------------------------------------------------------------------------------------------------------
## 5. How every step is validated before the next one

### 5.1 Step 0 - safety net, before any change
1. **Characterization test class** DMT_LineAutomation_RegressionTest, green on TODAY's code (DMT test architecture:
   DMT_UtilTestClass / DES_UtilTestClass, overrides maps, Assert, WITH SYSTEM_MODE). Test data built in the test: the
   taxonomy value for Type of risk, Product2 'DMT Lines' products, the business user and its permission sets (created
   in a separate setup step to avoid mixed DML; custom metadata read as deployed). One test per outcome:
   inserts (Treasury / Other / Sanction / AMIWEB / renewal: Passport, team members, participants, parent code, copied
   associations); to Proposal; from Closed; Proposal -> Draft; to Closed Won; OP Sanction Approval -> Ready to close;
   currency change; Type of risk change; field edit (Passport flag); Erasable flag; consolidation rows per transition
   and per Risk Line Term save; DMT_Cancel_Line expiry rows; DMT_LinesBulkActionController disconnect; each fault
   branch (save fails, message). Each runs as a business user. Bulk: 200 Lines insert / update (non-renewal);
   renewal bulk is documented as failing today (query in a loop) and kept out of the green set.
2. **Live checks in DEV** (data created for the ticket, Ids recorded, cleaned up after): scheduled path (Ready to
   close without Prospect -> Closed Won; TD Line deleted; runs per save; running user), a Queueable enqueued before a
   Database.rollback, Bulk Import of TD and Ready to close Lines. These are the parity reference for M1b / M2d, since
   scheduled paths do not run in Apex tests.
3. **Parity harness for synchronous steps**: rolled-back scripts S01-S18 print the resulting state as JSON (Line,
   Passports, Cases, Team Members, Risk Line Terms, Custom Association clients, consolidated rows, events); identical
   after each synchronous step except Ids and timestamps. Async steps compare with the live checks of 5.1.2.
4. **Limit baseline**: the 18 measurement scripts + attribution (done).
5. Baseline copies of every component in CIBGLOBALD-5255-org-original/ before its first edit (Line handler, Line
   helper, Risk Line Term handler and all Line flows saved 2026-12-17).

### 5.2 Gate for every step
1. Implement only that step (ticket marker, access mode on every SOQL/DML, errors logged).
2. Validator `code` mode; refuter on the step's diff when the user confirms.
3. LastModified check of every component (another developer, Luis Miguel, edited DMT_Line_Helper and
   DMT_Line_TriggerHandler in DEV today); re-retrieve and re-apply if changed.
4. Dry run with the step's tests + DMT_LineAutomation_RegressionTest + existing tests of each touched class
   (DMT_Line_Helper_test, DMT_Line_TriggerHandler_Test, DMT_RiskTablesLineController_Test, DMT_BulkImportBatch_Test,
   DMT_LinesBulkActionControllerTest, DMT_ApprovalChangeStep_test ...).
5. Deploy to DEV (flow version change in the same deploy as its Apex), org == local.
6. Regression: tests green, parity JSON identical (sync steps) or live-check results identical (async steps),
   measurements re-run (every number equal or lower; a higher one stops the plan).
7. Async steps also: the job's limits for 200 Lines, two quick saves of one Line (last values win), one job per
   statement, forced DML error (logged, nothing lost), batch-context path (synchronous), Bulk Import fallback loop.
8. UI check in DEV as DMT Soporte Funcional (Deal Management, Line page, Bulk Import, bulk Request, Cancel / Delete Line).
9. bbva-qa until PASSED; result in the ticket memory. Then the next step.
Rollback: Apex from the baseline (only our marked edits removed if others changed the file); flow: previous version.

### 5.3 Order
Part A: 0 -> M1a -> M1d -> M1b -> M2d. Part B (each after its go): M2a -> M2b -> M2c -> M2e -> M1c -> M3 -> M4.
Release: Part A does not depend on the CIBGLOBALD-4872 orchestrator changes (dedicated Queueable); M1d uses
DMT_LogExceptionPayload, already in DMTPRE2.

---------------------------------------------------------------------------------------------------------------------
## 6. Components
Ours (DMT, no ANS): DMT_Line_TriggerHandler, DMT_Line_Helper, DMT_Risk_Line_Term_TriggerHandler, new
DMT_ConsolidationQueueable (+ test), new DMT_LineAutomation_RegressionTest, DMT_ApprovalChangeStep_Handler,
DMT_ViewController / DMT_View_Selector, DMT_RendererFactory, the 3 NBC renderers, their test classes.
AfterCreateLine: on DMT_Line__c, so ours (user, 2026-12-18). Out of scope (user, 2026-12-18): Opportunity trigger and
flows (ANS does not allow changes there for now). M3 and M4 already agreed with Diego.
Reused unchanged: DMT_ProspectValidation logic, DMT_AssignParticipantsByUO, DMT_Passport_Selector taxonomy methods,
DMT_AsyncOrchestrator (logging only).

## 7. Questions for Diego
1. Approve Part A? Which Part B modules (M1c, M2a-M2c + M2e, M3, M4)? M5 as separate tickets per owner?
2. Part A: OK that consolidated lines, their integration event, Closed Won and TD deletion happen seconds after the
   save (instead of inside it / 1 minute later)?
3. M1c: does the downstream system need the identical re-send on every save of Closed Won / Sanction Lines?
4. M2d: why one minute on the scheduled path (only to leave the save transaction, or waiting for something)?
5. M2c / F9: which participants assignment stays?
6. F16 (closeFather newLines[0]): fix in this ticket or report to its owner?
7. Which method did you mean by 'called repeatedly' (candidates: F2, F3, F5)?

---------------------------------------------------------------------------------------------------------------------
## 8. Not verified yet (done in step 0 or before the step that needs it)
- createLineVersionSnapshot, handleCancelChange, updatePassport_LineStatusChanged and notification bodies (M2a).
- Complete list of consolidated-row readers in the org (4.0).
- Running user of the scheduled path (M2d), Queueable vs Database.rollback (M1b).
- Close Task numbers for M3.

## 9. Refuter run 1 (2026-12-17) and how this version answers it
1 blocker (orchestrator) -> F17, M1b dedicated Queueable, outermost-trigger enqueue, batch/future synchronous, rollback
test. 2 (field list, mapOld) -> M1a split + full field list in M1b. 3 (error semantics) -> M2b addError + log.
4 (consolidated readers/writers) -> 4.0 table + tests. 5 (running user) -> data checked (real users as last modifier),
live check. 6 (scope) -> Part A / Part B. 7 (M2a placement and first-pass differences) -> M2a list. 8 (concurrent
edits) -> F15, gate 5.2.3, Line helper baseline saved. 9 (tests) -> 5.1 rewritten. 10 (closeFather) -> F16.
11 (estimates) -> table per part, source stated. 12 (rulebook) -> SYSTEM_MODE in the job, question 8, TriggerBypass
note, Passport payload not merged (dedicated Queueable).
