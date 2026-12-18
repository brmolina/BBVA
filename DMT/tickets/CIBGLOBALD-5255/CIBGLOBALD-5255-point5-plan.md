# CIBGLOBALD-5255 - Point 5 (M3): approval snapshot from DMT_ViewController, data read once per transaction - mini-plan v1

Status: v1 REFUTED 2026-12-18 (section 6): the snapshot cannot read the view's data. Next: measure, then v2. Absorbs point 15's QA findings 1 and 3. Point 6 (renderer queries) comes after and plugs into
the component-set loading built here. Facts read in DEV on 2026-12-18.

## 1. Today

DMT_ApprovalChangeStep_Handler.updateTaskWithStatus(taskId) builds one snapshot (DMT_TaskStatusWhenCompleted__c) per
call, with its own queries every time:

| # | Query | Source |
|---|---|---|
| 1 | Task by Id | DMT_ApprovalChangeStep_Selector.getTaskById |
| 2 | Case by Id | DMT_ApprovalChangeStep_Selector.getCaseById |
| 3 | Line or Opportunity with related data (the SAME query DMT_ViewController.loadRelatedData runs) | DMT_View_Selector.getLineWithRelatedData / getOpportunityWithRelatedData |
| 4-5 | Group by owner Id, DMT_Approver__c by group | getApproverViewId |
| 6 | DMT_Items__c of the approver's view | getItemsByDmtView |
| 7 | Line or Opportunity again, with the tracked fields only | dynamic, lines ~236 / ~254 |
| 8 | Custom_Association_Client__c (Line) | dynamic, ~246 |
| 9+ | child sections: 1 parent query with subqueries + 1 per path section (point 15) | queryDirectChildSections |

Entry points (callers in DEV):
- Close Task: DMT_ApprovalTemplate_Controller (~739 / ~784, current Task) and DMT_ApprovalValidation_Service (~182 current,
  ~206 new Task): 2 snapshots of the same Case in one transaction, every query above twice. Measured Close Task GTB06
  57 -> 53 after point 15.
- Task creation (Passport Start): DMT_Passport_Helper.createTask (~1160) enqueues one DMT_TaskStatusSnapshotPayload per new
  Task; DMT_AsyncBatchJob / DMT_AsyncQueueJob dispatch each payload in a loop -> N snapshots of the same Case in one async
  transaction, every query above N times.
- DMT_Massive_Task_Closure_Service: its own bulk path (bulkQueryByLookup per section), not through updateTaskWithStatus.

Tracked fields vs the DMT_ViewController selector query (rolled-back script on Opportunity 006gN00000AbJE1QAN and 3 Lines,
union of getTrackedFieldsByObject / getTrackedFields of every tracked component):
- Opportunity: all 13 tracked fields already in getOpportunityWithRelatedData; Line: all tracked Line fields already in
  getLineWithRelatedData -> query 7 reads nothing new.
- Child objects: most tracked fields already in the selector subqueries. Missing: OpportunityLineItem DMT_Line_Oneoffdeal__c,
  loan_purpose_desc__c; DMT_Risk_Line_Term__c DMT_End_Date__c, DMT_Start_Date__c, DMT_Line_Tenor__c, DMT_Operation_Type__c;
  DMT_Line_Product_Item__c Product_Code_Value__c. To re-check with a proper parse: Opportunity clients (the selector
  subquery has LIMIT 1, the snapshot needs every row), Sold_Orders__r, nested OpportunityLineItem children (Money,
  Tenor, Mitigant, Underlying), custom association objects (no subquery).

## 2. Design (each sub-step deployed and gated alone)

**5a - One record read per transaction, owned by DMT_ViewController (layers).**
| Layer | Method | Responsibility |
|---|---|---|
| Selector | DMT_View_Selector.getLineWithRelatedData / getOpportunityWithRelatedData (unchanged) | the query only |
| DMT_ViewController (data) | NEW getRecordWithRelatedData(Id recordId, String recordTypeDeveloperName) | calls the selector once per record per transaction, static cache; single source for view and snapshot |
| DMT_ViewController (data) | NEW loadDataForComponents(LineDataWrapper data, Set<String> components) (filled by point 6) | loads each extra data piece once if a component of the set needs it |
| DMT_ViewController (wrapper) | loadRelatedData | builds the full view wrapper (HPG callouts included); takes the record from getRecordWithRelatedData |
| DMT_ViewController (entry) | loadComponentsForView | orchestration only: items -> loadRelatedData -> loadDataForComponents -> renderers |
| Snapshot | updateTaskWithStatus | record from getRecordWithRelatedData; never loadRelatedData (its HPG callouts fail after DML: 'uncommitted work pending') |
Cache invalidation: a public DMT_ViewController.clearRecordCache(Set<Id>) called from DMT_Line_TriggerHandler after
update (ours); the Opportunity trigger is out of scope (ANS), so for an Opportunity the cache is only shared between
calls that do no Opportunity DML in between (to prove per entry point: Close Task, async creation; otherwise the caller
clears it). User 2026-12-18: the data methods stay in DMT_ViewController (no new service class, avoid big changes).

