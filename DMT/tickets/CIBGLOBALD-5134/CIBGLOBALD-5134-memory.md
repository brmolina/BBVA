---
name: cibglobald-5134
description: "DMT Approvers Admin (Flow DMT_Approvers_Admin_Screen + DMT_CreateTeamMemberApprover) hits 50k rows; orphan + duplicate Participants; investigation done, questions asked"
metadata:
  node_type: memory
  type: project
  originSessionId: 6d21f12f-b92f-4793-9504-282d0f034003
  modified: 2026-11-30T17:06:28.539Z
---

Branch `5134` (created from main 2026-11-27). Ticket folder `DMT/tickets/CIBGLOBALD-5134/` (package.xml, org-original baseline from DEV 2026-11-27).

**Ticket:** optimise the Team Member query in DMT_CreateTeamMemberApprover (50,000 query rows limit), stop orphan Participants (no Line, no Opp), unify create/update to avoid duplicates (same user + same Line/Opp with Read and Edit), keep functional behaviour. Review Flow DMT_Approvers_Admin_Screen too.

**Findings (verified in org 2026-11-27):**
- ROOT CAUSE 50k: class builds `casesWithLines.values()` from ALL Cases owned by the queue (no status filter); Opportunity Cases have DMT_Line__c null, so the list holds null and `Line__c IN :ids` (DMT_TeamMember_Selector.getTeamMemberLinesBaseInCaseLines) returns EVERY Team Member with Line__c null (all Opp participants + orphans). Proven with anonymous Apex in DEV: list {null} -> 2587 rows. DMTPRE2: 9067 such rows per run.
- Class handles only Line Cases; Opp Cases ignored (no Opp participants added/removed by the admin flow).
- New members always AccessLevel Read / role approver, no DMT_ApprovalEdit__c; Name from DMT_User__r.Name is null (Flow Get Records cannot return relationship fields).
- Inactive users not filtered (DMT_CreateTeamMemberCase filters DMT_User__r.IsActive).
- Lines with zero team members skipped (`if (!teamMembersLineMapUser.isEmpty())`).
- Logging via DES_Exception_Utils.logException (anti-pattern); catch cannot catch LimitException anyway.
- Orphans: DMT_TeamMember__c.Line__c and Opportunity__c are Lookup with deleteConstraint SetNull. DEV 93 orphans / 5915; PRE2 646 / 18033. No trigger on DMT_TeamMember__c. DMT_DeleteGodLines flow deletes participants (local copy, verify in org); DMT_DeleteOpportunity flow apparently not.
- Duplicates (GROUP BY rel, User__c HAVING >1): DEV Line 73 groups/188 extra, Opp 98/185; PRE2 Line 790/1559, Opp 624/1124.
- DMT_CreateTeamMemberCase: one Queueable per Case, check-then-insert, no lock -> concurrent duplicates when several Cases of the same Line/Opp start together. Only updates when sanctionEdit.
- ~35 non-test classes + ~15 flows write DMT_TeamMember__c (local grep, partial).

**User answers 2026-11-27:** Q1 env unknown; Q2-Q4 (which Cases count, Opp Participants in admin flow, access level) -> ask Diego; Q5 deep research of all writers + centralisation options with pros/cons/tech debt; Q6 cleanup YES as manual pre/post deploy step, and orphans must not affect performance; Q7 YES trigger to delete Participants on Line/Opp delete; Q8 Flow in scope: fix or deprecate for LWC.

