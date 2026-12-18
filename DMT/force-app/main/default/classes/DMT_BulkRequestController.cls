/**
 * @description CIBGLOBALD-4872 - Entry points of the bulk Request (send Draft Lines to Approval and start their first
 *              approval Case) for the Deal Management lines tab:
 *              - startRequest: Request action of the Multi-actions (dmtLinesManagementContent).
 *              - saveAndRequest: Save and Request button of the bulk Edit modal (dmt_modify_modal), used by Modify and
 *                Renew and Modify: saves with DMT_LinesBulkActionController.saveModifiedLines and starts the run in
 *                the same transaction (a failed save requests nothing).
 *              - getRequestStatus: progress of a run, polled by dmt_bulk_request_progress.
 *              The run itself is DMT_BulkRequestService.
 */
public with sharing class DMT_BulkRequestController {

    /**
     * @description CIBGLOBALD-4872 - Starts a run for the selected records (Lines today; the service rejects
     *              Opportunities until they are implemented).
     * @param recordIds Salesforce Ids of the selected records.
     * @return The run Id.
     */
    @AuraEnabled
    public static String startRequest(List<Id> recordIds) {
        try {
            return DMT_BulkRequestService.startRequest(recordIds);
        } catch (DMT_BulkRequestService.BulkRequestException e) {
            throw new AuraHandledException(e.getMessage());
        }
    }

    /**
     * @description CIBGLOBALD-4872 - Saves the bulk Edit rows (same save as the modal's Save button) and starts a run
     *              for the same Lines.
     * @param rows Rows built by dmt_modify_modal, as for DMT_LinesBulkActionController.saveModifiedLines.
     * @return The run Id.
     */
    @AuraEnabled
    public static String saveAndRequest(List<DMT_LinesBulkActionController.ModifySaveRowDTO> rows) {
        DMT_LinesBulkActionController.saveModifiedLines(rows);
        List<Id> lineIds = new List<Id>();
        for (DMT_LinesBulkActionController.ModifySaveRowDTO row : rows) {
            lineIds.add(row.id);
        }
        return startRequest(lineIds);
    }

    /**
     * @description CIBGLOBALD-4872 - Progress of a run started by the current user: one entry per Line with its
     *              result, step and message, and the totals.
     * @param runId Run Id returned by startRequest or saveAndRequest.
     */
    @AuraEnabled
    public static RequestStatus getRequestStatus(String runId) {
        RequestStatus status = new RequestStatus();
        status.runId = runId;
        Id currentUserId = UserInfo.getUserId();
        List<DMT_Bulk_Request_Item__c> items = DMT_BulkRequest_Selector.getItemsOfRunByCreator(runId, currentUserId);
        Set<Id> recordIds = new Set<Id>();
        for (DMT_Bulk_Request_Item__c item : items) {
            recordIds.add(Id.valueOf(item.DMT_Record_Id__c));
        }
        Map<Id, DMT_Line__c> lineById = new Map<Id, DMT_Line__c>(DMT_BulkRequest_Selector.getLinesByIds(recordIds));
        for (DMT_Bulk_Request_Item__c item : items) {
            DMT_Line__c line = lineById.get(Id.valueOf(item.DMT_Record_Id__c));
            RequestItem entry = new RequestItem();
            entry.recordId = item.DMT_Record_Id__c;
            entry.name = line?.Name;
            entry.lineCode = line?.Line_Id__c;
            entry.status = item.DMT_Status__c;
            entry.step = item.DMT_Step__c;
            entry.message = item.DMT_Error__c;
            status.items.add(entry);
            if (item.DMT_Status__c == DMT_BulkRequestService.STATUS_DONE) {
                status.done++;
            } else if (item.DMT_Status__c == DMT_BulkRequestService.STATUS_FAILED) {
                status.failed++;
            } else {
                status.pending++;
            }
        }
        status.total = items.size();
        status.finished = status.total > 0 && status.pending == 0;
        return status;
    }

    public class RequestStatus {
        @AuraEnabled public String runId;
        @AuraEnabled public Integer total = 0;
        @AuraEnabled public Integer done = 0;
        @AuraEnabled public Integer failed = 0;
        @AuraEnabled public Integer pending = 0;
        @AuraEnabled public Boolean finished = false;
        @AuraEnabled public List<RequestItem> items = new List<RequestItem>();
    }

    public class RequestItem {
        @AuraEnabled public String recordId;
        @AuraEnabled public String name;
        @AuraEnabled public String lineCode;
        @AuraEnabled public String status;
        @AuraEnabled public String step;
        @AuraEnabled public String message;
    }
}
