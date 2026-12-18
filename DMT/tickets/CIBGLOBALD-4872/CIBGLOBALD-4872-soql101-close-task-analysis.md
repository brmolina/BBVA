# Too many SOQL queries: 101 when closing an Opportunity approval Task (analysis, to move to Diego's bug ticket)

Reported: Opportunity VOLKSWAGEN 2026 (006gN00000AbJE1QAN, GTB, Approval), next step OP14 - OPTIONAL (Test Opp).
Error: `System.LimitException: Too many SOQL queries: 101` at `DMT_CloseWonNotificationService.sendTaskAssignedOppNotifications` line 1127, from `Trigger.Task` line 44.

## What the stack trace means
Line 1127 is the FIRST query of `sendTaskAssignedOppNotifications`. The transaction had already used 100 queries
before the Task trigger reached it, so the notification service is where the limit is hit, not what uses it.

## Action that fails
Close Task with a selected next step (`DMT_ApprovalTemplate_Controller.executeCloseTask` ->
`DMT_TaskApprovalFlowService.executeCloseTaskFlow`). One transaction does 4 Task DMLs, each running the whole
Task trigger (plus a workflow field update that runs it again):
1. updateValuesToTask (update current Task)
2. completeCurrentTask (update current Task)
3. createNewTask (insert next Task -> Task after insert -> notification service)
4. updateNewTaskStatus (update new Task)

## Measured (DEV, same action on Case 07185463 / Opportunity GTB06 15122026, step OP14, approver 9; rolled back)
57 of 100 queries. By method:

| Queries | Method | Why |
|---|---|---|
| 8 | DMT_ApprovalChangeStep_Handler.queryDirectChildSections | one query PER child section of the approver's view, run twice (steps 2 and 4) |
| 2 x 7 | DMT_ApprovalChangeStep_Selector / DMT_View_Selector / updateTaskWithStatus | same Task, Case, Opportunity, Group, Approver, Items and Opportunity fields queried again for steps 2 and 4 |
| 8 | ActivitiesUtils.updateLineFromTask | 2-3 single-record queries (Task, User by Id, Case by Id) on every Task trigger run |
| 3 | DTM_Task_Helper.buildTaskEvents | Case by Id on every Task trigger run |
| 9 | DMT_CloseWonNotificationService (Task after insert) | incl. isOwnerOrParticipantOfOpp: one DMT_TeamMember__c query PER subscriber of the queue |
| ~8 | Flows and packaged code | not itemized in the log |

## Why VOLKSWAGEN goes over 100 and this Opportunity does not
Two queries sit inside loops whose size depends on data:
- `queryDirectChildSections` (CIBGLOBALD-4117): one query per child section configured in the approver's view
  (DMT_Items__c of the approver group's view), and it runs twice per close. A view with more sections adds 2
  queries per section.
- `isOwnerOrParticipantOfOpp` / `isOwnerOrParticipantOfLine`: one query per user who is member of the Task's queue
  AND subscribed to Task_Assigned for the client.
To confirm on VOLKSWAGEN: the approver chosen for OP14 (its group's view section count) and the subscribers of
that client in that queue.

## Proposed fixes (largest saving first)
1. DMT_ApprovalChangeStep_Handler (ours, CIBGLOBALD-4117): cache per transaction what updateTaskWithStatus reads
   for the same Case/Opportunity/approver group, so step 4 reuses step 2 (saves ~11 per close); and read the child
   sections in ONE query with relationship subqueries on the parent instead of one query per section (N -> 1,
   removes the data-dependent growth).
2. DMT_TaskApprovalFlowService: merge steps 1 and 2 into one update, and insert the new Task with its final status
   (no step 4): 4 Task DMLs -> 2, removes two full Task trigger runs (~20 queries).
3. DMT_CloseWonNotificationService (Jorge): query DMT_TeamMember__c once for all subscribers and records before the
   loop (Line and Opportunity versions): N -> 1.
4. ActivitiesUtils.updateLineFromTask, DTM_Task_Helper.buildTaskEvents (not DMT: ANS): bulk the single-record
   queries; lower priority.

## Done 2026-12-15 (marker ************************FRANCISCO, to be replaced by the real ticket code)
- Fix 1 implemented in DMT_ApprovalChangeStep_Handler.queryDirectChildSections only: sections whose lookup is a
  child relationship of the parent are read as subqueries of ONE parent query; path sections keep their own query;
  WITH SYSTEM_MODE added. DEV deploy 0AfgN000003oWhJSAU, tests 79/80 (the failure,
  DMT_ApprovalTemplate_ControllerTest.testConfiguredTAFieldIgnoresOtherTaskId, already fails in DEV without the
  change), Handler coverage 91%, org == local.
- DMT_ApprovalChangeStep_test: DMTPRE2 version taken (DEV copy no longer compiled after the factory refactor).
- Measured, rolled back: GTB06 close 57 -> 53 (sections 8 -> 4). VOLKSWAGEN close (Case and task reopened inside the
  rolled-back script, step 981, approver 9): 49.
- Fix 2 (link the snapshot in the completing Task update) tried and reverted: 0 queries saved.
- The subscriber loop is not the multiplier in DEV: VOLKSWAGEN has no client subscriptions, only 2 global Task_Assigned.
- The failing transaction was run by Francisco López Ruiz around 15:17 UTC (he created Task 00TgN00000AnpEvUAJ);
  no debug log exists for it. Next: trace flag on his user and the same click, to see the remaining gap.

## Reproduction (DEV, no data kept)
Anonymous Apex through Tooling REST executeAnonymous (logs with the user's trace flag), ending in a forced error so
the whole transaction is rolled back:
`DMT_ApprovalTemplate_Controller.executeCloseTask('500gN00000G879aQAB', '00TgN00000AnlxiUAB', '981', '9');`
then `System.debug(Limits.getQueries());` then `Integer x = 1 / 0;`

## Repro on VOLKSWAGEN 2026-12-15 (rolled back)
- Stage Draft->Proposal: 9 queries, Proposal->Approval: 9; neither creates a Case (the Case came from the Passport Start, DMT_Passport_Handler.startCase).
- Close Task of the task Francisco closed (Risk Approval - Local, approver 9) with OP14 + approver 9: 49, with the Opportunity in Proposal or Approval.
- Code changed in DEV after his click at 15:17 UTC: six DMT_GTB_Local_* renderers (Jorge, 15:19-15:21), DMT_OpportunityTriggerHandler (15:22), Opportunity trigger (15:26), DMT_OpportunityLineItemHandler (15:20) (Fernando). The 101 cannot be reproduced with the current code.
