public class DMT_GetHtmlForSendEmailNotifPayload implements DMT_AsyncCalloutPayload { // CIBGLOBALD-4872 - Enhancement fix to existing process: callout payload (DMT_AsyncCalloutPayload), one per transaction in DMT_AsyncQueueJob
    public Id recordId { get; set; }
    public String viewType { get; set; }

    public DMT_GetHtmlForSendEmailNotifPayload(Id recordId, String viewType) {
        this.recordId = recordId;
        this.viewType = viewType;
    }
}