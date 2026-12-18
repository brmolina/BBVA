# CIBGLOBALD-5255 - Point 6 (M4): renderer queries into DMT_ViewController - mini-plan

Status: plan v4 (2026-12-18) after refuter run 2 (section 8). Waiting for the user: refuter run 3 or implement.
 Rulebook 3.8: renderHtml takes everything from its data parameter; every data collection
lives in DMT_ViewController (wrapper built once). Facts read in DEV on 2026-12-18 (classes retrieved to the scratchpad,
Tooling bodies of all 486 DMT classes scanned).

## 1. What queries inside renderHtml today

| Renderer | Query (inside renderHtml -> new OppClientData(data)) | When it runs |
|---|---|---|
| DMT_NBC_OppClientRenderer_GTB, _GTB_Local, _IBF (same copied code in the 3) | Q1 getApproverGroupDeveloperName: `SELECT DMT_Group__c FROM DMT_Approver__c WHERE Id = :sectorHeadApproverId LIMIT 1` | oppClient.DMT_Sector_Head_LKP__c not blank |
| same | Q2 getLatestCompletedApprovalTaskForGroup: latest Task (DMT_Step_Approval, Completed) on any Case of the Opportunity (`Case.Opportunity_Id__c`), owner = the Group with that DeveloperName, ORDER BY DMT_Completed_Date_Time__c DESC, CompletedDateTime DESC, CreatedDate DESC LIMIT 1; reads DMT_Step_Result__c + DMT_Task_Type__r Yes/No/NA flags | Q1 returned a group |
| DMT_TreasuryProductsRenderer_MX | Q3 `DMT_OperationalRestrictionsTRSR__mdt WHERE Entific__c = 'MX' AND isActive__c = true ORDER BY OrderRestriction__c ASC` | data.lineProductList not empty |

Out of scope (allowed by rule 3.8): IBF / GTB fetchLiveTrackedValues queries (trigger/async compare of live values).

Callers: the 3 NBC renderers are reached only through the delegating client renderers DMT_NBC_ClientRenderer (GTB / IBF),
DMT_GTB_Global_ClientRenderer (GTB), DMT_GTB_Local_ClientRenderer (GTB_Local): one client component per view, so one
NBC render per view build. Every wrapper comes from DMT_ViewController.loadRelatedData (no other class calls it), so
data loaded there reaches every render path (view, PDF, version snapshot via loadComponentsForView).

## 2. Design

**6a - Approver group from the existing Opportunity query (Q1 -> 0 SOQL).**
DMT_View_Selector.getOpportunityWithRelatedData: add `DMT_Sector_Head_LKP__r.DMT_Group__c` to the
DMT_MDE_Opportunities_Clients__r subquery (it already has DMT_Sector_Head_LKP__c, DMT_Sector_Head_LKP__r.Name).
Other callers of that method (DMT_ApprovalChangeStep_Handler, DMT_ApprovalChangeStep_Selector, DMT_Profitability_utils)
only get one more field. The query has no access mode today (class without sharing = system mode): add WITH SYSTEM_MODE
(rule 5.3, same behaviour).

**6b / 6c - Data needs declared by the active renderer, loaded once by DMT_ViewController.**
- New interface DMT_DataRequirementRenderer { Set<String> getDataRequirements(DMT_ViewController.LineDataWrapper data); }
  (doc comment starts with CIBGLOBALD-5255). Keys are constants in DMT_ViewController: SECTOR_HEAD_APPROVAL_TASK,
  OPERATIONAL_RESTRICTIONS_MX.
- Leaf renderers declare their own key: the 3 NBC renderers -> SECTOR_HEAD_APPROVAL_TASK; DMT_TreasuryProductsRenderer_MX ->
  OPERATIONAL_RESTRICTIONS_MX.