**Deep research (org, 2026-11-27):**
- Apex writers (org bodies): DMT_CreateTeamMemberApprover, DMT_CreateTeamMemberCase, DMT_AssignParticipantsByUO (GOOD: buildKey(record,user) + Read->Edit upgrade), DMT_BulkImportOuParticipantsBatch (GOOD: memberKey, Line only), DMT_cloneParticipantForLineFromFlow (dedupe by user only, first wins, 2 separate inserts), DMT_RenewLineService, DMT_OpportunityCloneUtil (delete + insert), DMT_OpportunityDeleteUtil (deletes participants passed by Flow DMT_DeleteOpportunity).
- Flow writers: AfterCreateLine + AfterCreateOpportunity (coverage team loops over clients x client team, no key check -> up to 30 copies in one transaction), DMT_CreateLineFROMOppFeature, DMT_CreateLineFromOPPApproval (inactive), Case_After_Trigger_Flow (calls DMT_CreateTeamMemberCase twice), DMT_After_Task_Trigger (updates AccessLevel/ApprovalEdit), DMT_DeleteGodLines (deletes participants). Sharing: AfterTriggerLineShare / DeleteTriggerLineShare on DMT_TeamMember__c; DMT_TeamMemberSharingBatch (LAST_WEEK filter).
- PRE2 analysis: 95% of duplicate groups created within 10 s (same transaction / concurrent queueables). Line: approver+approver 447, coverage 179 (+27 groups x30), access Edit+Read 363. Opp: coverage 325, approver 265. Orphans 646, 645 modified after creation (SetNull on parent delete); 167 rows of inactive users.
- dmt_line_trigger has no delete events (ours, can add). Opportunity trigger is the shared Global Desktop trigger (not DMT_ -> ANS if modified); on delete Trigger.new is null so rtDevName is null and the DMT branch is never reached.
- Flow member editor = OmniStudio FlexCard adminMemberApprover (LWC cfAdminMemberApprover, Cavir). GroupMember actions InvokeGroupMemberAction / InvokeGroupMemberDeletion (no prefix, Eduardo 2025) callout=true -> separate transaction; Flow deletes and recreates all GroupMembers on each save.
- Approvers screen chain VERIFIED LIVE in DEV and PRE2 (2026-11-27, user thought FlexCard deprecated): DMT Configuration app page (FlexiPage Approvers_Management) tab Approvers -> Flow DMT_Approvers_Admin_Screen v4 -> FlexCard adminMemberApprover v24 (cfAdminMemberApprover) -> IP Approver_ApproverViewConfigurations (load) + IP ApproverAdmin_members v10 (Save: deletes ALL DMT_Approver_Member__c of the Approver and recreates via DataRaptor DmtDpApproverMember). Not migrated. User: FlexCards still in use should be migrated -> option B in the Diego draft.
- Draft for Diego: DMT/tickets/CIBGLOBALD-5134/CIBGLOBALD-5134-question-diego-1.txt.

**Diego's answers (2026-11-30):**
- P1 query fix: do it as proposed.
- P2 orphans: trigger on delete (Line + Opportunity), notify ANS for Opportunity; check whether an Opp on-delete trigger exists. CHECKED 2026-11-30 both orgs: only trigger `Opportunity` (shared) has before/after delete, but delete code only covers non-DMT opps (checkDeletePermission, checkLogicForDeletingPricingOpportunity); the DMT branch is never reached on delete (rtDevName from Trigger.new). No before-delete Flow on Opportunity or Line. dmt_line_trigger has no delete events. Opportunity trigger body differs DEV vs PRE2 (other devs changing it now: collision risk). Use BEFORE delete (after delete, SetNull has already cleared the lookup).
- P3 duplicates: record+user key should already exist; if missing or wrong, add it as the simplest, lowest-risk way (= Option 1 reading, to confirm).
- P4 cleanup: Diego does it himself (he has deleted them); no batch, no manual step.
- NOT answered: P5 screen (A keep Flow+FlexCard / B LWC), functional a (which Cases count), b (Opp participants in admin), c (access level), d (env of error).

**Diego's 2nd answers (2026-11-30):** 1 screen: do not touch (unless it generates duplicates; it does not: Participants duplicates come from Apex. PRE2 has 9 duplicate DMT_Approver_Member__c, all one user 'DMT Negocio Local' x 9 approvers created at the same instant 2026-11-17 10:34:30 = bulk load, not the screen). 2 Opportunity trigger: go, ask ANS permission. 3 any DMT Case (open or closed) so a user added to an approver sees past Lines AND Opportunities -> admin now also creates Opp Participants. PRE2: all 475 Cases are RecordType Approval, always queue-owned even Finished. 4 misread (thought screen permissions) -> leave as is. 5 (access level) not understood -> rephrased. 6 key yes. 7 Diego cleans everything (orphans + duplicates).
- Follow-up sent as DMT/tickets/CIBGLOBALD-5134/CIBGLOBALD-5134-question-diego-2.txt: (1) keep Read, never downgrade Edit/All; (2) removal deletes only Team_Role approver + Read rows, skip if user still in another approver with a Case on that record.

**Diego's 3rd answers (2026-11-30):** (1) always Read only for admin-created Participants (never downgrade existing). (2) removal stays as today (delete the user's Participants on those records except AccessLevel All), now also for Opportunities. ALL DOUBTS CLOSED.

