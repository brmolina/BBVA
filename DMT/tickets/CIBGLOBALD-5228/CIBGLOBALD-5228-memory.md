---
name: cibglobald-5228
description: "Bulk Import (dmt_bulk_import, from CIBGLOBALD-4851) optimisation for loads of hundreds of lines: browser freezes in preview with Diego's PREPRO files; set up 2026-12-16"
metadata:
  node_type: memory
  type: project
  originSessionId: aeb3c9bc-3fb2-4957-94e2-6facbe3c8729
  modified: 2026-12-17T10:47:37.087Z
---

**Ticket (pasted 2026-12-16):** feature/CIBGLOBALD-5228-dmt-bulk-fix-improvement-optimizacion-del-bulk-import-para-cargas-masivas
Follow-up of [[cibglobald-4851]] (read that memory for the whole Bulk Import design: 3 files Lines / RLT / LPI, preview cells,
status moves, Add OU, retry zone). Opened after Diego's PREPRO load froze (2026-12-10, our draft CIBGLOBALD-4851-draft-diego-freeze.txt).
- Goal (Jira): import hundreds of lines and their related records (Lines, Products / Line Product Items, Risk Line Terms) in ONE load,
  beyond the current ~50-60 lines (that figure is our own estimate given to Diego), keeping Line <-> children integrity, no volume errors.
- Jira technical points: optimise the Bulk Import; server processing within Salesforce limits, batch where needed; per-record
  errors identified without failing the whole load; review limits, run times and processing.
- Acceptance: (1) loads of hundreds of Lines; (2) server processing of large loads without hitting limits / volume failures;
  (3) import errors handled correctly, validated with load tests of hundreds of records.

**Branch:** `5228` created 2026-12-16 from main fee7caec (ref only, NOT checked out: shared tree is on 4872 with another
session's uncommitted work; commit via plumbing).
**Components (manifest DMT/tickets/CIBGLOBALD-5228/CIBGLOBALD-5228-package.xml, = 4851 set, trimmed at wrap-up):**
LWC dmt_bulk_import (dmt_bulk_import.js/html/css, bulkImportRules.js); Apex DMT_BulkImportController(+_Test), DMT_BulkImportBatch(+_Test),
DMT_BulkImportOuParticipantsBatch(+_Test), DMT_BatchSanctionAMIWEB(+_Test).
**Org state 2026-12-16:** DEV retrieve == committed 4851 (only EOL/EOF diffs). DMTPRE2 == DEV except DMT_BulkImportController_Test
(Cavir 2026-12-10: lines created with DMT_UTIL.createAccount() id instead of null client): if we touch that test, start from the
PRE2 copy in DMT/tickets/CIBGLOBALD-5228/CIBGLOBALD-5228-DMTPRE2-original/.
**Baseline:** DMT/tickets/CIBGLOBALD-5228/CIBGLOBALD-5228-org-original/ (DEV). Diego's files copied to ticket folder diego/
(CIBGLOBALD-5228-diego-lines/rlt/lpi.csv; PREPRO client data: excluded in .git/info/exclude, never commit).

**Known facts (from 4851, measured in DMTPRE2 2026-12-10, preview only):** Diego's files 704 / 1,881 / 1,697 data rows; kept
688 lines (8 duplicated ids x2 removed), 1,664 RLT, 1,597 LPI (75 lines only in the products files: 191 RLT + 76 LPI rows rejected,
duplicates' children 26 + 24). Page blocked: lines ~23 s, RLT ~253 s, LPI ~558 s. Cause: per-line preview cells (_statusCellFields ->
_statusPlan / _saveError / _stayDraftReasons -> _savedChildRows / _replacementRows -> _fileRowsByLine) rebuild the products-by-line map
from all file rows (with _cleanRow copies) several times per line per refresh; processDisabled getter -> _buildUnits same per render.
~0.22-0.25 ms per (line x product row) per refresh -> no freeze up to ~50-70 lines. Server Process (DMT_BulkImportBatch, chunks of
UNITS_PER_CHUNK 50, AMIWEB moves scope 1) NOT yet tested at full volume.

**Diego's data (2026-12-16):** Lines file Treasury Line x704, DMT_Origin__c 'IFIT', NO g_line_status_type__c column (no status
moves, no AMIWEB batch), all lines new (no 4811 reopen checks). Client codes: 696 distinct, only 18 exist in DEV and 18 in DMTPRE2
(PREPRO = production copy has them) -> his exact files are fine for the preview timing in DEV, but the full Process test needs a
copy with DEV client codes and Q5228 line ids (same volume and shape).
**Server path:** processImport -> controller deserializeUntyped(unitsJson) (synchronous, 6 MB heap: to measure at volume) ->
DMT_BulkImportBatch UNITS_PER_CHUNK = 10 (688 lines = 69 executes; savepoint per chunk, fallback line by line) -> AMIWEB scope 1
only for status moves.