- Delegators (DMT_NBC_ClientRenderer, DMT_GTB_Global_ClientRenderer, DMT_GTB_Local_ClientRenderer, DMT_ProductsRenderer)
  return the requirements of the renderer their existing resolveRenderer picks for this data (empty when none / not an
  implementer). No union, no copied gate (4117 convention written in those delegators: 'never hardcodes or unions').
  Checked 2026-12-18: every delegator's resolveRenderer is a map lookup on record type / already-loaded fields, no query,
  no side effect, already called several times per view by the tracked-field methods. DMT_ProductsRenderer reads
  Booking_Geography__c only after confirming a Treasury DMT_Line__c (on an Opportunity record.get() throws 'Invalid
  field'): its getDataRequirements uses the same guard as its renderHtml.
- DMT_RendererFactory: additive getDataRequirements(Set<String> componentNames, LineDataWrapper data): rendererMap.get(name)
  with a null check (Page Break / Text items are not in the map), union of the components' answers.
- DMT_ViewController:
  - wrapper fields: Task sectorHeadApprovalTask; List<DMT_OperationalRestrictionsTRSR__mdt> operationalRestrictionsMX;
    Set<String> loadedDataRequirements = new Set<String>().
  - loadComponentsForViewInternal: after loadRelatedData, components = Set of item.component from the FILTERED list (each
    once) -> loadDataForComponents(data, components).
  - NEW loadDataForComponents(data, components): for each requirement the factory returns, load once and add the key to
    data.loadedDataRequirements. SECTOR_HEAD_APPROVAL_TASK: group = checkNull(data.oppClient.DMT_Sector_Head_LKP__r.DMT_Group__c)
    .trim(); blank -> nothing to query (still marked loaded); else DMT_View_Selector.getLatestCompletedApprovalTaskForGroup(
    data.opportunity.Id, group) (Q2 identical, WITH SYSTEM_MODE before ORDER BY). OPERATIONAL_RESTRICTIONS_MX:
    DMT_Passport_Selector.getOperationalRestrictionMDTOrdered('MX') (new additive overload: + MaturityTerm_Disabled__c,
    ORDER BY OrderRestriction__c ASC, WITH SYSTEM_MODE; old method unchanged, its one caller DMT_LineFeatureGenCons_Calc).
    No gate of its own: the delegator already decided.
- Fail loud, not silent: a renderer whose requirement is not in data.loadedDataRequirements throws DMT_CustomException
  ('<key> not loaded by DMT_ViewController'), so a future path that renders without the loader errors instead of silently
  showing the allsteps fallback or an empty MX table. loadComponentsForViewInternal already catches, logs with
  DMT_LogExceptionPayload and shows the error.
- Selector: DMT_View_Selector.getOpportunityWithRelatedData + DMT_Sector_Head_LKP__r.DMT_Group__c in the clients subquery,
  WITH SYSTEM_MODE (behaviour-neutral: class without sharing); the SOQL comment names both changes.
- Renderers: Q1 / Q2 helpers and the MX query removed, each with a '// CIBGLOBALD-5255 - <what was removed and why>' line;
  allsteps fallback and getTaskResultLabel unchanged.
- Reuse check (rule 4.2): DMT_Case_Steps_Controller.getAllStepsFromFeaturesOpp reads the first Case per feature, all
  statuses, WITH USER_MODE; Q2 needs every Case, Completed, group owner, system mode: not merged (would change what the
  approval steps show the user).
- Cost: 1 query only when the ACTIVE renderer is an NBC client renderer and the sector head has a group (today 2); 0 otherwise.
  MX: 0 SOQL either way (custom metadata, measured) - done for rule 3.8.
- The client components are active only on Opportunity views (DMT_Configurator_View_Items__mdt, DEV): no Sanction Line path.

**Permission sets (rule 7.4, self-sufficient branch):** DMT_DataRequirementRenderer classAccess in the 8 sets that grant
DMT_FieldTrackableRenderer: ConsultationIT, DMT_Access, DMT_Approver_Configuration, DMT_Approver_Task,
DMT_CommercialActivity, DMT_Integration_Analytics, DMT_Limit_Test, DMT_ReadOnly (one-line entries under
<!-- CIBGLOBALD-5255 -->, given to the user per set; checked against DMTPRE2 before deploy).
DONE in DEV 2026-12-18: deploy 0AfgN000003qGerSAE (8/8, fresh retrieve + one line after the last classAccesses entry);
DMTPRE2 grants DMT_FieldTrackableRenderer in 7 of them (not ConsultationIT), DEV in the 8.

**Manifest:** DMT_DataRequirementRenderer first (dependency), then DMT_View_Selector, DMT_Passport_Selector,
DMT_ViewController, DMT_RendererFactory, the 4 delegators, the 4 leaf renderers, the tests.

## 3. Anti-patterns in the code we touch (rule 4.3, to confirm)
1. The 3 NBC renderers carry the same helper code copied (parse, validation result, task label, passport step). We only
   remove the query helpers; no shared-helper refactor (rule 4.2).
2. Q1 / Q2 / Q3 have no access mode: they disappear; the new selector query has WITH SYSTEM_MODE.
3. getOpportunityWithRelatedData has no access mode: WITH SYSTEM_MODE added (touched).
4. DMT_Case_Steps_Controller uses DES_Exception_Utils.logException (not touched, not ours to change here).

## 4. Tests (DMT test architecture)
- Coverage owners in DEV: NBC renderers covered by DMT_NBC_*RendererTest classes, DMT_RendererFactoryTest,
  DMT_OpportunityTriggerHandler_Test, DMT_ApprovalChangeStep tests; MX by DMT_TreasuryProductsRenderer_MXTest and others.
  No test builds a DMT_Approver__c with a group + a completed approval Task today: the Q2 path is untested.
- New tests: GTB and IBF in DMT_NBC_ClientRendererTest (delegator); GTB_Local: new DMT_GTB_Local_ClientRendererTest.
  Tests that build a wrapper and call renderHtml directly (DMT_NBC_ClientRendererTest, DMT_ProductsRendererTest,
  DMT_TreasuryProductsRenderer_MXTest, DMT_OpportunityTriggerHandler_Test) run DMT_ViewController.loadDataForComponents
  first (@TestVisible) or assert the fail-loud error on purpose. Zero-query tests: IBF Opportunity with a sector head group
  but non-IB&F Product Area, and a non-GTB Opportunity: 0 queries in loadDataForComponents. Group via DMT_UtilTestClass.createGroupRecord /
  buildGroup inside System.runAs (setup object: mixed DML otherwise), DMT_Approver__c.DMT_Group__c = Group DeveloperName, Opportunity + client with sector head approver
  (group set) + Case + completed DMT_Step_Approval Task owned by that group -> the rendered HTML contains
  '<approver> - <Yes flag>'; and the no-task case -> allsteps fallback. Wrapper test in DMT_ViewController_Test
  (modified today by another session: re-retrieve before editing) asserting data.sectorHeadApprovalTask and
  operationalRestrictionsMX order. MX test asserts the restriction table rows/order from the wrapper.
- Limits assert: rendering the client component issues 0 queries (Limits.getQueries() before/after renderHtml).

## 5. Steps and gates (each its own deploy)
0. Measure today (DEV, rolled back): loadComponentsForView on Opportunity 006gN00000AQQIrQAP (sector head
   'Sector Head Energy - Carlos Zuloaga', group DMT_Approvers22225) with the client component, and a Treasury MX Line
   view; record SOQL. Parity: save the rendered HTML of both before the change.
1. 6a + 6b: selector, controller, 3 renderers, tests. LastModified check first (Fernando edited DMT_ViewController,
   DMT_View_Selector, DMT_RendererFactory on 2026-12-17; Jorge GTB 12-16, GTB_Local 12-15; Nagore IBF 12-09): re-retrieve
   right before, deploy DMT_ViewController / DMT_View_Selector alone if edited that day.
   Gate: dry run with the covering tests, deploy, org == local, HTML identical to step 0, SOQL measured (expected -1 per
   NBC render: 2 today -> 1 in the wrapper; 0 when no sector head), UI check of the NBC client section in DEV.
2. 6c (if kept): same gate on a Treasury MX Line view.
3. bbva-qa, then row 6 in plan section 0 -> DONE.

## 6. Correction to what Diego was told
The proposal said '2 SOQL por render, a 0'. Real result: Q1 goes to 0 (relationship field), Q2 moves to the controller
(still 1 query, only when a client component is rendered and the sector head has a group). Net per view with the client
component and a sector head: 2 -> 1; other views: 0 -> 0. MX: 0 -> 0 (custom metadata queries do not count).
Step 0 parity also covers a Sanction Line version view with the client component.

## 7. Refuter run (2026-12-18, Sonnet, about 113k tokens, 29 tool uses) - checked by me
1 blocker: Sanction Line path also sets oppClient (checked ~796) -> load from loadComponentsForViewInternal.
Major: always-load cost -> gated by client component; 6c caller list wrong + sort unnecessary -> overload with ORDER BY;
6c gate by view type wrong (checked DMT_ProductsRenderer:51 Treasury + 'MX') -> same gate. Measured CMDT query = 0 SOQL.
Tests: GTB_Local has no test; Group = setup object (runAs, DMT_UtilTestClass.createGroupRecord). Minor: trim the group,
query by data.opportunity.Id. Confirmed: extra selector field is safe for its callers and the 4117 snapshot compare.

## 8. Refuter run 2 on v3 (2026-12-18, Sonnet, ~100k tokens, 25 tool uses) - main findings checked by me
1. Delegator union contradicts the written 4117 convention (DMT_NBC_ClientRenderer ~43 'never hardcodes or unions',
   DMT_ProductsRenderer ~4) and loads data the active renderer never uses -> getDataRequirements(data), delegators route
   through resolveRenderer. Checked.
2. Sanction Line path: the 3 client components are active only for view type Opportunity (CMDT query, DEV) -> claim
   removed. Checked.
3. New interface needs classAccess in the 8 sets that grant DMT_FieldTrackableRenderer -> added.
4. Paths that render without the loader: none in production (generateHtmlForComponent only from
   loadComponentsForViewInternal; DMT_Profitability_utils renders only Profitability); 4 test classes do -> fail-loud +
   tests updated.
5. Factory must be null-safe (Page Break / Text not in rendererMap) -> added.
6-10. Q2 parity holds (trim, isBlank, data.opportunity.Id); 6c overload + WITH SYSTEM_MODE; GTB_Local test in a new class;
   manifest and removal comments. Interface judged the safe design once 1 is applied (static name map simpler but
   duplicates gates and breaks silently on renames).

## 9. 6a + 6b implemented (2026-12-18) - gate result and v5 delta (waiting for the user)
- Deploy 0AfgN000003qDx7SAE (DEV, 11/11, NoTestRun because DMT_ViewController_Test has 2 failures that happen without
  our change: same 10 failures in DMT_OpportunityTriggerHandler_Test + DMT_ViewController_Test run in DEV before the deploy).
  Dry run with RunSpecifiedTests (DMT_RendererDataRequirementsTest, DMT_GTB_RendererWrappersTest, DMT_RendererFactoryTest,
  DMT_ViewController_Test, DMT_ViewSelectorPunto27Test, DMT_Line_Helper_test): 163/165, only those 2 failing; coverage
  ViewController 830/1058, View_Selector 89/113, Factory 142/153, IBF 203/234, GTB 179/215, GTB_Local 176/210,
  NBC delegator 53/64, GTB Global 53/53, GTB Local delegator 52/54. Org == local (11 classes, CRLF-normalized).
- Test change vs section 4: the tests are in a NEW class DMT_RendererDataRequirementsTest, not in DMT_NBC_ClientRendererTest.
  DMT_NBC_ClientRendererTest does not compile in DEV (DMT_Test_DataFactory.generateOpportunityClient removed by the
  2026-12-02 test refactor) and 12 of its tests already fail in DMTPRE2's nightly run (2026-12-18 04:19 UTC) after the
  renderer changes (DMT_Sector_Head_LKP__c, routing); left untouched, reported to the user. The new class builds the
  wrapper with DMT_View_Selector.getOpportunityWithRelatedData, as loadRelatedData does. Facts found while writing it:
  the DMT_Approver__c flow sets DMT_Group__c = 'DMT_Approvers' + DMT_External_Id__c and creates that group itself.
- Gate (S1-S6, 2 runs, stable): every HTML hash identical to step 0. SOQL: S1 58, S2 58, S3 57, S4 68, S5 68, S6 26.
  Environment drift +4 in every scenario since step 0 (S6 is a Line view where our code only calls the factory, measured
  0 queries for every component; DEV changed since: DMT_Passport_Handler 08:41, DMT_AssignParticipantsByUO 11:24, data).
  Net of the drift: S1 -1 (expected), S3-S6 0 (expected), S2 +1 (NOT expected).
- Gate finding S2: 'GTB Global Client' routes every DMT Opportunity to DMT_NBC_OppClientRenderer_GTB, which declares
  SECTOR_HEAD_APPROVAL_TASK unconditionally, but its renderHtml returns the 'only available for GTB' warning unless
  Product Area is GTB or (IB&F and Capital Action 'Extension RCF & TL'). So an IB&F view with GTB Global Client loads a
  Task nobody reads (+1 SOQL vs today).
- v5 delta (proposed): DMT_NBC_OppClientRenderer_GTB.getDataRequirements returns the key only when its own renderHtml
  guard passes (same condition, one private method used by both so they cannot drift). IBF and GTB_Local leaves have
  no such guard (only the empty-client one, where no sector head means no query already). Test: GTB Global Client on an IB&F Opportunity -> empty requirements, 0 queries.
- User (2026-12-18): implement v5 without a refuter run. Implemented: DMT_NBC_OppClientRenderer_GTB.isAvailableForProductArea
  (one private method used by renderHtml guard and getDataRequirements); tests: GTB Global Client on IB&F -> 0 queries,
  IB&F + Extension RCF & TL -> NBC Client and GTB Global Client both need the Task, one query. Deploy 0AfgN000003qETNSA2,
  16/16, GTB coverage 185/219, org == local. Gate rerun: S2 57 (= baseline + drift), all hashes identical. 6a+6b DONE.
- Post-deploy run of the covering and caller tests (run 707gN000010Jr7R): 201/211, the 10 failures are the pre-existing ones.

## 10. 6c implemented (2026-12-18) - Treasury MX restrictions loaded by DMT_ViewController
- User decision (2026-12-18): the restrictions selector method goes in DMT_View_Selector, not DMT_Passport_Selector
  (DMT_Passport_Selector has no test class: the specified tests cover it only 86/273 = 31.5%, a deploy of it would need
  a new test class for code that is not ours). DMT_Passport_Selector is untouched.
- DMT_View_Selector.getOperationalRestrictionsOrdered(entific): same fields and filter as the query removed from the
  renderer, ORDER BY OrderRestriction__c, WITH SYSTEM_MODE.
- DMT_ViewController: DATA_OPERATIONAL_RESTRICTIONS_MX, wrapper field operationalRestrictionsMX, loader block in
  loadDataForComponents (loads once per view, key added to loadedDataRequirements).
- DMT_TreasuryProductsRenderer_MX implements DMT_DataRequirementRenderer: declares the key only with a Line and a
  non-empty lineProductList (the only case its renderHtml reads restrictions); renderHtml fails loud when not loaded.
- DMT_ProductsRenderer (delegator) returns the requirements of resolveRenderer(recordTypeId, Booking_Geography__c).
- Tests (DMT_TreasuryProductsRenderer_MXTest): restrictions loaded once (expectation read from the selector, second
  load 0 queries, same list), fail loud when not loaded, delegator declares the routed variant's requirements only,
  restriction tables rendered from in-memory custom metadata rows.
- Dry run (MXTest, ProductsRendererTest, RendererDataRequirementsTest, GTB wrappers, FactoryTest, ViewController_Test,
  ViewSelectorPunto27Test, Line_Helper_test, NBC_ClientRendererTest): 222/224, only the 2 pre-existing
  DMT_ViewController_Test failures, no coverage warnings.
- Deploy 0AfgN000003qDp4SAE (14/14, NoTestRun for the same reason as 6a+6b). Org == local (14 classes).
- Post-deploy run 707gN000010KGzZ: 215/225, the 10 pre-existing failures. Coverage: MX 141/144, ProductsRenderer 57/60,
  View_Selector 76/116, ViewController 833/1061, Factory 143/153, IBF 209/234, GTB 192/219, GTB_Local 181/210,
  NBC delegator 59/64, GTB Global delegator 44/53, GTB Local delegator 38/54.
- Gate rerun S1-S6 (2 runs, stable): S1 54, S2 53, S3 53, S4 64, S5 64, S6 22, every HTML hash identical. The +4 drift
  is gone: point 6 net = S1 -1 vs baseline, S2-S6 unchanged (6c moves a custom metadata query, which does not count).
- Next: bbva-qa of point 6 (6a+6b+v5+6c).

## 11. bbva-qa round 1 (2026-12-18, points 6 + 16): PASSED both, findings -> plan v6
QA (Sonnet, ~186k tokens, 47 tools). Clean: org == local (15 components), every caller of renderHtml goes through
loadComponentsForViewInternal (loadComponentsForView, loadVersionSnapshot, DMT_SnapshotEvaluationVersions:351), behaviour
equal to the baseline, the 10 failing tests fail before our first deploy (ApexTestResult 12:30-12:34), loadDataForComponents
once per view, markers and access mode present. Analogues: the queries left in other renderers are in calloutRendererFor /
getCalloutCacheKey / fetchLiveTrackedValues (checked by me: enclosing method of each line), allowed by rule 3.8.

Findings and decision:
- 6-1 coverage in the post-deploy aggregate (GTB Local delegator 38/54, View_Selector 76/116): the post-deploy run did not
  include DMT_GTB_RendererWrappersTest (Jorge) and DMT_ViewSelectorPunto27Test (Javier); the 6c dry run with them had
  GTB Local delegator 52/54 (6a+6b dry run) and View_Selector 92/116 (79%). No code change: both tests go in the release test list.
- 6-2 wiring not proven by a test: every new test calls loadDataForComponents directly. v6: add
  (a) DMT_RendererDataRequirementsTest: DMT_ViewController.loadComponentsForView on an IB&F + Extension RCF & TL
      Opportunity with a completed sector head Task, items [NBC Client] -> HTML contains the ' - UT Approved' result;
  (b) DMT_TreasuryProductsRenderer_MXTest: loadComponentsForView on a Treasury MX Line with one product, items [Products]
      -> HTML contains the restriction table built from DMT_View_Selector.getOperationalRestrictionsOrdered('MX')
      (expectation derived from the selector rows, not hardcoded; if MX has no active rows, assert the no-table branch).
  Check at implementation: which view items loadComponentsForView keeps (filter by DMT_Configurator_View_Items__mdt) so the
  test passes the component through; read the method before writing the test.
- 6-3 error isolation: getDataRequirements / resolveRenderer now run outside the per-component try/catch of renderHtml; an
  exception there fails the whole view instead of one section. v6: DMT_RendererFactory.getDataRequirements wraps the call
  of EACH component in try/catch; on exception that component adds no key, so its renderHtml (inside the delegator /
  DMT_ProductsRenderer try/catch) shows its own section error ('<KEY> not loaded ...') and the other sections render.
  Test: a renderer whose getDataRequirements throws -> other components' keys still returned. (Needs a throwing renderer
  reachable by name: check whether DMT_RendererFactory has a @TestVisible override point; if not, test through
  DMT_ProductsRenderer with a Line wrapper missing Booking_Geography__c -> SObjectException caught, empty set.)