**5b - Tracked fields from that record (query 7 removed).** Add the missing child fields above to the selector so it is the
single source; updateTaskWithStatus reads the tracked values from the cached record. Guard test: for every tracked
component, every field of getTrackedFieldsByObject on the parent object and on each child relationship the selector
carries must be in the selector's result (fails the build when a renderer tracks a field the selector does not read:
'future error free').

**5c - Child sections.** A section whose relationship the selector already carries with every tracked field and the same
rows (no LIMIT / filter difference) reads the cached record's subquery; the others keep queryDirectChildSections. Point 15
QA fixes here: childRelationshipName builds the relationship map once per call (finding 3); direct tests of
queryDirectChildSections: rows, order and Ids per section, shared relationship, different orderBy fallback, path section,
parentId null, Limits.getQueries() (finding 1).

**5d - Per-transaction caches for the rest:** Task and Case by Id, approver by group, items by view Id (static maps in
DMT_ApprovalChangeStep_Selector, keyed by Id). The second Close Task snapshot and the N async creation snapshots reuse
them. The Task / Case caches are refreshed for Ids the caller just updated (Close Task updates the Task between the two
snapshots: getTaskById must not return the stale owner / DMT_ViewStatusAtClose__c).

**5e - Component set across the transaction's views.** The snapshot already resolves the components of each approver view
(resolveTrackedFieldsForItems, resolveChildSectionsForItems). Each component enters a transaction-wide set once; child
sections and data needs are resolved from that set once per record. Point 6 adds its data needs (sector-head task, MX
operational restrictions) to the same mechanism.

**5f - massive closure not refactored (user 2026-12-18), but it must stay unaffected.** Checked: DMT_Massive_Task_Closure_Service
runs SYNCHRONOUSLY from DMT_Massive_Task_Closure_Controller.confirmMassiveClosure (@AuraEnabled); only the callout freeze and
the document transfer are async. Its own queries are bulk (one per object / per section for all tasks), no
updateTaskWithStatus, no DMT_View_Selector. It SHARES with point 5: resolveTrackedFieldsForItems,
resolveChildSectionsForItems, resolveApproverViewId, DMT_TaskSnapshotService.buildSnapshotJson,
DMT_ApprovalChangeStep_Selector.getCasesByIds. Constraints: point 5 changes none of their contracts or outputs; 5d caches
only getTaskById / getCaseById, never getCasesByIds; the parity gate includes a massive closure snapshot of the same task
and view (the 4117 comparator compares snapshots from both paths, so both must produce the same JSON).

## 3. Anti-patterns in the code we touch (rule 4.3, to confirm)
1. Query 7 re-reads fields the selector already returned.
2. Queries 1-6 repeated per snapshot of the same Case in one transaction.
3. Dynamic queries 7 / 8 have no access mode (handler is without sharing: system mode); WITH SYSTEM_MODE when touched.
4. resolveApproverViewId returns null for Sanction Lines (no view field for them): reported, not changed.
5. Two snapshot builders (handler and massive closure service): left as is (user, 5f dropped).

## 4. Validation
- Step 0: snapshot JSON parity harness - for Close Task GTB06 (Opportunity), a Treasury and an Other Products Line Close
  Task, and a Passport Start creating several tasks: save today's DMT_ViewFieldStatusAtClose__c / DMT_AllFieldsInStatus__c
  / DMT_TrackedComponents__c (rolled back), compare after each sub-step: identical.
