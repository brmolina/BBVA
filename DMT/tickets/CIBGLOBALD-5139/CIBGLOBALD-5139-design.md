# CIBGLOBALD-5139 - Case Tasks personalization per user: technical design

Status: built and deployed in DMT_TCM_DEV on 2026-12-01, refactored 2026-12-02; UX to be validated with Diego.
Baseline of every component analysed: `CIBGLOBALD-5139-org-original/` (DMT_TCM_DEV retrieve, 2026-12-01).

## 00. Final design (2026-12-02, replaces the catalog parts of sections 0 and 4)

- **Columns live in the LWC**, as in the other DMT tables (dmt_main_table_columns.js):
  `dmt_case_tasks_alternative/dmt_case_tasks_alternative_columns.js` holds the 25 columns (17 original + 8
  Line/Opportunity, hidden by default), their formats and defaults, and the rules that merge a saved view with them
  (unknown keys dropped, new columns appended, TASK always visible, widths 45-1200, format fallback).
- **Apex only reads and stores the user's JSON**: `DMT_CaseTasksTable_Controller` (get / save / reset) +
  `DMT_UserTablePreference_Selector`. One `DMT_User_Table_Preference__c` record per user and table, owner = user,
  OWD Private, user mode, validation rule `DMT_Key_Matches_Owner_And_Table` (key = Owner Id + '_' + table key; also
  blocks Mass Transfer, tested). No record = default view; Restore default view deletes the record.
- **Data**: `DMT_Case_Steps_Selector.getCasesFromTasks` keeps its static query plus 4 fields (`DMT_Line__r.Amount__c`,
  `toLabel(opportunity_id__r.DES_Booking_Geography__c)`, `opportunity_id__r.CurrencyIsoCode`,
  `opportunity_id__r.DMT_Opportunity_amount__c`); `DMT_Case_Steps_Controller.WRAPPER_Step` gets raw dates and 8 plain
  properties for the Line/Opportunity columns (set in `setLineOppColumnValues`).
- **Removed** (also deleted from DMT_TCM_DEV): object `DMT_Table_Column__c`, classes `DMT_CaseTasksTable_DefaultColumns`,
  `DMT_UserTablePreference_Service`, `DMT_UserTablePreference_Service_Test`, the dynamic field paths and the
  `processTasksFromCases(tasks, Boolean)` overload. A new column = one entry in the columns file (+ its wrapper value).
- The screen never waits for the server: save and restore change the view at once, the record is written in the
  background, only a failure shows a toast.

## 0. What changed from the first draft (history)

| Draft | Built | Why |
|---|---|---|
| Catalog in custom metadata `DMT_Case_Task_Column__mdt` | Custom object `DMT_Table_Column__c` (Table Key `CaseTasks`, upsert key `DMT_Unique_Key__c` = `CaseTasks_<Column Key>`) | DMT_TCM_DEV and DMTPRE2 are at the org limit of custom metadata types (deploy error 'reached maximum number of custom metadata types'). Decision of the user. |
| Catalog records deployed as metadata | Default columns in code (`DMT_CaseTasksTable_DefaultColumns`); `DMT_Table_Column__c` records are optional: same Column Key replaces a default, inactive hides it, new key adds a column | No data load and no delivery step in any org. |
| Preferences read in system mode filtered by owner | Standard model: the 8 permission sets give owner access (read, create, edit, delete; no View All / Modify All) to `DMT_User_Table_Preference__c`, OWD Private, queries and DML in user mode | Plain Salesforce security; no extra layer. No record = default view; Restore default view deletes the record. |
| `DMT_Schema_Version__c` field | Removed (the JSON has its version) | Redundant. DEV cleanup in `CIBGLOBALD-5139-destructiveChanges.xml`. |
| Opportunity paths to confirm | Amount = `opportunity_id__r.DMT_Opportunity_amount__c`, Booking Geography = `opportunity_id__r.DES_Booking_Geography__c` | DMT_TCM_DEV data: standard `Amount` is 0 on DMT opportunities, `Booking__c` always empty. |
| `required-options` keeps TASK visible | TASK can move; moving it to Hidden puts it back with a message | `required-options` of the dual listbox also locks the position. |
| Column filter shows only matching children | Same rule as the existing header multi-selects: the whole case stays when the case or one of its tasks matches | Consistent behaviour between the two filter types. |
| Permission sets that show the tab (6) | Sets that grant `DMT_Case_Steps_Controller` (8): DMT_Access, DMT_Approver_Task, DMT_CommercialActivity, DMT_Integration_Analytics, DMT_Limit_Test, DMT_LineView, DMT_ReadOnly, ConsultationIT | The screen cannot load without that controller; same pattern as the sibling class. No ANS for ConsultationIT (user decision). |
| Dates formatted with the user locale | Month names in the user language, number separators in the user locale | Matches the existing server text exactly (Apex `Datetime.format` uses the language: locale es_ES + language en_US gives 24/Nov/2026). |
| Catalog empty in an org | Screen shows the original 17 hardcoded columns without the settings button | Nothing breaks if the post-deployment step is forgotten. |

