/**
 * @description CIBGLOBALD-4872 - Tests of DMT_BulkRequest_Selector. Lines from DMT_Test_DataFactory (Treasury Lines in
 *              Draft); run items built here (DMT_Bulk_Request_Item__c has no DMT_UtilTestClass builder).
 */
@IsTest
private class DMT_BulkRequest_Selector_Test {

    private static final String RUN_ID = 'selector-run-4872';
    private static final String OTHER_RUN_ID = 'selector-other-run-4872';

    @TestSetup
    static void loadTestData() {
        TriggerBypass.setBypass();
        DMT_Test_DataFactory.generateTestTreasuryLines();
        TriggerBypass.removeBypass();

        List<DMT_Line__c> lines = getLines();
        insert as system new List<DMT_Bulk_Request_Item__c>{
            buildItem(RUN_ID, lines[0].Id, DMT_BulkRequestService.STATUS_PENDING),
            buildItem(RUN_ID, lines[1].Id, DMT_BulkRequestService.STATUS_FAILED),
            buildItem(OTHER_RUN_ID, lines[1].Id, DMT_BulkRequestService.STATUS_DONE)
        };
    }

    private static List<DMT_Line__c> getLines() {
        return [
            SELECT Id, Name, Line_Id__c, Status__c
            FROM DMT_Line__c
            WHERE RecordType.DeveloperName = 'TreasurySettlement'
            WITH SYSTEM_MODE
            ORDER BY Line_Id__c
            LIMIT 2
        ];
    }

    private static DMT_Bulk_Request_Item__c buildItem(String runId, Id recordId, String status) {
        return new DMT_Bulk_Request_Item__c(
            DMT_Run_Id__c = runId,
            DMT_Record_Id__c = recordId,
            DMT_Original_Status__c = DMT_Constants.DRAFT,
            DMT_Step__c = DMT_BulkRequestService.STATUS_PENDING == status ? DMT_BulkRequestService.STEP_START : DMT_BulkRequestService.STEP_CASE,
            DMT_Status__c = status
        );
    }

    @IsTest
    static void getLinesByIdsReturnsTheRequestedLinesWithTheirFields() {
        List<DMT_Line__c> lines = getLines();

        Test.startTest();
        List<DMT_Line__c> result = DMT_BulkRequest_Selector.getLinesByIds(new Set<Id>{ lines[0].Id });
        Test.stopTest();

        Assert.areEqual(1, result.size(), 'Only the requested Line is returned');
        Assert.areEqual(lines[0].Id, result[0].Id, 'The requested Line');
        Assert.areEqual(lines[0].Line_Id__c, result[0].Line_Id__c, 'Line code read for the progress modal');
        Assert.areEqual('TreasurySettlement', result[0].RecordType.DeveloperName, 'Record type read for the request check');
        Assert.isNotNull(result[0].Status__c, 'Status read for the request check');
    }

    @IsTest
    static void pendingItemQueriesReturnOnlyPendingItems() {
        List<DMT_Line__c> lines = getLines();
        Set<String> recordIds = new Set<String>{ String.valueOf(lines[0].Id), String.valueOf(lines[1].Id) };

        Test.startTest();
        List<DMT_Bulk_Request_Item__c> anyRun = DMT_BulkRequest_Selector.getPendingItemsByRecordIds(recordIds);
        List<DMT_Bulk_Request_Item__c> ofRun = DMT_BulkRequest_Selector.getPendingItemsOfRun(RUN_ID, recordIds);
        List<DMT_Bulk_Request_Item__c> ofOtherRun = DMT_BulkRequest_Selector.getPendingItemsOfRun(OTHER_RUN_ID, recordIds);
        Test.stopTest();

        Assert.areEqual(1, anyRun.size(), 'Only the Pending item, whatever the run');
        Assert.areEqual(String.valueOf(lines[0].Id), anyRun[0].DMT_Record_Id__c, 'The Pending item is the first Line');
        Assert.areEqual(1, ofRun.size(), 'The Pending item of the run');
        Assert.areEqual(DMT_Constants.DRAFT, ofRun[0].DMT_Original_Status__c, 'Original status read for the restore');
        Assert.isTrue(ofOtherRun.isEmpty(), 'The other run has no Pending item');
    }

    @IsTest
    static void runItemQueriesReturnTotalsLockAndCreationOrder() {
        Test.startTest();
        List<AggregateResult> totals = DMT_BulkRequest_Selector.getItemTotalsByStatus(RUN_ID);
        List<DMT_Bulk_Request_Item__c> locked = DMT_BulkRequest_Selector.lockItemsOfRun(RUN_ID);
        List<DMT_Bulk_Request_Item__c> ordered = DMT_BulkRequest_Selector.getItemsByIds(
            new Map<Id, DMT_Bulk_Request_Item__c>(locked).keySet()
        );
        List<DMT_Bulk_Request_Item__c> mine = DMT_BulkRequest_Selector.getItemsOfRunByCreator(RUN_ID, UserInfo.getUserId());
        List<DMT_Bulk_Request_Item__c> otherUser = DMT_BulkRequest_Selector.getItemsOfRunByCreator(RUN_ID, null);
        Test.stopTest();

        Map<String, Integer> totalByStatus = new Map<String, Integer>();
        for (AggregateResult row : totals) {
            totalByStatus.put((String) row.get('status'), (Integer) row.get('total'));
            Assert.isNotNull(row.get('lastChange'), 'Latest change per status');
        }
        Assert.areEqual(1, totalByStatus.get(DMT_BulkRequestService.STATUS_PENDING), 'One Pending item in the run');
        Assert.areEqual(1, totalByStatus.get(DMT_BulkRequestService.STATUS_FAILED), 'One Failed item in the run');
        Assert.isFalse(totalByStatus.containsKey(DMT_BulkRequestService.STATUS_DONE), 'The other run is not counted');
        Assert.areEqual(2, locked.size(), 'Every item of the run is locked');
        Assert.areEqual(2, ordered.size(), 'Every locked item is read');
        Assert.areEqual(DMT_BulkRequestService.STATUS_PENDING, ordered[0].DMT_Status__c, 'Creation order (Name)');
        Assert.areEqual(UserInfo.getUserId(), ordered[0].CreatedById, 'Creator read for the report email');
        Assert.areEqual(2, mine.size(), 'The items of the run created by the current user');
        Assert.isTrue(otherUser.isEmpty(), 'No item for another creator');
    }
}
