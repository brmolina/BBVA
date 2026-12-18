// ===== INICIO CAMBIO: Close Won PDF adjunto (2026-11-26) =====
/**
 * @description Payload (datos, sin lógica de ejecución propia) con los Ids de DMT_Line__c y
 *              Opportunity que acaban de llegar a Closed Won. Procesado por DMT_CloseWonPdfBatchJob
 *              vía Database.executeBatch (no Queueable): un primer intento con System.enqueueJob(this)
 *              para encadenar el procesamiento falló en real con "Too many queueable jobs added to
 *              the queue: 2" (log apex-07LgN000008jqibUAA), porque el propio "Enable Log" de iaso
 *              llama a System.enqueueJob tras su callout y ya consume el único cupo de encolado
 *              permitido desde dentro del execute() de un Queueable; nuestro re-encolado pasaba a ser
 *              el segundo intento y excedía ese límite. Database.executeBatch no comparte ese cupo,
 *              así que el chaining se hace por Batch en su lugar (ver DMT_CloseWonPdfBatchJob).
 *              CIBGLOBALD-4727 - Se procesa un render (un callout a iaso) por transacción: iaso's
 *              "Enable Log" deja un @future interno (sin callout=true) tras cualquier callout, así
 *              que un segundo callout en la misma transacción falla con "Callout not allowed from
 *              this future method" (mismo límite documentado en DES_ClientExposureService.cls).
 *              sendClosedWonWithPdf consume lineIds/oppIds de a uno, usando los campos pending* para
 *              dividir el render de una Opportunity en 2 pasos encadenados (su propio PDF y luego el
 *              de su línea Sanction) antes de enviar el correo.
 */
public without sharing class DMT_CloseWonPdfPayload implements DMT_AsyncPayload {
    public List<Id> lineIds;
    public List<Id> oppIds;

    // Estado de un render en 2 pasos: PDF de la Opportunity ya generado, falta el de su línea Sanction
    public Id pendingOppId;
    public Id pendingOppAccountId;
    public Blob pendingOppPdf;
    public Id pendingRiskLineId;

    public DMT_CloseWonPdfPayload(List<Id> lineIds, List<Id> oppIds) {
        this.lineIds = lineIds;
        this.oppIds = oppIds;
    }
}
// ===== FIN CAMBIO: Close Won PDF adjunto =====