Open UX points for the review with Diego (screenshots in this folder, `DMT_TCM_DEV-to-be-*`):
- Filter icon always visible in every header (Excel-like, easy to find) costs header space: labels cut a little earlier
  ('TASK STAT...'). Alternative: show the icon only on hover and when the column is filtered.
- Default header width cap of 135 px is the original one; a resized column keeps its width.
- Format list order in the settings modal: dates, then numbers, then text.

## 1. Goal

Each user configures the Case Tasks table for themselves: which columns, in which order, with which width and display
format, plus Excel-like filters per column. Everything that works today keeps working: general search, date range,
the three header multi-selects, Case link, closed-task modal, mass actions (Close the approval / Close for review),
sort, schedule summary.

## 2. How the screen works today (as-is)

| Piece | Component | Notes |
|---|---|---|
| Tab | `Case_Tasks` -> flexipage `Case_Tasks` | also renders `dmt_case_tasks_mobile` (out of scope) |
| Screen | LWC `dmt_case_tasks_alternative` | 17 columns hardcoded in JS; 4 tabs split client-side; filters; sort; mass actions |
| Table | LWC `dmt_custom_tree_grid` + `dmt_custom_tree_row` | shared with `dmt_case_tasks_recordpage` and `dmt_case_parent_tasks_recordpage` (Case record pages) |
| Data | `DMT_Case_Steps_Controller.getStepsFromUser` (cacheable) | fixed `WRAPPER_Step`; dates converted to text on the server (`dd/MMM/yyyy HH:mm:ss`, user time zone) |
| Queries | `DMT_Case_Steps_Selector` | `getTasksById`, `getCasesFromTasks` with fixed field lists |
| General search | `searchBarDatatable` (Globals, used by many FlexCards) | searches every property of every row, hidden or not. Not modified. |
| Date range | `dmt_date_intervale_search` | parses the `startDate` text |
| Header multi-selects | `dmt_multi_select_combobox` x3 | client, task status, line/opportunity |

Observed in DMT_TCM_DEV with Playwright (screenshots `DMT_TCM_DEV-as-is-*-CIBGLOBALD-5139.png`):
- Table 2288 px wide in a 1536 px area: about 11 of 17 columns visible at 1600 px, horizontal scroll for the rest.
- Header cells capped at 135 px (`.fixed-header`), most values end in '...'.
- Resize by dragging already works but is lost on reload; after a resize the next header label is clipped ('ASK STATUS').
- Expanded child rows are shifted right against the headers. Cause: `dmt_custom_tree_row.html` line 46 applies the
  indent style to every cell, not only the first one.
- The TASK link opens a new browser tab when TASK is the first column (`target=_blank`, line 33) and the same tab in
  any other column (`target=_self`, line 59).
- The expand arrow is rendered in the first cell of the row (`it.first`), whatever that column is.

## 3. Decisions (user, 2026-12-01)

