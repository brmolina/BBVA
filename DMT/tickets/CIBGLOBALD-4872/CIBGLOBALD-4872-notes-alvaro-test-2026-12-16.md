# CIBGLOBALD-4872 - notes from Álvaro's test, 2026-12-16 (DEV)

Álvaro tests and demos to the PO on 2026-12-17; new requirements likely (e.g. the user picks the approvers). Notes
only, nothing changed.

## Line ESCD26LIN00003344ES (a5uKE000000GugxYAC), 3 runs by Álvaro
| Run started (UTC) | Step | Status | Report message |
|---|---|---|---|
| 09:58:04 | Passport | Failed | The Passport could not be refreshed: An error has occurred when calling the service. |
| 10:02:29 | Passport | Failed | same |
| 10:06:05 | Passport | Failed | same |
Line restored to Draft each time (original status Draft). The Line has a Passport (a6UKE000000L1oT2AS, created
2026-07-29), so a missing Passport is not the cause here.

## 1. Can the Request fail because the Passport does not exist yet?
Handled, with its own message at step Passport (DMT_BulkRequestService):
- the Line trigger did not refresh the Passport (DMT_Line_Helper.updatePassport_LineStatusChanged): MESSAGE_NOT_REFRESHED;
- no Passport or no saved Passport JSON: 'The line has no saved Passport.'

## 2. Step shown vs where the error happened
- Status update failures (DML) show Proposal or Approval; a refresh the trigger did not start, or a failed callout, show Passport.
- 3344: the message comes from afterPassportRefresh(refreshOk = false), i.e. the callout ran and failed. Step Passport is right in this case.

## 3. Generic report message - cause found
- Our line in DMT_Passport_Helper (outMap.put('serviceResponse', response.getBody()) // CIBGLOBALD-4872), read by
  DMT_BulkRequestService.refreshFailureMessage to show the service's own error, is GONE in DEV: Francisco López Ruiz
  deployed DMT_Passport_Helper on 2026-12-16 09:19 UTC without it (second overwrite: Fernando 2026-12-15 10:18, re-applied
  then). Without it the report falls back to the generic text.
- To do (when the user says): re-apply the one line on Francisco's version, deploy alone, and ask the Passport_Helper
  editors to keep it (it must also be in our work branch).

## 4. DES_Exceptions__b at 09:58:13 (same second as run 1 ended) - not our code
- DMT_AsyncQueueJob -> DMT_AsyncDispatcher.handleSnapshotLineVersion -> DMT_SnapshotEvaluationVersions
  .fillLastGeneratedVersionField line 415: update of the Line (DMT_LastGeneratedVersionName__c) failed with
  FIELD_CUSTOM_VALIDATION_EXCEPTION 'An error occurred while trying to update the Passport Records related to the Line.'
- That text is the custom error of the fault path in the flow AfterCreateLine (it updates the Line's Passport records;
  any failure there is replaced by this fixed message, so the real error is lost).
- A separate async job from the refresh, so our modal does not show it; it only lands in DES_Exceptions__b, with the
  flow's generic message.
- Open: whether this job and the callout failure are related; the flow should put the real fault message
  ({!$Flow.FaultMessage}) in its custom error.