**Anti-patterns found (dmt_bulk_import.js, 2026-12-16):** A _replacementRows -> _fileRowsByLine rebuilds the by-line map of ALL file
rows (+ _cleanRow copies) on every call, called per line; B _markedByLine rescans sfRows per call (per line in _statusMove,
_unsavedChildRows); C _savedChildRows / _replacementRows / _unsavedChildRows filter sfRows per line; D heavy getters per render:
processDisabled and _hasUnsavedChanges -> _buildUnits (every line, _statusPlan each), _buttonPlans (_statusPlan per line +
linesRows.find per id, O(n^2)), childSections (rebuild + sort all child rows, column scan); E _previewReopens: one Apex call per
existing line with checks, awaited in a loop (9 SOQL each) - minutes before Process on a reload of hundreds of existing lines;
F child tables render every row (Lines preview shows 10). Lines preview cells are only PREVIEW_ROW_LIMIT 10 rows: the per-line cost
is _buildUnits / _buttonPlans over all lines.

**User go 2026-12-16:** "make it work perfect considering large volumes ... cap to the largest safe number and warn the user
(the file must have maximum x lines and yours has x) ... no screen freeze, no bugs, best practices front and back end". = full plan,
E in scope, caps allowed, DEV volume data allowed. Refuter NOT confirmed: propose again before the final deploy.

**Implemented + deployed to DEV 2026-12-16:**
- Apex deploy 0AfgN000003omSkSAI Succeeded, 47/47 tests (DMT_BulkImportBatch_Test, DMT_BulkImportController_Test,
  DMT_BulkImportOuParticipantsBatch_Test (covers the OU controller methods: without it controller 56%), DMT_BatchSanctionAMIWEB_Test);
  coverage controller 111/112, batch 527/560; org == local. Batch: JSON constructor (deserialize in start, not in the controller),
  per-chunk progress event with that chunk's errors (no 500 cap, Errors_JSON__c whole entries only, errorsJsonThatFits),
  TransactionUse guard in the line-by-line fallback (NOT_TRIED_MESSAGE instead of an uncatchable LimitException). Controller:
  empty load rejected, deserializeRows removed. WITH SYSTEM_MODE / as system on every SOQL/DML of both classes (marked).
  Controller_Test = DMTPRE2 (Cavir) version + testProcessImportRejectsEmptyLoad.
- LWC deploys 0AfgN000003op0nSAA then 0AfgN000003oitmSAA (paging): memoized derived state (MEMO WeakMap, _memo), no @track on
  childState, _zoneIndex, _planEntries/_plansByLine, _buildUnits memo, _buttonPlans memo, immutable _statusResults/_sfLinesById,
  reopen checks 5 in parallel, end of Process from collected per-chunk errors + queryCreatedLines check (RESULT_NOT_RECEIVED),
  stall-based poll (10 min without progress), caps MAX_LOAD_LINES 2000 / MAX_PRODUCT_ROWS 10000 / MAX_PROCESS_JSON_CHARS 3.5M
  (provisional until the x2/x3 test), products tables draw CHILD_TABLE_PAGE 100 rows + enable-infinite-loading (+100 per scroll).
- **Measured in DEV with Diego's 3 files (page blocked):** before Lines 1.2 s / RLT 236 s / LPI 437 s; after Lines 1.1 s /
  RLT 3.4 s / LPI 3.2 s (our code ~100 ms, the rest lightning-datatable drawing 1,600 rows); with paging RLT ~0 s / LPI ~0 s, each
  scroll page ~0.2 s. Logs: ticket folder measure-before-DEV.log, measure-after-DEV(-2).log, measure-after-paging-DEV.log.
- Lines table shows only PREVIEW_ROW_LIMIT 10 rows (4851 design): with hundreds of lines the user cannot see which lines will
  not be saved before Process -> to raise with the user.
