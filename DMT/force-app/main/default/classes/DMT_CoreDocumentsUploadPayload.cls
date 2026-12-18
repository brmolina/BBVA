public class DMT_CoreDocumentsUploadPayload implements DMT_AsyncCalloutPayload { // CIBGLOBALD-4872 - Enhancement fix to existing process: callout payload (DMT_AsyncCalloutPayload), one per transaction in DMT_AsyncQueueJob
    public Id     sfRecordId;
    public String fileBaseName;
    public String pdfBase64;

    public DMT_CoreDocumentsUploadPayload(Id sfRecordId, String fileBaseName, String pdfBase64) {
        this.sfRecordId   = sfRecordId;
        this.fileBaseName = fileBaseName;
        this.pdfBase64    = pdfBase64;
    }
}