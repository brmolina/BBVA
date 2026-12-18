/**
 * @description CIBGLOBALD-4872 - Queries of the bulk Request (DMT_BulkRequestService, DMT_BulkRequestController): the
 *              requested Lines and the run items (DMT_Bulk_Request_Item__c). Every query runs in system mode: the
 *              run is a background process, and the user's edit access is checked by the Lines tab rule
 *              (DMT_LinesBulkActionController.getEditableLineIds) when the run starts.
 */
public inherited sharing class DMT_BulkRequest_Selector {

    /**
     * @description CIBGLOBALD-4872 - Lines by Salesforce Id, with the fields the run, the report and the progress
     *              modal use.
     */
    public static List<DMT_Line__c> getLinesByIds(Set<Id> lineIds) {
        return [
            SELECT Id, Name, Line_Id__c, Status__c, Client__c, RecordType.DeveloperName
            FROM DMT_Line__c
            WHERE Id IN :lineIds
            WITH SYSTEM_MODE
        ];
    }

    /**
     * @description CIBGLOBALD-4872 - Pending items of any run for the given records (a record already being
     *              requested cannot join another run).
     */
    public static List<DMT_Bulk_Request_Item__c> getPendingItemsByRecordIds(Set<String> recordIds) {
        return [
            SELECT DMT_Record_Id__c
            FROM DMT_Bulk_Request_Item__c
            WHERE DMT_Record_Id__c IN :recordIds AND DMT_Status__c = :DMT_BulkRequestService.STATUS_PENDING
            WITH SYSTEM_MODE
        ];
    }

    /**
     * @description CIBGLOBALD-4872 - Pending items of one run for the given records.
     */
    public static List<DMT_Bulk_Request_Item__c> getPendingItemsOfRun(String runId, Set<String> recordIds) {
        return [
            SELECT Id, DMT_Record_Id__c, DMT_Original_Status__c, DMT_Step__c, DMT_Status__c, DMT_Error__c
            FROM DMT_Bulk_Request_Item__c
            WHERE DMT_Run_Id__c = :runId AND DMT_Record_Id__c IN :recordIds
            AND DMT_Status__c = :DMT_BulkRequestService.STATUS_PENDING
            WITH SYSTEM_MODE
        ];
    }

    /**
     * @description CIBGLOBALD-4872 - Items of a run per status: count and latest change.
     */
    public static List<AggregateResult> getItemTotalsByStatus(String runId) {
        return [
            SELECT DMT_Status__c status, COUNT(Id) total, MAX(LastModifiedDate) lastChange
            FROM DMT_Bulk_Request_Item__c
            WHERE DMT_Run_Id__c = :runId
            WITH SYSTEM_MODE
            GROUP BY DMT_Status__c
        ];
    }

    /**
     * @description CIBGLOBALD-4872 - Locks the items of a run (FOR UPDATE), so only one transaction sends the report.
     */
    public static List<DMT_Bulk_Request_Item__c> lockItemsOfRun(String runId) {
        return [
            SELECT Id FROM DMT_Bulk_Request_Item__c WHERE DMT_Run_Id__c = :runId WITH SYSTEM_MODE FOR UPDATE
        ];
    }

    /**
     * @description CIBGLOBALD-4872 - Items by Id in creation order (FOR UPDATE cannot be combined with ORDER BY).
     */
    public static List<DMT_Bulk_Request_Item__c> getItemsByIds(Set<Id> itemIds) {
        return [
            SELECT Id, DMT_Record_Id__c, DMT_Original_Status__c, DMT_Step__c, DMT_Status__c, DMT_Error__c,
                DMT_Summary_Sent__c, CreatedById
            FROM DMT_Bulk_Request_Item__c
            WHERE Id IN :itemIds
            WITH SYSTEM_MODE
            ORDER BY Name
        ];
    }

    /**
     * @description CIBGLOBALD-4872 - Items of a run created by the given user, in creation order (progress modal).
     */
    public static List<DMT_Bulk_Request_Item__c> getItemsOfRunByCreator(String runId, Id userId) {
        return [
            SELECT DMT_Record_Id__c, DMT_Status__c, DMT_Step__c, DMT_Error__c
            FROM DMT_Bulk_Request_Item__c
            WHERE DMT_Run_Id__c = :runId AND CreatedById = :userId
            WITH SYSTEM_MODE
            ORDER BY Name
        ];
    }
}
