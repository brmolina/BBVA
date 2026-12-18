public with sharing class DMT_PassportPayload implements DMT_AsyncCalloutPayload { // CIBGLOBALD-4872 - Enhancement fix to existing process: callout payload (DMT_AsyncCalloutPayload), one per transaction in DMT_AsyncQueueJob
    public Id recordId { get; set; }
    public Id clientId { get; set; }
    public Id initiatingUserId { get; private set; }
    public String serviceName { get; set; } // 'DMTO_EvaluationLine' / 'DMTO_EvaluationOpportunity' / etc
    public String bulkRequestRunId { get; set; } // CIBGLOBALD-4872 - set only for a bulk Request run: the refresh then starts the approval Case (DMT_BulkRequestService)

    public DMT_PassportPayload(Id recordId, Id clientId, String serviceName) {
        this.initiatingUserId = UserInfo.getUserId();
        this.recordId = recordId;
        this.clientId = clientId;
        this.serviceName = serviceName;
    }
}