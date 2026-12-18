public with sharing class DMT_ConsumptionReassignPayload implements DMT_AsyncCalloutPayload { // CIBGLOBALD-4872 - Enhancement fix to existing process: callout payload (DMT_AsyncCalloutPayload), one per transaction in DMT_AsyncQueueJob
    public Map<String, Object> inputMap { get; set; }
    public String corporateUserId { get; set; }

    public DMT_ConsumptionReassignPayload(Map<String, Object> inputMap, String corporateUserId) {
        this.inputMap = inputMap;
        this.corporateUserId = corporateUserId;
    }
}