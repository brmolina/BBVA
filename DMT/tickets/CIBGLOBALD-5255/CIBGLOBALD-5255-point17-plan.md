# CIBGLOBALD-5255 - point 17: HPG baseline freeze only for components that are compared (mini-plan v1, 2026-12-18)

## Origin
- DMTPRE2 and the work repo: DMT_ApprovalChangeStep_Handler.updateTaskWithStatus enqueues DMT_CalloutTrackableFreezePayload
  (CIBGLOBALD-4117 block, after the snapshot DML, then DMT_AsyncOrchestrator.flush()) for every tracked callout-trackable
  component. DEV lost the block around 11-20 (not 4872/5023/5255: absent in 5023-org-original and in
  4872-org-before-soql101-2026-12-15). DMT_Massive_Task_Closure_Service still enqueues it in DEV.
- User (2026-12-18): restore it, but freeze only when the component does not always reopen (DMT_Always_Reopen__c).
- Facts (DEV factory + CMDT, both orgs): 16 callout-trackable components; the 15 NBC / GTB ones have DMT_Always_Reopen__c
  in DEV and DMTPRE2; 'Client' (DMT_ClientRenderer, HPG via DMT_OpportunityClientRenderer / Default / Other) is not
  flagged (4 active items: Opportunity, Line, Line_Sanction, Line_Treasury).
- The flag only applies to APPROVAL Cases (DMT_ApprovalChangeStep_Helper.hasAlwaysReopenComponentFrozen checks
  Case.DMT_Passport_Sanction__c). Passport and readytoclose Cases compare fields, HPG values included, so their NBC
  components still need the frozen baseline. The rule is therefore 'skip the freeze when the component always reopens
  FOR THIS CASE', not 'skip when flagged'.

## Change
1. DMT_ApprovalChangeStep_Helper: one public method for the rule, used by the gate and by both freeze paths (rule 4.2):
   `public static Boolean alwaysReopensForCase(String caseType, String snapshotSectionKey, String componentName)` =
   caseType is approval AND alwaysReopenComponents(snapshotSectionKey) contains componentName (getAll(), no SOQL, cached).
   hasAlwaysReopenComponentFrozen calls it in its loop (same behaviour).
2. DMT_ApprovalChangeStep_Handler.updateTaskWithStatus: the 4117 block back where it was (after the snapshot DML),
   unchanged lines (they are in the work repo: nothing to stage), plus in its condition
   `&& !DMT_ApprovalChangeStep_Helper.alwaysReopensForCase(relatedCase.DMT_Passport_Sanction__c, <section key of the Case>, componentName)`.
   Section key from relatedCase.DMT_LineOpportunity__c ('line' / 'opportunity', the keys the Helper uses; check how the
   gate derives it and reuse that).
3. DMT_Massive_Task_Closure_Service: same condition in its calloutComponents loop (Case from caseMap, already queried).
4. Marker: `CIBGLOBALD-5255 - Enhancement fix to existing process:` (outside the SOQL scope, user-approved).

## Result
- Approval Case: NBC / GTB components no longer enqueue a freeze (no HPG callout, no async job); 'Client' is frozen as in
  DMTPRE2. Passport / readytoclose Cases: every callout-trackable component frozen as in DMTPRE2.
- No new SOQL (custom metadata getAll, Case fields already queried). Fewer async jobs and HPG callouts on approval closes.

## Tests
- DMT_ApprovalChangeStep_HelperTest: alwaysReopensForCase true only for approval + flagged component (set
  alwaysReopenComponentsBySection, @TestVisible); false for readytoclose / passport and for an unflagged component.
- updateTaskWithStatus and the massive closure: an approval Case whose view has a flagged and an unflagged callout
  component enqueues the freeze only for the unflagged one; a readytoclose Case enqueues both. How to observe the
  enqueued payloads: read DMT_AsyncOrchestrator before writing the test (pending payload list / Test.stopTest + the
  payload's effect on DMT_TaskStatusWhenCompleted__c calloutTrackedValues with the HPG mock).
- Existing DMT_ApprovalChangeStep_test, _HelperTest, DMT_Massive_Task_Closure_Service_Test still pass.

## To check before implementing
- LastModified of Helper, Handler, Massive closure in DEV; DMTPRE2 versions of Helper and Massive closure (the 5023 code
  must be the same in both).
- DMT_Massive_Task_Closure_Service_Test compiles in DEV (5023 memory: it did not compile after the 11-24 factory refactor).

## Staging
- Handler: only the condition line (the block is already in the work repo). Helper: new method + the call in
  hasAlwaysReopenComponentFrozen. Massive closure: the condition line. Tests.