**Implementation (DEPLOYED to DMT_TCM_DEV 2026-11-30, org == local verified):**
- DMT_TeamMember_Selector: getTeamMemberLinesBaseInCaseLines replaced by getTeamMembersByRecordsAndUsers(lineIds, oppIds, userIds).
- DMT_CreateTeamMemberApprover: Approval-RT Cases of the queue (open/closed), Line + Opp ids without nulls, record+user key, Read approver rows only where none, removal deletes all non-All rows of the key (Lines + Opps), DMT_LogExceptionPayload.
- DMT_CreateTeamMemberCase: lockParentRecords (FOR UPDATE Line then Opp; QueryException logged, carries on).
- DMT_TeamMember_Service (new) + _Test (new): deletes Participants of deleted Lines / DMT Opps (keeps rows still linked to the other parent), Database.delete allOrNone false, logDeleteFailures.
- dmt_line_trigger: + before delete -> DMT_Line_TriggerHandler.beforeDelete.
- Opportunity trigger: USER RULE (angry 2026-11-30): DMT code ONLY inside the DMT chunk, via DMT_OpportunityTriggerHandler. Done: rtDevName falls back to Trigger.old[0] only in before delete (after delete/KPI unchanged); DMT before chunk `else if (Trigger.isDelete) Dmt_HandlerOpp.deleteParticipantsOfDeletedOpportunities(Trigger.old)`. ANS draft needed at wrap-up (shared trigger).
- Tests: Approver_Test (Assert class + new add/remove test), Service_Test 3 methods; all pass. DMT_OpportunityTriggerHandler_Test has 6 failures pre-existing since 2026-11-26 (preview/restart, not ours).
- Deploy note: Opportunity trigger only 63% from these tests -> package deployed NoTestRun, tests run after.

**DEV tests 2026-11-30 (all PASS):** CLI rolled-back script on Spain Groups queue (105 Lines/100 Opps): add -> 1 Read row per record, second save 0 dup, remove -> 0; Opp + Line delete -> orphans unchanged (93). Playwright GRM_CIB_Europe_France: add DMT Soporte Funcional -> 7 Read rows + GroupMember; remove -> 0 rows, GroupMember gone, approver restored (2 members). Concurrency TO BE: 9 Queueables same Line and 3 on same Case -> 1 row per user. AS IS (PRE2 read-only): 550 approver dup groups on Lines, 446 within 10 s; e.g. Line a5uKK000000LXWTYA4 has ONE Case yet x2 rows same second (Case_After_Trigger_Flow calls the class twice). 50k (PRE2 read-only): old query 9,219-12,660 rows per save (9,159 null-Line rows), new 268-3,160. First save per approver backfills missing rows (PRE2 max 371, DEV Spain Groups 2,178 -> 4,997 DML rows / 2.9 s CPU). Evidence PNGs in ticket folder (never commit). Name of admin-created rows = record Id (pre-existing: Flow sends no DMT_User__r.Name).

**2026-11-30 later:** user asked to filter inactive users -> DMT_CreateTeamMemberApprover now queries User (Id IN created members AND IsActive, inline, no User selector with a test class exists: DMT_User_Selector has none) and takes the Participant Name from it (fixes Name = record Id). Removal unchanged (all old members). Test: exception test now forces NPE with null list; new inactiveApproverGetsNoParticipantTest. Deployed DEV RunSpecifiedTests Succeeded 4/4; rolled-back DEV run OK (active rows named, inactive 0).
- Draft to Diego (question-diego-3.txt): coverage-team duplicates from Flows AfterCreateLine/AfterCreateOpportunity. PRE2: Lines 209 groups/965 extra (27 with 10+), Opps 355/849 (16 with 10+), typical 30 copies same second (one Opp 60), always 2 users. Options A fix Flows / B Apex invocable with record+user key (proposed). Waiting for answer.
- Point 7 (oldMapDeleteOppsNoDMT always empty -> checkDeletePermission / checkLogicForDeletingPricingOpportunity never run for non-DMT opps) explained to user; not ours, fixing turns on a check that never ran -> other team + ANS.

