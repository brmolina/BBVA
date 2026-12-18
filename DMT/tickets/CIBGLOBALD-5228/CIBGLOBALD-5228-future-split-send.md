# CIBGLOBALD-5228 - Possible follow-up: send the Process request in parts

Status: not built. The user decided on 2026-12-17 to leave it documented for a future ticket.

## The limit it would remove

Process sends the whole load (lines and their products) to `DMT_BulkImportController.processImport` in one Lightning
request. Salesforce refuses requests above a certain size (believed to be about 4 MB, not measured). The screen therefore
stops at `MAX_PROCESS_JSON_CHARS` = 3,500,000 characters (`dmt_bulk_import.js`). From the moment the files load, Process is
disabled and a red message next to it explains why (`loadTooLargeText`).

Measured in DMT_TCM_DEV (2026-12-17):

| Load | Size | Result |
|---|---|---|
| 1,200 lines, 2,898 RLT, 2,781 LPI | under 3,500 KB | Processed in 166 s; the result matched the preview in all three tables |
| 1,900 lines, 4,601 RLT, 4,407 LPI | ~3,400 KB | Processed in 212 s; every unit went through the batch |
| 2,000 lines, 4,869 RLT, 4,644 LPI | 3,577 KB | Refused by the size limit; Process disabled with the message |

With products shaped like Diego's PREPRO load, the size limit stops a load at about 1,950 lines, below the 2,000-line cap.
It only matters for loads with many products per line (for example 1,000 lines with 10 products each).

## Design

1. The browser splits the units (`_buildUnits`) into parts of about 1 MB. A unit is one line with all its Risk Line Terms
   and Line Product Items (keys `DMT_BulkImportBatch.UNIT_LINE / UNIT_RLT / UNIT_LPI`). A part always ends after a whole
   unit, so a line and its products are never in different parts.
2. Each part is sent to a new Apex method and saved as a private `ContentVersion`, owned by the running user, with the
   title `Bulk Import <load id> - part n of N`. These Files count against file storage, not data storage. The screen
   shows "Sending part n of N".
3. One final call passes the ContentVersion Ids to Process. Apex starts the same `DMT_BulkImportBatch`, which reads the
   parts in order as one list of units in `start()`. From there the batch works as today: 10 units per transaction,
   progress events, polling of the job, and per-row results. Once this call has gone through, the job finishes even if
   the user closes the page.
4. Clean-up:
   - The batch deletes its Files in `finish()`. This step runs even when some lines failed.
   - If the final call fails, the screen deletes the parts it sent.
   - Every Process call first deletes Bulk Import part Files older than 1 hour, from any user, in system mode. This covers
     a page closed during the send and an aborted job.
5. When this is built, the 3,500 KB check is removed. Only the 2,000-line and 10,000-product-row caps remain.

The batch scope stays at 10 units per transaction. Measured at that scope, the busiest transaction used 90 of 200 SOQL
queries, 59 of 150 DML statements and 1.2 s of CPU. At 20 units the SOQL count would come close to the limit.

## Risk to measure first

The batch `start()` holds the whole load in memory: the File bodies, the joined text, and the parsed units. This is proven
up to ~3,400 KB within the 12 MB asynchronous heap. Run the 2,000-line load at 3,577 KB and a load of about 6 MB in DEV.
If the heap runs out, parse the parts one at a time in `start()` and append their units to the list, so the whole text is
never held at once.

## Work

- Apex:
  - an `uploadPart` method;
  - `processImport` taking the part Ids;
  - the batch reading the parts and deleting them in `finish()`;
  - the orphan clean-up.
- Tests for each of these.
- LWC: the sending loop with its progress text, and deleting the sent parts on failure.
- DEV volume run: the 2,000-line files at 3,577 KB. Then delete what the run creates, and run the UI checks
  (`scripts/CIBGLOBALD-5228-ui-checks.py`) again.
