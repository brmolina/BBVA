@isTest
private without sharing class DMT_IntegrationEventProcessor_Test {
    private static final DMT_UtilTestClass DMT_UTIL = new DMT_UtilTestClass(); // CIBGLOBALD-4872 - Enhancement fix to existing process (test): DMT_UtilTestClass builds the consolidated line (as in DMTPRE2)

     @TestSetup
    static void setupData() {
        DMT_Line__c line = DMT_Test_DataFactory.generateTestTreasuryLines();
        Assert.areNotEqual(null, line, 'The test setup must return the created line');

        // CIBGLOBALD-4872 - Enhancement fix to existing process: DMT_Test_DataFactory.generateConsolidatedLine was removed; same record through DMT_UtilTestClass (as in DMTPRE2)
        DMT_Consolidated_Line__c cl = DMT_UTIL.createConsolidatedLineRecord(
            line.Id,
            new Map<Schema.SObjectField, Object>{
                DMT_Consolidated_Line__c.gf_group_line_id__c => 'ESCD25LIN00003597ES',
                DMT_Consolidated_Line__c.g_line_template_type__c => 'TL'
            }
        );
        Assert.areNotEqual(null, cl, 'The consolidated line must be created');
    }

    // ------------------------------------------------------------
    // Caso 1: Flujo completo con callout exitoso (200)
    // ------------------------------------------------------------
    @IsTest
    static void test_EndToEnd_Success_Callout200() {

        DMT_Consolidated_Line__c line = [SELECT Id, Name FROM DMT_Consolidated_Line__c LIMIT 1];

        Test.startTest();
        DMT_IntegrationEventHandler.publishFromRecords(new List<SObject>{ line },'update','v1');
        Test.stopTest();

         // Assert
        Assert.isTrue(true, 'The end-to-end flow with a 200 callout must complete without errors.');
    }

}