- USER RULE (angry 2026-11-30): DMT_Line_TriggerHandler only dispatches to DMT_Line_Helper; never call a service from the handler. Fixed: handler.beforeDelete -> new DMT_Line_Helper().deleteParticipantsOfDeletedLines -> DMT_TeamMember_Service. DMT_Line_Helper added to package (baseline in org-original/classes). Deployed NoTestRun (Succeeded). Tests: Service_Test + TriggerHandler_Test pass; DMT_Line_Helper_test 2 failures not ours (Fernando's createConsolidatedLine L703 reads DMT_CSA_Contract_Waiver__c not queried). Coverage: TriggerHandler 100, Service 94, Line_Helper 73.
- Singleton question: DMT_Line_Helper caches are all private static (transaction-wide), so new instance per context re-queries nothing; only instance members are 2 final String constants.

- Coverage-team duplicates ROOT CAUSE (PRE2, read-only): client team DES_BBVA_Management_team__c has the same user 30 times on one client (ADRIANA MARIA MONTANA GARCIA on VOLKSWAGEN, CARINA ZAPPAROLI BARBARA on RENAULT); Flows AfterCreateLine/AfterCreateOpportunity (insert only) create one Participant per client team row with no user dedupe; Opp Flow also adds CIB Global NBC approver members to the same list. DIEGO DECISION 2026-11-30: do not touch (in production the client team will not have duplicates). Closed, out of scope; do not raise again. Flows retrieved locally (not ours, not in package, do not stage).

- USER_MODE removed (user asked 2026-11-30): approver admin runs in the screen Flow as the user saving it, and DMTPRE2 shows standard users (Francisco, Fernando, Luis) use it -> USER_MODE would hide Cases/Participants not shared with them. Case + User queries in DMT_CreateTeamMemberApprover now system mode (class without sharing). Participants query moved to DMT_TeamMember_Service.getTeamMembersByRecordsAndUsers (without sharing, no USER_MODE; a with sharing selector still applies sharing). DMT_TeamMember_Selector restored to original org version (old getTeamMemberLinesBaseInCaseLines stays, unused; removing dropped selector coverage to 50%) and REMOVED from package; DEV redeployed with original. Deploys Succeeded (7/7); rolled-back DEV check OK.
- CORRECTION (user 2026-11-30: never leave a dead method behind): DMT_TeamMember_Selector now keeps only getTeamMemberLines (used by DMT_CreateTeamMemberCase, the only dependent per MetadataComponentDependency); removed getTeamMemberLinesBaseInCaseLines + getTeamMemberLinesApprover (no callers DEV/PRE2). Back in package, AFTER DMT_CreateTeamMemberApprover (old approver in PRE2 calls the removed method). Deployed DEV with DMT_CreateTeamMemberCase_test: Succeeded 5/5.
- LAYERING (user 2026-11-30): all data reads go through selectors. DMT_TeamMember_Selector now without sharing (getTeamMemberLines keeps WITH USER_MODE = same behaviour) with getTeamMembersByRecordsAndUsers + getTeamMembersOrphanedByDelete (system mode); DMT_TeamMember_Service has no SOQL, calls the selector; approver calls DMT_TeamMember_Selector + DMT_User_Selector.getActiveUsersByIds (new). New DMT_User_Selector_Test (3 methods, selector had no test). Deployed DEV Succeeded 15/15. Case query in approver still inline (pre-existing, not moved).
- Permission sets (DEV, deployed Succeeded, verified SetupEntityAccess): DMT_TeamMember_Service added to ConsultationIT, DMT_Access, DMT_CommercialActivity (same as DMT_TeamMember_Selector). ConsultationIT is cross-team -> mention in ANS draft. In package.
- Pre-existing, not changed: DMT_CreateTeamMemberCase (Queueable, without sharing) has 5 queries WITH USER_MODE.

**Status:** dev + DEV tests done; Diego questions all closed; next: wrap-up when user stages (staging list, commit msg, note, ANS draft for Opportunity trigger) on Flow duplicates; then wrap-up (staging list, commit msg, note, ANS draft).

## 2026-12-01 - explicit system mode everywhere in the ticket chain (deployed DEV, Succeeded)
- Every SOQL/DML we touch declares mode: Approver (Case query WITH SYSTEM_MODE, insert/delete as system), TeamMember_Selector (all 3 queries incl. getTeamMemberLines -> SYSTEM_MODE), Service (AccessLevel.SYSTEM_MODE), User_Selector.getActiveUsersByIds, CreateTeamMemberCase (5 USER_MODE -> SYSTEM_MODE, 2 update + 1 insert as system, lock queries).
- Why CreateTeamMemberCase: Queueable runs as the user who started the Case; USER_MODE applied that user's CRUD/FLS -> Participant creation could fail. DMT_TeamMember__c is Public Read/Write (DEV and PRE2), Case Private.
- Sharing keyword: all ticket classes without sharing except DMT_Line_Helper (with sharing, Fernando) - fine, it only delegates to the without-sharing service.
- DMT_User_Selector getLoginUser/getCustomPermission/getSetupEntityAccess left as is (not in the ticket flow).
- Permission sets removed from the ticket package (user staged the classAccess line himself).
- 2026-12-01 FLUSH: one DMT_AsyncOrchestrator.flush per transaction at the end of the context. Service only enqueues; flush at end of DMT_Line_TriggerHandler.beforeDelete and DMT_OpportunityTriggerHandler.deleteParticipantsOfDeletedOpportunities; CreateTeamMemberCase: flushes removed from processCase catch + lockParentRecords, one flush at end of execute() and after the createTeamMemberCase loop. Approver keeps its single flush in the catch. Deployed NoTestRun Succeeded; 35/35 tests pass; new flush lines covered. Manual test plan given (approver GRM_CIB_Europe_France, user DMT Soporte Funcional, expect 7 rows).