- Measurements (rolled back, Limits): Close Task GTB06 (53 today), Line Close Task, async creation with N tasks.
- Tests: DMT_ApprovalChangeStep_test, DMT_ApprovalChangeStep_HelperTest, DMT_ApprovalTemplate_ControllerTest,
  DMT_Passport_Helper_test, DMT_ViewController_Test (re-retrieve first: changed today by another session), the 4117 restart
  comparator tests (DMT_SnapshotChildComparatorTest), the guard test, direct queryDirectChildSections tests.
- 4117 restart framework: the snapshot is what restart compares against; parity of the JSON is the gate.
- Gate 5.2 of the master plan per sub-step; bbva-qa at the end; QA findings back to this plan + refuter.

## 5. Order
5a -> 5d -> 5b -> 5c -> 5e (then point 6). Each sub-step is a sub-ticket: its own deploy, gate, parity check and
measurement, split further when a step can break something on its own.
Scope reminder (user): the cache serves the task snapshots (Passport task creation, Close Task); view and version HTML
rendering keep their behaviour (same query, now read through getRecordWithRelatedData).

## 6. Refuter run on v1 (2026-12-18, Sonnet, ~131k tokens, 21 tool uses) - blockers checked by me
1. buildSnapshotJson stores the SObject it is given (DMT_TaskSnapshotService:53, serialize at :63): the full selector record
   (~70 Account fields, 10 child lists) would bloat it past the size limit -> overflowSections -> isTaskStale true -> mass
   reopen. Confirmed.
2. Selector reads TOLABEL(DMT_Exception_Pool__c) (DMT_View_Selector:196), a tracked field: label in the user's language vs
   the stored API value. Confirmed.
3. Selector clients subquery LIMIT 1; the opportunityClient snapshot section needs every row. Confirmed.
4. My missing-field list was wrong: OpportunityLineItem DMT_Line_Oneoffdeal__c / loan_purpose_desc__c ARE in the selector
   (:127, :131). Missing for real: 4 Risk Line Term fields, Product_Code_Value__c, Custom_Association_Client__c
   DMT_Amount__c, DMT_Term__c, DMT_FDAmount__c, DMT_DVPAmount__c.
5-11. ORDER BY irrelevant (Id-keyed compare); cached record mutated by loadComponentsForViewInternal (OLI remove) ->
   no cache on the view path; cache key must cover DMT_Opp_Id__c / Line_Id__c; Case update between Close Task snapshots
   unchecked (triggers/flows touching Opp/Line); createTask also has sync callers; statics do not cross batch execute()
   chunks; massive closure shares contracts (keep signatures; additive overloads only); selector caches must be
   invalidated at DML sites and test-resettable; no measurement of savings, heap or CPU; dynamic queries need
   WITH SYSTEM_MODE when touched; 5e undefined; 5b/5c not revertible once new-format snapshots are stored.
Conclusion: 5b/5c as planned are dropped (the snapshot keeps its own tracked-fields-only, plain-value reads). Possible v2:
5d (repeated reads across snapshots in one transaction) and query 3 replaced by the Case-level record the massive closure
already uses - only after measuring Close Task (Opp + Line) and Passport Start with per-query attribution.

## 7. Direction for v2 (2026-12-18, after the user asked for a per-task-transaction approach) - to confirm
Fact: Case creation (DMT_Passport_Handler.startCase -> startCaseInternal(..., true), DMT_BulkRequestService:512,
DMT_StartApprovalCasePayload) always defers the task snapshot: DMT_Passport_Helper.createTask enqueues one
DMT_TaskStatusSnapshotPayload per task; DMT_AsyncOrchestrator.flush runs >1 payload through DMT_AsyncBatchJob with batch
size 1 (DMT_AsyncOrchestrator:54), 1 payload through a Queueable -> one transaction per task snapshot ALREADY. No
cross-snapshot repetition exists at creation.
The only 2-snapshot transaction is Close Task (DMT_ApprovalValidation_Service ~182 closing task, ~206 new task, both sync).
v2 proposal: closing task snapshot stays synchronous (state at approval); the NEW task's snapshot is deferred through
DMT_TaskStatusSnapshotPayload like creation; same for the other sync createTask callers (DMT_TaskManager,
DMT_TaskApprovalFlowService, DMT_ApprovalTemplate_Controller). Snapshot code and JSON unchanged; no cache; massive closure
untouched. To prove: nothing in Close Task reads the new task's snapshot afterwards; measured saving.
Point 6 no longer depends on point 5 (rendering = one view per transaction; gate by the view's component set).
