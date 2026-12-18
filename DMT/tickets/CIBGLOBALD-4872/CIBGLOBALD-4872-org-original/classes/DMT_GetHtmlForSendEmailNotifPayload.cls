public class DMT_GetHtmlForSendEmailNotifPayload implements DMT_AsyncPayload {
    public Id recordId { get; set; }
    public String viewType { get; set; }

    public DMT_GetHtmlForSendEmailNotifPayload(Id recordId, String viewType) {
        this.recordId = recordId;
        this.viewType = viewType;
    }
}