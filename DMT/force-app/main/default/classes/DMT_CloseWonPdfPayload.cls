// ===== START OF CHANGE: Close Won PDF attachment (2026-11-26) =====
/**
 * @description Payload (data only, no execution logic of its own) with the Ids of the DMT_Line__c and
 *              Opportunity records that have just reached Closed Won. Processed by DMT_CloseWonPdfBatchJob
 *              through Database.executeBatch (not a Queueable): a first attempt with System.enqueueJob(this)
 *              to chain the processing failed in a real run with "Too many queueable jobs added to
 *              the queue: 2" (log apex-07LgN000008jqibUAA), because the iaso "Enable Log" itself
 *              calls System.enqueueJob after its callout and already uses the only enqueue slot
 *              allowed inside the execute() of a Queueable; our re-enqueue became the
 *              second attempt and exceeded that limit. Database.executeBatch does not share that slot,
 *              so the chaining is done with a Batch instead (see DMT_CloseWonPdfBatchJob).
 *              CIBGLOBALD-4727 - One render (one iaso callout) is processed per transaction: the iaso
 *              "Enable Log" leaves an internal @future (without callout=true) after any callout, so
 *              a second callout in the same transaction fails with "Callout not allowed from
 *              this future method" (same limit documented in DES_ClientExposureService.cls).
 *              sendClosedWonWithPdf consumes lineIds/oppIds one at a time, using the pending* fields to
 *              split the render of an Opportunity into 2 chained steps (its own PDF and then the PDF
 *              of its Sanction line) before sending the email.
 */
public without sharing class DMT_CloseWonPdfPayload implements DMT_AsyncCalloutPayload { // CIBGLOBALD-4872 - Enhancement fix to existing process: callout payload (DMT_AsyncCalloutPayload), one per transaction in DMT_AsyncQueueJob
    public List<Id> lineIds;
    public List<Id> oppIds;

    // State of a 2-step render: the Opportunity PDF is already generated, the PDF of its Sanction line is still missing
    public Id pendingOppId;
    public Id pendingOppAccountId;
    public Blob pendingOppPdf;
    public Id pendingRiskLineId;

    public DMT_CloseWonPdfPayload(List<Id> lineIds, List<Id> oppIds) {
        this.lineIds = lineIds;
        this.oppIds = oppIds;
    }
}
// ===== END OF CHANGE: Close Won PDF attachment =====
