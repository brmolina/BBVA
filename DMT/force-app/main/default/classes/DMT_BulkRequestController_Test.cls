/**
 * @description CIBGLOBALD-4872 - Tests of DMT_BulkRequestController (Request action, Save and Request of the bulk Edit
 *              modal, progress of a run). Data from DMT_Test_DataFactory (Treasury Lines in Draft).
 */
@IsTest
private class DMT_BulkRequestController_Test {

    @TestSetup
    static void loadTestData() {
        TriggerBypass.setBypass();
        DMT_Test_DataFactory.generateTestTreasuryLines();
        TriggerBypass.removeBypass();
    }

    private static List<DMT_Line__c> getDraftLines() {
        return [
            SELECT Id, Line_Id__c FROM DMT_Line__c
            WHERE RecordType.DeveloperName = 'TreasurySettlement' AND Status__c = :DMT_Constants.DRAFT
            WITH SYSTEM_MODE ORDER BY Line_Id__c LIMIT 2
        ];
    }

    private static DMT_LinesBulkActionController.ModifySaveRowDTO row(DMT_Line__c line) {
        DMT_LinesBulkActionController.ModifySaveRowDTO row = new DMT_LinesBulkActionController.ModifySaveRowDTO();
        row.id = line.Id;
        row.lineId = line.Line_Id__c;
        row.values = new Map<String, Object>();
        return row;
    }

    @IsTest
    static void startRequestReturnsARunAndItsProgress() {
        List<DMT_Line__c> lines = getDraftLines();

        Test.startTest();
        String runId = DMT_BulkRequestController.startRequest(new List<Id>{ lines[0].Id, lines[1].Id });
        DMT_BulkRequestController.RequestStatus status = DMT_BulkRequestController.getRequestStatus(runId);
        Test.stopTest();

        Assert.areEqual(2, status.total, 'One entry per selected Line');
        Assert.areEqual(lines[0].Line_Id__c, status.items[0].lineCode, 'Entries carry the Line code');
        Assert.isFalse(status.finished && status.pending > 0, 'Finished only when nothing is pending');
    }

    @IsTest
    static void startRequestWithoutLinesIsRejected() {
        try {
            DMT_BulkRequestController.startRequest(new List<Id>());
            Assert.fail('An empty selection must be rejected');
        } catch (AuraHandledException e) {
            Assert.isNotNull(e.getMessage(), 'The user gets a message');
        }
    }

    @IsTest
    static void saveAndRequestSavesThenStartsTheRun() {
        List<DMT_Line__c> lines = getDraftLines();

        Test.startTest();
        String runId = DMT_BulkRequestController.saveAndRequest(
            new List<DMT_LinesBulkActionController.ModifySaveRowDTO>{ row(lines[0]) }
        );
        Test.stopTest();

        DMT_BulkRequestController.RequestStatus status = DMT_BulkRequestController.getRequestStatus(runId);
        Assert.areEqual(1, status.total, 'The saved Line is requested');
    }

    @IsTest
    static void saveAndRequestRequestsNothingWhenTheSaveFails() {
        List<DMT_Line__c> lines = getDraftLines();
        TriggerBypass.setBypass();
        update as system new DMT_Line__c(Id = lines[0].Id, Status__c = DMT_Constants.PROPOSAL);
        TriggerBypass.removeBypass();

        Boolean failed = false;
        Test.startTest();
        try {
            DMT_BulkRequestController.saveAndRequest(new List<DMT_LinesBulkActionController.ModifySaveRowDTO>{ row(lines[0]) });
        } catch (AuraHandledException e) {
            failed = true;
        }
        Test.stopTest();

        Assert.isTrue(failed, 'The bulk Edit only saves Draft Lines');
        Assert.areEqual(0, [SELECT COUNT() FROM DMT_Bulk_Request_Item__c WITH SYSTEM_MODE], 'Nothing is requested');
    }
}