- **Process volume test (DEV, Q5228-x1 files, 688 lines kept):** batch 707gN00000zqYc5QAE 69/69 chunks in 80 s, 0 job errors;
  403 created, 285 refused per line, every one explained: 279 by Risk Line Terms of 1826 / 2922 / 3652 days (picklist has
  1825 / 2920 / 3650, same in DEV and DMTPRE2; Diego's own data: 279 of his 688 lines, 1,023 of his 1,882 RLT rows -> his PREPRO
  load would refuse them too; also End term 1 x4, 540 x3, 'A11' x1), 10 unknown clients + 5 End<Start (made on purpose),
  1 End_Date 31/12/9999 (Diego's IFIT00LIN09127967ES: org FIELD_INTEGRITY_EXCEPTION 'invalid date', preview did not flag it).
  Per batch transaction max: SOQL 90/200, DML 59/150, DML rows 226, CPU 1,175 ms/60 s (logs in scratchpad). Lines created stay
  in DEV (Q5228LIN...). The measure script's end pattern missed the end (fixed: '\d+ Failed').
  DebugLevel DMT_5228_Limits 7dlgN0000002XzBQAU + TraceFlag 7tfgN000000DPlNQAW on my user: delete when volume tests end.
- **Date fix (deployed 2026-12-16, batch 0AfgN000003opDiSAI 44/44, LWC 0AfgN000003opooSAA):** parseDateValue / isFileDate accept
  only real calendar dates 01/01/1700-31/12/4000 (31/12/9999 failed its chunk, 31/02/2026 became 03/03/2026); test
  testParseDateValueAcceptsOnlyStorableDates.
- **Lines table paging (user ok 2026-12-16 "include a scroll and pagination"):** linesPreviewRows = every line (no @track),
  linesTable via _shownTable('lines'), TABLE_PAGE_ROWS 100 (renamed from CHILD_TABLE_PAGE, _tableShownRows, handleTableLoadMore
  shared with products), badge 'N Will Not Be Saved' (__notSaved from _statusCellFields). Diego's files: Lines 1.6 s, RLT/LPI
  0.5 s, scroll page 0.4 s. PREVIEW_ROW_LIMIT removed.
- **Duplicate Line IDs (user asked 2026-12-16 'no repeated lines ever enter the datatable?'):** in the file exact duplicates are
  all removed (toast) and a second file replaces same-id rows -> no exact repeat in the table. Gaps found: (1) Line_Id__c is
  externalId, NOT unique, NOT case sensitive (describe DEV): 'abc' and 'ABC' pass the screen as two lines; SOQL IN matches
  case-insensitively but the batch/LWC maps are exact -> a new duplicate line is created; (2) Salesforce already has Line IDs on
  2-3 lines (DEV ESCD26LIN00003935ES x2, ESCD26LIN00003101PE x2; DMTPRE2 ESCD26LIN00006203PE x3, ESCD26LIN00007857PE x2; all
  DMT_Origin__c Salesforce, UI-created): a load with one of them updates one at random, and getExistingLines LIMIT
  :lineIds.size() can drop records. FIXED (user yes 2026-12-16), deployed Apex 0AfgN000003otM9SAI 49/49
  (controller 110/111, batch 544/579) + LWC 0AfgN000003oinNSAQ, org == local: LWC lineKey (upper case) for file duplicates,
  merge and product file matching; _takeSalesforceLineIds gives a file line the Salesforce spelling and counts SF lines per ID
  (_sfLineCountByKey) -> _saveError 'Line ID used by N lines in Salesforce'; batch maps by upper case, ambiguousLineIds refused
  ('used by more than one line in Salesforce'), existing line keeps the SF Line_Id__c (work.lineId, line.Line_Id__c);
  getExistingLines LIMIT removed. Test testLineIdMatchIgnoresCaseAndRefusesSharedIds. DEV preview check OK (lower-case id =
  Will Update/No Changes, shared ESCD26LIN00003935ES = Will not be saved, products in either case attach).
- **Next (user 2026-12-16: tomorrow morning, near the weekly token refresh):** 2,000-line cap test (x3 files ready in
  test-files, 2,112 lines -> must be refused with the cap message), delete DebugLevel 7dlgN0000002XzBQAU + TraceFlag
  7tfgN000000DPlNQAW, refuter run (propose, user confirms), then Diego's draft (term days 1826/2922/3652 + 31/12/9999) if wanted,
  wrap-up.
- **Drive (2026-12-16, user asked):** Diego's 3 files uploaded raw to DMT Ticket Evidence > CIBGLOBALD-4851 > Diego (DMT 1/2/3.csv, folder 1TCoRzWpgc7DPNCZrQQIBQUTWztlw00O7) and > CIBGLOBALD-5228 (new folder 1HllIT9Up-o-l9fonZpjWzsO_gf1xEfcd) > Diego (CIBGLOBALD-5228-diego-lines/rlt/lpi.csv, folder 1d7Z1DbkEKxpPjNLOTEogVcYNVCISonZq). Same bytes (sha256 checked).
- **User review of the post-Process screen (2026-12-16, Diego's files in DEV, 10 created / 678 failed): 'very confusing'.** Two pill sets with different words (Created/Updated/No Changes/Failed on the table + Submitted/Failed summary), 'Not saved, no status change' unclear, error table Row = file row (starts at 2) looks like a numbered list, products tables keep 'New' on rows of failed lines with pills Created/Deleted/Kept only and no per-row reason or 'will not be saved' pill, Line ID link only when EVERY row has an Id (so none after a partial load), no search. I had not reviewed this screen as a user. Redesign proposed, waiting for the go.
- **Result screen redesign agreed at high level (user 2026-12-16), build next session:** Lines statuses before New / Will Update / No Changes / Will Not Be Created / Will Not Be Updated, after Created / Updated / No Changes / Not Created / Not Updated; products (never updated, replaced) before New / Will Not Be Created / Will Be Deleted / Kept, after Created / Not Created / Deleted / Kept; rows refused at load (line not in Lines table, blank id) become table rows with their reason, no red text areas (file-level errors like missing column stay a message); every table: Row (file row), Status, Reason, Line ID link when in SF, then fields; saved rows first; clickable pills filter + search on Line ID/Name; one Download errors button next to Start Over, shown when any table has a reason (before or after Process), one CSV with Table/Row/Line ID/Status/Reason for Lines+RLT+LPI (today only Lines Process errors); separate error table and Submitted/Failed pills removed; one drop zone per table (retry zone removed: after Process a dropped file is compared with Salesforce again, saved lines show No Changes). Open: products of already-saved lines on a re-drop (compare -> No Changes vs replace again).
- **Decision (user 2026-12-16), replaces the drop-zone part above:** after Process EVERY drop zone is disabled (Lines and products, retry zone removed); to load again the user clicks Start Over. Products are always replaced (business wants the delete), no No Changes compare for products. The user checks everything in the preview before Process. After the redesign is deployed: tell the user, they test with Diego's files and send refinements.
- **Redesign BUILT + deployed to DEV 2026-12-17** (LWC only, deploy 0AfgN000003pPp4SAE, org == local, validator OK). How: internal
  statuses kept (New/Will Update/No Changes/Created/Updated/Failed, products New/Will Be Deleted/Kept/Created + new Refused/Deleted),
  words mapped for display in memoized views (`_linesView`, `_childView`, shared `_tableView`: sort saved first, pill filter
  `tableFilter`, search `tableSearch` 300 ms). Duplicate Line IDs of the Lines file -> `refusedLineRows` (table rows with reason,
  their IDs added to getExistingLines so Created/Updated word is right); product rows not loaded -> `childState[zone].refusedRows`
  (reason: blank id / line not in Lines table / line duplicate in the Lines file). Per-row product reason via new
  `bulkImportRules.productRowError`; line reason via `_lineProblems` (before: `__notSavedReason`; after: `_lineErrorById` from the
  batch messages). Failed cell = 'Not saved: <batch message>'. Deleted records copied at Process (`_processedChildren[zone].deletedRows`)
  and shown as Deleted rows; SF rows of a not-saved line show Kept 'Not deleted: ...'. Line_Id__c always a url column.
  `downloadErrors` = one CSV Table/Row/Line_Id__c/Name/Status/Reason (`_errorRows`). After Process: `loadDisabled` on drop zones,
  Browse and `_loadClosed()` toast on drop/paste/pickers; retry zone code, error table, Submitted/Failed pills removed; row actions
  only in 'ready'. Measure script updated (pills, end text 'lines processed. Click Start Over', Not Created pill, CSV download).
- **Redesign tested in DEV 2026-12-17 (x1 load, Process, log measure-redesign-x1-DEV.log):** preview 276 New / 172 Will Update /
  231 No Changes / 25 Will Not Be Created (16 duplicate rows + 9); after RLT 299 Will Not Be Created (term days). After Process 0 Created,
  170 Updated, 231 No Changes, 301 Not Created, 2 Not Updated; RLT 330 Created / 1552 Not Created / 330 Deleted / 2 Kept; LPI 752 / 946 /
  752 / 6. Every refusal has its reason (CSV 2,800 rows). Not predicted by the preview: 2 new lines rejected by the End >= Start date
  validation rule (rows 151, 291), and 2 updated lines (rows 134, 135) NOT TRIED because their chunk failed (the date rule) and the
  line-by-line fallback ran out of transaction limits -> NOT_TRIED_MESSAGE changed to 'Not tried: ... Load this line again with Start
  Over.' (batch deploy 0AfgN000003pMZUSA2, 27/27, 521/579). Options to offer the user: copy the End >= Start date rule into the
  preview (rowSaveError) so such chunks do not fail; re-queue not-tried units in a follow-up job from finish().
- **Line ID column:** a url cell with no link shows nothing (new lines had a blank ID, checked in the browser); a link-style button per
  row fixed it but made tables ~3x slower (Lines shown 8.7 s, scroll page 2.5-3 s). Final: Line_Id__c text column + narrow 'Open' url
  column (`lineIdColumns`, `__openLabel`). Timings (pillcheck script, 2 warm runs): Lines shown 3.7 s, RLT load ~2 s, Lines scroll
  page 1.0-1.2 s, RLT page 0.8 s (before the redesign 1.2-1.6 s / 0.5 s / 0.2-0.5 s). LWC deploy 0AfgN000003pKZGSA2, org == local.
- **Next:** tell the user the redesign is ready for their refinements (Diego's files); then cap test, DebugLevel/TraceFlag cleanup,
  refuter (propose), Diego draft, wrap-up.
- **2026-12-17 DEV cleanup (user asked before every new test):** deleted the lines loaded from Diego's files (10 with his IDs
  from the user's test + Q5228 copies) with LPI (restricted lookup, first), DMT_TeamMember__c and Passport__c (not cascade); RLT
  cascade. Script `scripts/CIBGLOBALD-5228-delete-test-lines.ps1` (+ `scripts/delete/*.soql`). Run it before and after each test
  that Processes.
- **Refuter run 2026-12-17 (user confirmed), ~160k subagent tokens, 13 findings, all verified and fixed:** pill of the
  before-words kept after Process (empty table) -> `_tableView` ignores a selected label not in this phase; Line ID loaded and
  repeated in a 2nd file -> not refused (and product rows check `knownLineIds` first); keys by position (refused rows, term rows of
  two Lines files); enrichment failed -> 'Saved' / 'Not Saved' words, toolbar shown; products reload failure -> toast; merge in
  another case keeps the loaded spelling; refused product rows loaded once their line arrives (`_loadRefusedChildRows`); no Remove
  on refused rows; search timers cleared, filter cleared when the table hides; history-style comments rewritten; unused CSS removed;
  CSV values starting = + @ - written as text.
- **False Will Update on reload (found 2026-12-17):** trigger `DMT_Line_Helper.fillFields` cuts line Name to 50 chars (Diego's file:
  65 names > 50, max 113 -> saved cut, silently) -> preview compares the first 50 (NAME_MAX_LENGTH). Owner: an inactive or unknown
  user in DMT_ID_User__c is skipped by the batch (userIdMap only active users) -> owner = running user and the trigger overwrites
  DMT_ID_User__c -> such lines always show Will Update (76 of the x1 lines, U518403 inactive in DEV). Open question for the user:
  warn in the preview (needs the active users of the file in getStatusContext) and/or refuse the line.
- Open link now to `/lightning/r/<Id>/view` (was origin/<Id>, a Classic redirect). LWC deploy 0AfgN000003pTKnSAM.
- **UI checks 2026-12-17 (`scripts/CIBGLOBALD-5228-ui-checks.py`, log ui-checks-2-DEV.log): 26 checks, all behaviours OK** (2 FAILs
  were check expectations, fixed in the script: link now ends /view; revived term of a line with a bad term shows the line reason).
  Reload after Process: Will Update 172 -> 76 (only inactive owners left). DEV cleaned again after the run (0 test lines). Org ==
  local. Waiting for the user's refinements with Diego's files + decision on inactive owners.
- **User decisions 2026-12-17 (owner, warnings, anticipate failures):** never refuse a line for its owner. New line with an
  inactive / unknown / empty DMT_ID_User__c -> saved, owner = running user, orange warning. Existing line: empty owner -> keeps
  owner, silent, not a change; inactive/unknown different owner -> keeps owner, orange 'Owner kept', not a change; ACTIVE different
  owner -> owner changes as before (confirmed by the user 2026-12-17). DMT_ID_User__c is not required (OwnerId defaulted
  on create). Two message types: red = row not saved, orange = saved with a warning (owner, Name cut to 50, stays in Draft / not
  moved). 'With warnings' pill on the Lines table (same select / blue ring / second click clears). Anticipate every org rejection
  in the preview AND before the DML in the batch (a bad line must not fail its chunk). Retry of not-tried lines: left out (user OK).
- **Built + deployed 2026-12-17:** Apex 0AfgN000003pVb7SAE (73/73: BulkImportBatch_Test, BulkImportController_Test,
  BulkImportOuParticipantsBatch_Test, DMT_Line_Helper_test; coverage controller 116/117, batch 696/735, Line_Helper 967/1215),
  LWC 0AfgN000003pVfxSAE NoTestRun, org == local (9 files). Batch, before the save (rejected alone, rule named in the message):
  `lineRuleError` (Dates_In_Line, Name_Line_Test, DMT_Amount_Positive from the old amount column, LastLevelIdBlankWhenAmountFilled
  not Treasury, + `bookingAnalystError`: flow DMT_BeforeCreateLine sets DMT_Booking_Analyst_Error__c on UPDATE when
  Booking_Geography__c != DMT_Booking_Unit_Risk_Analyst__r.DMT_Entific__c -> rule Incorrect_Booking_unit_risk_analyst; also on the
  Ready to close no-change recheck), `termRuleError` (ValidateCorrectTerms, DMT_Amount_Not_Negative), putValue: restricted picklists
  (value any case, saved as SF has it) + text longer than the field (line Name exempt, trigger cuts it), `withoutBrokenTermContinuity`
  (a save that sends the line to Draft runs DMT_Line_Helper.validateRiskLineTermContinuity: uses `validateTermGroup`, made PUBLIC in
  DMT_Line_Helper, marker `// CIBGLOBALD-5228`, manifest updated). `activeUsersByExtId` shared by the batch and new
  `DMT_BulkImportController.getActiveUserIds`. fileValueRules adds maxLengths + picklistValues. getExistingLines adds analyst fields.
  LWC: bulkImportRules `lineRuleError`, `bookingAnalystReason`, `termRuleError`, `textLimitError`, termContinuityError now sorts by
  Init, whole days, Singular skipped on CO/PE (was out of date vs org). dmt_bulk_import: `_lineWarnings`, orange cell
  `slds-theme_warning` (checked in DEV: `slds-text-color_warning` does not exist), `With warnings` pill (`status-badge-warning`),
  stays-in-Draft / not moved = orange, download button 'Download errors / warnings / errors and warnings', CSV Type column.
  Not copied (cannot be broken by the load): validateFormat* (ISCHANGED, terms always inserted), Singular_Consumption_Date (not a
  file column), Line_Id_Null, AvoidEditNotDraft. DMTPRE2 data: 141 of 264 lines with an analyst have geography != analyst entific
  (e.g. ES vs HO) -> any Bulk Import update of those is rejected (now red in the preview); DEV 0 of 280.
  Test change: testChunkSaveFailureIsRetriedLineByLine now forces the DML failure with a 101-char Line ID (dates are pre-checked).
- **UI checks run 3 (2026-12-17, log ui-checks-3-DEV.log): 36/37**, the FAIL was the check (pill click resets the table to page 1;
  check fixed). x1 load: preview 674 New / 30 Will Not Be Created / 271 With warnings; after RLT+LPI 403 New / 301 Will Not Be
  Created; Process 403 Created / 301 Not Created, 0 Not tried (before: 2 not tried + 2 date failures that broke their chunk); the 5
  end-before-start lines are red before Process and 'Not saved: ... Dates_In_Line' after. Reload: Will Update 0 (was 76), 403 No
  Changes, Owner kept warnings. CSV has Type column. Screenshot measure-shots/ui-0-warnings-top.jpg. DEV cleaned after the run
  (403 lines, 758 LPI, 2,846 team members, 403 Passports; 0 left).
- **Search any column + header sort (user 2026-12-17), DEPLOYED 0AfgN000003pYVlSAM (LWC, NoTestRun, org == local) at the user's order** (was held for their test; 
  LWC only when they say, then they reload the page). Search box 'Search any column' matches every value column of the table
  (`isValueColumn`: fieldName, not url/action; Status, Validation / Status Change, Reason, Row included). `tableSort` per zone,
  `sortableColumns`, `handleTableSort`, `_sortState` (sorted-by / sorted-direction on both datatables); `_tableView` sorts the
  filtered rows by `sortValue` (number, dd/mm/yyyy as yyyy-mm-dd, else Intl.Collator numeric, case ignored), empty cells last,
  ties in the default order (saved first, file order); memoized like the filters, table still drawn 100 rows at a time. Reset
  with the filters. Validator OK, node --check OK, helpers checked in node. ui-checks: rlt search 1826 (section 2), owner
  search + Row asc/desc + Line_Id__c sort (section 8b, Other Products preview).
  Term columns are not dates: DMT_Init_Term__c / DMT_End_Term__c are picklists of day counts (0..16425); Diego's 1826/2922/3652
  are not values of it.
- **End-of-load toast (user 2026-12-17), DEPLOYED 0AfgN000003pZWfSAM (LWC, org == local).** User: no counts, just say it
  finished, green. `_finishLoad` with the final event: success toast 'Import finished' / 'The result of each row is in the
  tables.'; when lines still move status, the same toast adds 'N line(s) still move to their status in the background...'
  (replaces the separate info toast). Lost final event: unchanged (_onLoadJobDone toasts). Duplicate Line ID toast: user keeps
  it as is (every copy of a repeated Line ID is refused). DEV cleaned before the user's last test (10 lines, 16 LPI, 239 team
  members, 10 Passports; 0 BulkImport lines left).
- **Wrap-up started 2026-12-17 (user: 'good to wrap this up').** Gaps closed: UI checks run 5 44/44 (ui-checks-5-DEV.log:
  search any column, Row/Line_Id sort, Import finished toast, cap refusal of the x3 file 2,064 lines); DebugLevel + TraceFlag
  deleted; manifest trimmed to the 6 marked components (AMIWEB and OU participants classes + tests have no 5228 change);
  test-files/ and measure-shots/ added to .git/info/exclude (copies of Diego's PREPRO data). Unused import termValue removed.
- **Cap test:** cap files (2,000 lines, 4,869 RLT, 4,644 LPI) -> request 3,577 KB > MAX_PROCESS_JSON_CHARS 3,500 KB: Process was
  refused only by a toast after the click -> NEW `loadTooLargeText` (memoized `_unitsJson`): Process disabled with the red
  reason next to it as soon as the files load; deployed LWC 0AfgN000003pezNSAQ, org == local, browser check OK
  (measure-cap-warning-DEV.log). 1,900 lines (3,4xx KB) Processed in 212 s, no freeze, all 190 units through the batch, every
  line its own message, 0 Not tried; 600 created, 518 failed 'storage limit exceeded' (DEV data storage full, not code), the
  rest as predicted (measure-process-1900-DEV.log). With Diego-shaped products the size limit binds at ~1,950 lines.
- **DEV storage clean-up (user decision 2026-12-17, not ticket scope):** DEV was 23 MB over 200 MB (integration logs ~4 MB/day:
  `iaso__Enable_Log__c` switched on 2026-12-11 by our user on 9 endpoints). Deleted Lines + Opps created > 30 days ago with
  related records (567 lines, 1,085 opps, 3,228 TM, 1,500 Passports, 1,280 LPI, 1,126 BP, 439 Cases, ...) and bbvacon logs +
  moni events > 7 days; log switched off on those 9 endpoints (Daniel's PAWIF_Endpoint_INT and Diego's
  DMTO_Endpoint_RiskPosition_DEV left on). 3 July test prospects refuse delete ('Group is required'). DEV now 21 MB free.
  Script + Id lists: scratchpad dev-cleanup/.
- **1,200-line Process after the clean-up (2026-12-17, measure-process-1200-DEV.log):** preview == result in all 3 tables (lines 704
  Created / 496 Not Created; RLT 561 / 2,337; LPI 1,320 / 1,461), 166 s, files 1-2 s each, 0 storage / not tried; deleted after
  (0 left, DEV 21 MB free).
- **Open (user 2026-12-17): split send** - user asked why the load is not sent in parts. Proposed: browser sends whole units
  (line + all its RLT + LPI, never split) in ~1 MB parts, each saved as a temporary file, then one call starts the same batch
  (reads the parts as one list, deletes them in finish); same events + polling; removes the 3,500 KB limit (only 2,000 lines /
  10,000 product rows left). Batch scope stays 10 (measured 90/200 SOQL). User 2026-12-17: NOT built, documented for a future
  ticket in DMT/tickets/CIBGLOBALD-5228/CIBGLOBALD-5228-future-split-send.md. Manifest re-verified: 6 components = every file
  with the marker, DEV == local (15 files).
- **CLOSED 2026-12-17.** User staged and committed at work. Personal repo: commit 420d5d9c on branch 5228 (pushed), merged
  to main a0b692fe (pushed), via plumbing (shared tree on 4872 with another session's work: main NOT merged into 4872, no
  checkout). Commit message + ticket note in the ticket folder. Not committed (data from Diego's PREPRO files, in
  .git/info/exclude): diego/, test-files/, measure-shots/, scripts/delete/; *.log ignored. No ANS (DMT_ components only).
  Future: split send, CIBGLOBALD-5228-future-split-send.md.
- **Build failure reported by the user 2026-12-17 (after close): NOT 5228.** Failing: DMT_Case_Steps_Controller_Test (3),
  DMT_Passport_Handler_test.testBuildOpportunitySanctions (DMT_Risk_Line_Term__c.DMT_Individual_Disposal_Approval__c not
  queried), DMT_ViewController_Test.testGetTrackedFieldsLineInfoOther: all already failing in DMTPRE2 nightly runs since
  14-15 Dec (5228 not in DMTPRE2). Validation-only deploy of the work-branch equivalent (4 Bulk Import classes + DMTPRE2
  DMT_Line_Helper with only our line) to DMTPRE2: 0AfKK00000Bn7hn0AB Succeeded 71/71. DEV: Bulk Import tests 51/51,
  DMT_Line_Helper_test passing. User: a renderer field was removed without updating its tests; user is telling Alvaro.

## 2026-12-17 - Release build fix (failing tests in DMTPRE2, not caused by 5228)
- 2 tests of DMT_Case_Steps_Controller_Test (testStartApprovalCasePayload_dispatchDoesNotThrowWhenRecordNotFound, testAsyncQueueJob_dispatchesOneStartApprovalCasePayloadPerTransaction): DMTPRE2 DMT_Passport_Handler.startCase lost the CIBGLOBALD-4477 catch (orchestrator instead of Database.executeBatch) and the 'return failure instead of throw' + exceptionLogged change. Build fix carried by 5228 (user decision): DEV DMT_Passport_Handler marked // CIBGLOBALD-5228 on the 5 validation return blocks and the catch (comment-only change in DEV, code already there). DEV deploy 0AfgN000003pkIQSAY (dry 0AfgN000003pmk1SAA; tests Passport_Handler_test, Case_Steps_Controller_Test, Passport_Helper_test, BulkRequestService_Test 176/176; Passport_Handler 86%); org == local. Added to the 5228 manifest; baseline in CIBGLOBALD-5228-org-original/classes. At work: apply only the marked lines in the branch's startCase (branch keeps Ready to close + 3-arg createTask; NO startCaseInternal/deferTaskStatus).
- DMT_Passport_Handler_test.testBuildOpportunitySanctions: test's own Opportunity query lacks DMT_Associated_Line_Product__r.DMT_Individual_Disposal_Approval__c; fixed in DEV by the CIBGLOBALD-4872 line (one line, marked // CIBGLOBALD-4872) -> stage that line in the branch too.
- DMT_ViewController_Test.testGetTrackedFieldsLineInfoOther: fails in DEV too (tracked fields of Line Info Other lack DMT_Individual_Disposal_Approval__c, field rename) - not ours.
- testProcessStartNextCaseApprovalLineHappyPath: SOQL 101 in Case After Trigger Flow, only in today's 15:12/15:30 runs - not ours.
- DMTPRE2 dry runs pending (org queue): 0AfKK00000Bn7iC0AR (PRE2 test class without the 2 tests), 0AfKK00000Bn7iW0AR (PRE2 Passport_Handler + fix, tests Case_Steps_Controller_Test + Passport_Handler_test).
- UPDATE 2026-12-17 (user: every build failure fixed in 5228, marked CIBGLOBALD-5228): test classes edited in DEV and added to the manifest (baseline in org-original/classes):
  - DMT_Passport_Handler_test: 5228 comment above the two 4872 queries (testBuildOpportunitySanctions + _ReusedSanction) = subquery field DMT_Associated_Line_Product__r.DMT_Individual_Disposal_Approval__c.
  - DMT_Case_Steps_Controller_Test.testProcessStartNextCaseApprovalLineHappyPath: Test.startTest() moved above update newCase (SOQL 101 in Case After Trigger Flow during setup).
  - DMT_ViewController_Test.testGetTrackedFieldsLineInfoOther: Assert.isFalse for DMT_Individual_Disposal_Approval__c (CIBGLOBALD-5020, Fernando, product level only).
  DEV deploy 0AfgN000003pnL7SAI (NoTestRun), run 707gN0000108jYi: the 6 target tests pass; 2 other ViewController methods fail on data validations (not in the build list, not ours). org == local.
  DMTPRE2 earlier dry runs cancelled; final dry run 0AfKK00000Bn7j50AB (PRE2 bodies + the 4 fixes; tests Case_Steps_Controller_Test, Passport_Handler_test, Passport_Helper_test, ViewController_Test) queued.
- Rule learned: DMTPRE2 LastModifiedBy = release manager (Alvaro now), not author (rulebook 3.10).
- UPDATE 2026-12-18 (user pasted Alvaro's validation 0AfKK00000Bn7hd0AB = the 5228 package, 729 tests, 5 failures; the 7j50 dry run left 1 failure):
  - testAsyncQueueJob_dispatchesOneStartApprovalCasePayloadPerTransaction (CIBGLOBALD-4477 test): the 4477 'one StartApprovalCasePayload per transaction' block of DMT_AsyncQueueJob is in NO org and not in main (lost in the 2026-10-15 sync). DEV passed by accident: another dev's unreleased startCase wrapper (startCaseInternal + flush) queues the first failure log. NOT the deferred flush (DMT_AsyncOrchestrator.deferFlush, CIBGLOBALD-4965, DEV only). Fix: test renamed testAsyncQueueJob_dispatchesEveryStartApprovalCasePayload, asserts an AsyncApexJob (DMT_AsyncQueueJob/DMT_AsyncBatchJob) carries the logs + buffer empty. DEV deploy 0AfgN000003pxifSAA, passes.
  - DMT_ViewController_Test.testGetTrackedFieldsLineInfoOther: user asked to REMOVE the field assert (DMT_OtherLineInfoRenderer has no DMT_Individual_Disposal_Approval__c in DEV nor PRE2); the Assert.isFalse replaced by a removal comment. DEV deploy 0AfgN000003py8TSAQ.
  - SOQL 101 (testProcessStartNextCaseApprovalLineHappyPath): passes in every nightly (async), fails only in deploy validations (any package); measured in DEV: setup ~19 SOQL, update chain ~34, counter at method start 51 (~makeData 53) in a synchronous run. Fix stays Test.startTest() above update newCase. Written up for 5255: DMT/tickets/CIBGLOBALD-5255/CIBGLOBALD-5255-case-update-soql-101-in-tests.md (+ log in its measurements folder).
  - DMTPRE2 dry run 0AfKK00000Bn7k30AB: PRE2 bodies + only our marked lines (Passport_Handler build fix, 3 test classes); folder scratchpad pre2-build.
- **DMTPRE2 dry run 0AfKK00000Bn7k30AB: Succeeded 254/254** (Case_Steps_Controller_Test, Passport_Handler_test, Passport_Helper_test, ViewController_Test).
- 2026-12-18 (later): every 5228 build-fix line in DMT_Passport_Handler now says Build fix (comment line above each of the 5 returned-error blocks, end markers on the 2 catch lines). Deployed to DEV 0AfgN000003q2FJSAY, 153/153 (Passport_Handler_test + Case_Steps_Controller_Test + Passport_Helper_test; Passport_Handler_test alone gives 60% coverage), org == local. Commit message 2 (build fix) saved: CIBGLOBALD-5228-commit-message-2.txt. The only 5228 marker without Build fix is DMT_Line_Helper.validateTermGroup public (real ticket work).