- 6-4 not measured end to end for GTB Local and for the Task path with a real completed Task: covered by 6-2 (a) (real
  Task, real loadComponentsForView). GTB Local leaf has no guard of its own beyond the empty client; no extra scenario.
- 6-5 release dependency (USER DECISION): DMT_GTB_Global_ClientRenderer, DMT_GTB_Local_ClientRenderer,
  DMT_NBC_OppClientRenderer_GTB_Local were created in DEV by Jorge (12-15/12-16), the DEV factory maps them, none is in
  DMTPRE2. Point 6 edits them, so point 6 can only be released with or after Jorge's GTB work.
- 6-6 plan section 2 still listed the permission-set entries as pending: fixed (entries deployed in DEV).
- 16-1 routing tests compare with the routed renderer's own declaration: catch a wrong route, not a field dropped from a
  renderer. v6: one hardcoded field per routed renderer that must be tracked (e.g. the sector head lookup), read from the
  renderer at implementation.
- 16-2 SELECTs without access mode at DMT_NBC_ClientRendererTest 102/120/133: pre-existing lines we did not touch; rule 5.3
  applies to lines we write or touch. No change.
Next: refuter on v6 (6-2, 6-3, 16-1) only if the user confirms; then implement, deploy, bbva-qa round 2.

## 12. v6 implemented (2026-12-18, user: no refuter)
- DMT_RendererFactory.getDataRequirements: the getDataRequirements call of each component in try/catch; on exception the component adds
  nothing and the error is logged (DMT_LogExceptionPayload via DMT_AsyncOrchestrator.enqueue; loadComponentsForView flushes at the end).
  newInstance() stays outside the try, as it was outside any try before point 6 (generateHtmlForComponent -> getRenderer).
