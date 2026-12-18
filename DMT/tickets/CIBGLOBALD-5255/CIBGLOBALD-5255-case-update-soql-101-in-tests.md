# CIBGLOBALD-5255 - SOQL 101 in DMT_Case_Steps_Controller_Test (Case After Trigger Flow)

Found 2026-12-18 while fixing the release build of CIBGLOBALD-5228. Input for 5255: one more place where one Case
update costs too many queries.

## The failure

`DMT_Case_Steps_Controller_Test.testProcessStartNextCaseApprovalLineHappyPath`:
`Update failed ... Case After Trigger Flow process failed ... System.LimitException: Too many SOQL queries: 101`
at `update newCase` (test line 994).

## When it fails (DMTPRE2 ApexTestResult, 10-18 Dec)

| Run | Result |
|---|---|
| Nightly runs 10, 11, 14, 15, 16, 17, 18 Dec (async test runs) | Pass, every night |
| Deploy validation 0AfKK00000Bn7hd0AB, 17 Dec 15:08 (5228 package) | Fail |
| Deploy validation 0AfKK00000Bn7hs0AB, 17 Dec 15:28 (DMT_FeaturesController, DMT_Features_Selector) | Fail |
| Deploy validation 0AfKK00000Bn7i70AB, 17 Dec 15:50 (Other Products / currencies package) | Fail |
| Dry run 0AfKK00000Bn7j50AB, 17 Dec 16:50 (test with the 5228 fix below) | Pass |

It fails only inside deploy validations, whatever the package contains. So the package code is not what adds the
queries: the test is right at the limit, and the validation context pushes it over.

## Measured in DMT_TCM_DEV (debug log of a synchronous run, 2026-12-18)

- **Setup in the test method, before `update newCase`: about 19 SOQL.** These come from the triggers and flows of the
  inserts: Account, Line (BeforeCreateLine / AfterCreateLine flows, Passport trigger, DMT_AssignParticipantsByUO),
  Passport and Case (Case After Trigger Flow -> DMT_CreateTeamMemberCase, Task triggers).
- **`update newCase` and what it fires: about 34 SOQL.**

| Queries | Source |
|---|---|
| 12 | DMT_CreateTeamMemberCase: 6 queries (Case, Group, DMT_Approver__c, DMT_Approver_Member__c, DMT_Line__c, DMT_TeamMember__c), run twice in the same update |
| 8 | dmt_line_trigger: the Case flow updates the Line; one query each for Passport__c, Profile, DMT_Risk_Line_Term__c, DMT_Line_Product_Item__c, Product2, DMT_Consolidated_Line__c, Custom_Association_Client__c, Custom_Association__c |
| 6 | SER_Case_TRIGGER (not DMT): User x3, RecordType, DMT_Line__c, PermissionSetAssignment |
| 4 | DMT_Case_Steps_Controller.startNextCaseApproval: Task, Passport__c, Case, DMT_Approver__c |
| 4 | DMT_AsyncQueueJob (the flushed payload, run at stopTest) |

- **What else counts in the same context.** In this synchronous run, the method's SOQL counter already stood at 51 when
  the method started. That is close to the 53 SOQL of the class's `@TestSetup` (`makeData`). By the time of
  `update newCase` (before the fix) it had reached 70. That leaves about 30 queries for the update chain, which needs
  about 34 in DEV (and DMTPRE2 runs more automation). The result is 101.
- **Why nightly runs pass.** They are async test runs, and the counter does not carry the 51 there. Deploy
  validations behave like the synchronous run. This is inferred from the pass/fail pattern above plus this log; it is
  not confirmed by Salesforce documentation.

## What 5228 changed (test only)

`Test.startTest()` was moved above `update newCase`, so the update and its flows get their own limits. DEV now shows
28 SOQL after startTest. It passed in the DMTPRE2 dry run 0AfKK00000Bn7j50AB.

## For 5255

- **DMT_CreateTeamMemberCase runs twice per Case update, at 6 queries each.** Both runs ask the same questions, so
  caching them in the transaction, or running the action once, saves 6 queries per Case update.
- **A Case update also updates its Line.** That fires the whole dmt_line_trigger query set (8), whose results the
  Case update does not need. Worth checking which of the 8 queries the Line update triggered by the Case actually
  needs.
- **SER_Case_TRIGGER spends 6 queries per Case update (3 of them on User).** It is another team's code, so any change
  there needs an ANS review.
- **`makeData` of DMT_Case_Steps_Controller_Test spends 53 SOQL.** Any test in this class that does setup DML and then
  fires the Case flows outside startTest/stopTest is close to 100 in validations.

Log analysed: debug log 07LgN0000097fxMUAQ (DEV, user Bruno Rodriguez, 2026-12-18 07:25 UTC), run of
`testProcessStartNextCaseApprovalLineHappyPath` and `testAsyncQueueJob_dispatchesEveryStartApprovalCasePayload`.