1. Preferences stored in a new DMT custom object, one record per user and table.
2. The shared grid is extended with an opt-in switch; the two Case record pages keep their current behaviour.
3. Column catalog in custom metadata: the current 17 columns plus Line/Opportunity fields.
4. Column filters are saved with the view (same record, "filters" in the JSON; user decision 2026-12-03, the ticket asks for everything persisted per user). Restore default view also clears them. Each column filter can be cleared, plus a Clear all.
5. General search, date range and the 3 header multi-selects stay. All filters combine (AND).
6. TASK can be moved but not hidden. The expand arrow stays in the first visible column.
7. One configuration for the 4 tabs.
8. Mobile tab out of scope.

## 4. Data model

### 4.1 Column catalog (built as custom object `DMT_Table_Column__c`, see section 0; field names below are the same)

| Field | Type | Purpose |
|---|---|---|
| MasterLabel | standard | header label shown to the user (e.g. 'START DATE') |
| DeveloperName | standard | stable key saved in the user JSON (e.g. `StartDate`) |
| `DMT_Wrapper_Property__c` | Text(80) | property of `WRAPPER_Step` already filled by Apex (e.g. `startDate`). Used by the 17 current columns |
| `DMT_Line_Field_Path__c` | Text(255) | field path from Case when the row is a Line (e.g. `DMT_Line__r.Booking_Geography__c`) |
| `DMT_Opportunity_Field_Path__c` | Text(255) | field path from Case when the row is an Opportunity (e.g. `opportunity_id__r.DES_Booking_Geography__c`) |
| `DMT_Data_Type__c` | Picklist | Text, Link, DateTime, Date, Number, Currency, Percent, Boolean |
| `DMT_Allowed_Formats__c` | Text(255) | semicolon list of format codes offered for this column (section 6) |
| `DMT_Default_Format__c` | Text(40) | format used until the user changes it (reproduces today's look) |
| `DMT_Default_Visible__c` | Checkbox | visible for users without preferences |
| `DMT_Default_Order__c` | Number | position for users without preferences |
| `DMT_Default_Width__c` | Number | optional default width in px (empty = automatic, as today) |
| `DMT_Mandatory__c` | Checkbox | cannot be hidden (TASK) |
| `DMT_Filterable__c` / `DMT_Sortable__c` | Checkbox | per-column switches |
| `DMT_Active__c` | Checkbox | hides a column from the catalog without deleting the record |

Initial records:
- The 17 current columns, `DMT_Default_Visible__c = true`, same order and labels as today. Their values keep coming from
  the wrapper properties, so a user without preferences sees exactly today's table.
- Line/Opportunity columns, hidden by default:

| Column | Line path | Opportunity path | Type |
|---|---|---|---|
| Booking Geography | `DMT_Line__r.Booking_Geography__c` | `opportunity_id__r.DES_Booking_Geography__c` | Text (picklist label) |
| Currency | `DMT_Line__r.CurrencyIsoCode` | `opportunity_id__r.CurrencyIsoCode` | Text |
| Amount | `DMT_Line__r.Amount__c` | `opportunity_id__r.Amount` | Currency |
| Line Term | `DMT_Line__r.Line_Term__c` | (empty) | Text |
| Line Start Date | `DMT_Line__r.Start_Date__c` | (empty) | Date |
| Line End Date | `DMT_Line__r.End_Date__c` | (empty) | Date |
| Product Area | (empty) | `opportunity_id__r.DMT_Product_Area__c` | Text (picklist label) |
| Line/Opp Date to Proposal | `DMT_LineOppDateToProposal__c` | `DMT_LineOppDateToProposal__c` | DateTime |

To confirm with the business: Opportunity path for Amount (`Amount` vs `DMT_Opportunity_amount__c`) and Booking
Geography (`DES_Booking_Geography__c` vs `Booking__c`). Line/Opp Date to Proposal is already queried and sent but not shown.

A future column = one new metadata record (plus the field read access the users already have). No code change, as long
as the field is reachable from Case.

### 4.2 Custom object `DMT_User_Table_Preference__c`

| Field | Type | Purpose |
|---|---|---|
| OwnerId | standard | the user |
| `DMT_Table_Key__c` | Text(80) | `CaseTasks` (lets other DMT tables reuse the object later) |
| `DMT_Unique_Key__c` | Text(100), External Id, unique | `<UserId>_<TableKey>`, used for upsert |
| `DMT_Preferences__c` | Long Text(131072) | JSON below |
| `DMT_Schema_Version__c` | Number | JSON version, for future migrations |

Sharing: Private OWD, no sharing rules. Apex reads and writes it in system mode, always filtered by
`OwnerId = UserInfo.getUserId()`, so a user can only ever touch their own record and no object permission is needed
in any permission set.

JSON (order of the array = column order):
```json
{
  "version": 1,
  "columns": [
    { "key": "Task", "visible": true, "width": 260, "format": "link" },
    { "key": "StartDate", "visible": true, "width": null, "format": "datetime_short" },
    { "key": "Amount", "visible": false, "width": null, "format": "currency_compact" }
  ]
}
```

Merge rules when the catalog changes: a saved key that no longer exists or is inactive is ignored; a catalog column
missing from the saved JSON is appended at the end with its default visibility; a saved format that is no longer
allowed falls back to the default format; the mandatory column is forced visible.

## 5. Apex

### 5.1 Preferences (new)
- `DMT_UserTablePreference_Selector`: `getPreference(Id ownerId, String tableKey)` `WITH SYSTEM_MODE`; `getColumns()`
  reads the active `DMT_Case_Task_Column__mdt` records.
- `DMT_UserTablePreference_Service`: builds the catalog DTO, validates the JSON received from the LWC (known keys,
  allowed formats, mandatory column visible, widths between 45 and 1200 px), upserts with
  `Database.upsert(record, DMT_Unique_Key__c, true, AccessLevel.SYSTEM_MODE)`, deletes on reset.
- AuraEnabled methods (not cacheable): `getCaseTasksTableConfig()` returns catalog + saved preferences in one call;
  `saveCaseTasksTablePreferences(String preferencesJson)`; `resetCaseTasksTablePreferences()`.
  Where they live: see open point 9.1.

### 5.2 Data source (`DMT_Case_Steps_Controller.getStepsFromUser`)
- `WRAPPER_Step` gets two new properties, the existing ones untouched (the date range filter and the general search
  keep reading them):
  - `startDateValue`, `endDateValue` (Datetime): raw values, so the LWC can format and sort them.
  - `extraValues` (Map<String, Object>): one entry per catalog column that has a field path, keyed by DeveloperName.
- `DMT_Case_Steps_Selector.getCasesFromTasks` gets an overload with a `Set<String> extraFields` parameter: the same
  query with the catalog paths added. The old signature delegates to the new one with an empty set. No new query:
  SOQL count per load does not change. Paths are validated with `Schema` describe before they go into the query;
  an invalid path is skipped and logged once. The query keeps `WITH USER_MODE` (field-level security of the user applies).
- All catalog fields are sent on every load, visible or not. The list is small and the result stays cacheable, so
  adding a column in the settings modal shows it at once without a server call.
- Picklists sent as labels (`toLabel` / describe), the same way the current columns show labels.

### 5.3 Exception logging
- Today `processTasksFromCases` and `getFieldValueFromPath` call `DES_Exception_Utils.logException`, which runs
  `System.enqueueJob(new ExceptionInsertQueueable(...))` once per call, without checking the queueable limit.
- Both calls sit inside the per-task loop. One wrong path in an approver member's `DMT_FieldsHistoryView__c` logs once
  per task: with more than 50 tasks the 51st `enqueueJob` throws 'Too many queueable jobs added to the queue', which
  cannot be caught, and the whole Case Tasks load fails.
- Change (only in the methods touched by the ticket): `DMT_AsyncOrchestrator.enqueue(new DMT_LogExceptionPayload(...))`
  inside the loop and one `DMT_AsyncOrchestrator.flush()` at the end of `getStepsFromUser`. One async job per
  transaction whatever the number of errors; no job at all when nothing fails (same as today).
- Daily async limit: each logged error still costs one async execution on either path (the orchestrator uses a batch
  with scope 1 when there are several payloads), so the daily count is about the same. The gain is the per-transaction
  limit: the screen no longer fails.
- To verify in DEV during implementation: `getStepsFromUser` is `cacheable=true`; check that enqueueing an async job
  from it is accepted (today's code does the same thing on the same path). If the platform refuses it, the log entries
  are collected and returned to the LWC, which logs them through a non-cacheable call.

## 6. Display formats

Formatting happens in the browser, in the user's locale and time zone (`@salesforce/i18n`). The stored value never changes.

| Data type | Format codes (label) | Default |
|---|---|---|
| DateTime | `datetime_full` (24/Nov/2026 15:12:47), `datetime_short` (24/Nov/2026 15:12), `date` (24/Nov/2026), `date_numeric` (24/11/2026), `datetime_numeric` (24/11/2026 15:12) | `datetime_full` (today's look) |
| Date | `date`, `date_numeric`, `date_long` (24 November 2026) | `date` |
| Number | `number_auto`, `number_0`, `number_2`, `number_compact` (1.2M) | `number_auto` |
| Currency | `currency_code` (EUR 1,250,000.00), `currency_0` (EUR 1,250,000), `currency_compact` (EUR 1.25M), `number_2` (no code) | `currency_code` |
| Percent | `percent_0`, `percent_2` | `percent_2` |
| Text | `text_truncate` (one line with '...' and tooltip), `text_wrap` (all text, row grows) | `text_truncate` |
| Link (TASK, LINE/OPP NAME) | `link` | `link` |
| Boolean | `boolean_yesno`, `boolean_icon` (check icon) | `boolean_yesno` |

Thousands and decimal separators follow the user's Salesforce locale. Numbers and dates are sorted and filtered by
the raw value, never by the formatted text.

## 7. User interface

### 7.1 Toolbar (`dmt_case_tasks_alternative`)
- New icon button 'Table settings' (`utility:settings`) next to the Schedule summary bell.
- When column filters are active, a line above the table shows one pill per filtered column
  ('Task status: Pending, Approval' with an x to clear that column) and a 'Clear all filters' link.
  This line does not show when no column filter is active, so the screen looks as it does today.

### 7.2 Settings modal (new LWC `dmt_table_settings_modal`, LightningModal)
- Columns: `lightning-dual-listbox` (Available / Visible, up and down buttons for order). TASK is a required option:
  it is always in Visible and cannot be moved out.
- Formats: for each visible column with more than one format, a combobox with the allowed formats and a live preview
  of a real value from the user's own rows.
- Widths: 'Reset column widths' link (back to automatic).
- Footer: 'Restore default view' (deletes the preference record after a confirmation), Cancel, Save.
- Save applies at once to the 4 tabs, without reloading the data.

### 7.3 Column filters (grid header, new LWC `dmt_column_filter`)
- A small filter icon in each filterable header, highlighted when that column is filtered. The click opens a popover
  (Excel style) and does not trigger the sort; clicking the label still sorts.
- Popover: search box over the values, 'Select all', a checkbox list of the distinct values with the number of rows
  for each, '(Blanks)' entry, buttons Clear and Apply.
- Values offered: the distinct values of the rows that pass the other active filters (search, date range, header
  multi-selects, other column filters), across the 4 tabs, so the user never sees a value that would give no rows.
- Value list per type: Text and picklists sorted A-Z; DateTime and Date grouped by day in the chosen format, newest
  first; Number and Currency sorted numerically; Boolean Yes / No.
- Tree rule, same as the header multi-selects today: a case row stays when the row itself or one of its child tasks
  matches; the matching children are shown expanded.
- Filters survive tab changes, data reloads and new visits (saved in DMT_User_Table_Preference__c with the view; the
  filter icon is blue and the pills show on arrival).

### 7.4 Resize
- Same drag as today (handle on the right edge of each header), saved automatically 1 second after the user releases
  the mouse (no toast unless the save fails).
- Fix the clipped header label after resize and the child-row offset (indent only on the first cell).
- Minimum 45 px, maximum 1200 px. The table keeps its horizontal scroll; the header stays fixed while scrolling.

### 7.5 TASK column anywhere
- The expand arrow stays in the first visible column.
- The TASK link keeps today's behaviour wherever the column is: open Case in a new browser tab (`_blank`) when the
  case is open, 'Task detail' modal when it is finished. The LINE/OPP NAME link keeps `_self`.
  (Today the target depends on the position, see section 2; with this change it depends on the column.)

## 8. Grid changes (`dmt_custom_tree_grid`, `dmt_custom_tree_row`)

All new behaviour sits behind a new `@api enable-personalization` (default false). The Case record pages do not set it.
- New inputs: `initial-widths`, `column-filters` (active values per column, to highlight icons).
- New events: `columnresizeend` (field, width), `columnfilterchange` (field, values).
- Cells: a column-type and format aware renderer (shared formatter module `dmt_table_formatter`) when personalization
  is on; current rendering when off.
- Bug fixes that also help the record pages (no behaviour change, only layout): child-row indent on the first cell
  only; clipped header label. To be confirmed with the user before applying them outside the switch.

## 9. Open points for review (resolved 2026-12-01: 9.1 new controller + 8 permission sets, no ANS; 9.2 see section 0; 9.4 fixes applied for all grid users)

9.1 Where the new AuraEnabled methods live. A new controller class needs class access in the permission sets that
give the Case Tasks tab today: `DMT_Access`, `DMT_Approver_Task`, `DMT_ReadOnly`, `DMT_Integration_Analytics`,
`DMT_Approver_Configuration` (tab DefaultOff) and `ConsultationIT`. `ConsultationIT` is not a DMT permission set, so
changing it needs an ANSReview ticket (N1). Alternative: expose the three methods in `DMT_Case_Steps_Controller`
(already granted in all those sets) with the logic in the new service: no permission set change at all.
9.2 Opportunity paths for Amount and Booking Geography (section 4.1).
9.3 UX to validate with screenshots and with Diego: filter popover look, settings modal, pills line, format list.
9.4 Should the bug fixes of section 8 also apply to the Case record pages (outside the switch)?

## 10. Components (draft manifest order)

1. CustomObject `DMT_User_Table_Preference__c` + its CustomFields
2. CustomMetadata type `DMT_Case_Task_Column__mdt` + fields, then CustomMetadata records
3. ApexClass `DMT_UserTablePreference_Selector`, `DMT_UserTablePreference_Service`, `DMT_Case_Steps_Selector`,
   `DMT_Case_Steps_Controller` (+ the new controller if 9.1 goes that way), test classes
4. LWC `dmt_table_formatter`, `dmt_column_filter`, `dmt_table_settings_modal`, `dmt_custom_tree_row`,
   `dmt_custom_tree_grid`, `dmt_case_tasks_alternative`
5. PermissionSet(s) only if 9.1 needs them

## 11. Test plan

- Apex: service tests (save, read, reset, merge with catalog changes, invalid JSON, other user's record never
  returned), selector overload, controller (extra values, raw dates, invalid path logged once, log via orchestrator).
  Test data per the DMT test architecture guide.
- Playwright regression in DMT_TCM_DEV, before and after:
  - user without preferences sees today's table (same 17 headers, same order, same values);
  - hide / show / reorder columns, TASK cannot be removed, TASK moved still opens Case / Task detail;
  - formats per type; resize saved after reload; restore default view;
  - column filter single value, several values, several columns, combined with search, date range and header
    multi-selects; Clear per column and Clear all; values list reacts to other filters;
  - mass actions: Close the approval and Close for review with filters and hidden columns;
  - two users: preferences of one do not change the other's;
  - Case record pages (`dmt_case_tasks_recordpage`, `dmt_case_parent_tasks_recordpage`) unchanged;
  - 1366 px and 1920 px widths.

## 12. Effort (estimate, 10 days)

| Block | Days |
|---|---|
| Data model, CMDT records, preference service + tests | 1.5 |
| Data source changes (extra fields, raw dates, logging) + tests | 1.5 |
| Grid: personalization switch, formatter, resize save, TASK anywhere, layout fixes | 2 |
| Settings modal | 1.5 |
| Column filters (popover, cascading values, tree rule, pills) | 2 |
| Playwright regression, fixes, documentation and ticket note | 1.5 |