- DMT_RendererDataRequirementsTest: loadComponentsForViewLoadsTheSectorHeadTaskBeforeRendering (real entry point, IB&F + Extension RCF & TL,
  completed sector head Task -> ' - UT Approved' in the HTML); aComponentFailingToDeclareItsDataDoesNotStopTheOthers (Products throws on a Line
  queried without Booking_Geography__c, NBC Client still loads the Task and renders, Products shows its own section error).
- DMT_NBC_ClientRendererTest: fixed fields per routed renderer (IB&F: DMT_Under_X_Selling_Monitoring__c + client DMT_Sector_Head_LKP__c;
  GTB: DMT_Capital_Action__c, not DMT_Under_X_Selling_Monitoring__c, client DMT_Sector_Head_LKP__c).
- MX end-to-end test (6-2 b) DROPPED: in DEV the Line products subquery of DMT_View_Selector.getLineWithRelatedData lacks
  Product_Code_Value__c (DMTPRE2 has it; DEV-only change of another team, already in our baseline), so on every MX Treasury Line with products
  the Products section shows 'SObject row was retrieved via SOQL without querying the requested field: DMT_Line_Product_Item__c.Product_Code_Value__c'
  (DEV line a5ugN0000002MsTQAU, rolled-back run; 10 such Lines in DEV, 16 in DMTPRE2 where it works). Rule 3.9: not ours, no change to their
  selector. The wiring is the single loadDataForComponents call in loadComponentsForViewInternal for every component, proven by the NBC test;
  MX loading is proven by testLoadDataForComponentsLoadsMxRestrictionsOnce. DMT_TreasuryProductsRenderer_MXTest unchanged.
- Dry run 88/88, deploy 0AfgN000003qJ01SAE 88/88 (RendererDataRequirementsTest, MXTest, NBC_ClientRendererTest, RendererFactoryTest,
  ProductsRendererTest, GTB_RendererWrappersTest), factory 139/156. Org == local (4 classes).
- Gate S1-S6: hashes identical; +4 everywhere = iaso cache (measurements/CIBGLOBALD-5255-point6-after-v6-2026-12-18.txt).
- Next: bbva-qa round 2 (points 6 + 16).
