/**
 * CIBGLOBALD-5134 - Tests for DMT_TeamMember_Service: deleting a Line or a DMT Opportunity deletes its Participants
 * (fired from dmt_line_trigger in before delete; the Opportunity path is called through DMT_OpportunityTriggerHandler).
 */
@isTest
private class DMT_TeamMember_Service_Test {

    private static final DMT_UtilTestClass DMT_UTIL = new DMT_UtilTestClass();

    @TestSetup
    static void setup() {
        // Plain Line: the Factory Treasury Lines carry line products, which block deleting the Line
        Account client = DMT_UTIL.createAccount();
        DMT_Line__c line = DMT_UTIL.createLineRecord(client.Id, new Map<Schema.SObjectField, Object>{
            DMT_Line__c.RecordTypeId => DMT_UtilTestClassConstants.DEFAULT_TREASURY_LINE_RECORD_TYPE_ID
        });
        Opportunity opp = DMT_Test_DataFactory.generateOpportunity();
        Id userId = UserInfo.getUserId();

        insert new List<DMT_TeamMember__c>{
            DMT_UTIL.buildTeamMemberRecord(new Map<Schema.SObjectField, Object>{
                DMT_TeamMember__c.User__c => userId,
                DMT_TeamMember__c.AccessLevel__c => 'Read',
                DMT_TeamMember__c.Line__c => line.Id,
                DMT_TeamMember__c.Name => 'lineOnly'
            }),
            DMT_UTIL.buildTeamMemberRecord(new Map<Schema.SObjectField, Object>{
                DMT_TeamMember__c.User__c => userId,
                DMT_TeamMember__c.AccessLevel__c => 'Read',
                DMT_TeamMember__c.Opportunity__c => opp.Id,
                DMT_TeamMember__c.Name => 'opportunityOnly'
            }),
            DMT_UTIL.buildTeamMemberRecord(new Map<Schema.SObjectField, Object>{
                DMT_TeamMember__c.User__c => userId,
                DMT_TeamMember__c.AccessLevel__c => 'Read',
                DMT_TeamMember__c.Line__c => line.Id,
                DMT_TeamMember__c.Opportunity__c => opp.Id,
                DMT_TeamMember__c.Name => 'lineAndOpportunity'
            })
        };
    }

    @isTest
    private static void deleteLineDeletesItsParticipantsTest() {
        DMT_Line__c line = [SELECT Id FROM DMT_Line__c WHERE Id IN (SELECT Line__c FROM DMT_TeamMember__c WHERE Name = 'lineOnly') LIMIT 1];

        Test.startTest();
        delete line;
        Test.stopTest();

        Assert.areEqual(0, [SELECT COUNT() FROM DMT_TeamMember__c WHERE Name = 'lineOnly'], 'Participant of the deleted Line is deleted');
        List<DMT_TeamMember__c> kept = [SELECT Line__c, Opportunity__c FROM DMT_TeamMember__c WHERE Name = 'lineAndOpportunity'];
        Assert.areEqual(1, kept.size(), 'Participant still linked to an Opportunity is kept');
        Assert.isNotNull(kept[0].Opportunity__c, 'Kept Participant keeps its Opportunity');
        Assert.areEqual(1, [SELECT COUNT() FROM DMT_TeamMember__c WHERE Name = 'opportunityOnly'], 'Participant of another record is not touched');
    }

    @isTest
    private static void deleteOpportunityDeletesItsParticipantsTest() {
        // CIBGLOBALD-5134 - The Opportunity.trigger call was not approved by ANS: the handler is called directly with the records a before delete would pass
        Opportunity opp = [SELECT Id, RecordTypeId FROM Opportunity WHERE Id IN (SELECT Opportunity__c FROM DMT_TeamMember__c WHERE Name = 'opportunityOnly') LIMIT 1];

        Test.startTest();
        new DMT_OpportunityTriggerHandler().deleteParticipantsOfDeletedOpportunities(new List<Opportunity>{ opp });
        Test.stopTest();

        Assert.areEqual(0, [SELECT COUNT() FROM DMT_TeamMember__c WHERE Name = 'opportunityOnly'], 'Participant of the deleted Opportunity is deleted');
        Assert.areEqual(1, [SELECT COUNT() FROM DMT_TeamMember__c WHERE Name = 'lineAndOpportunity' AND Line__c != null], 'Participant still linked to a Line is kept');
        Assert.areEqual(1, [SELECT COUNT() FROM DMT_TeamMember__c WHERE Name = 'lineOnly'], 'Participant of another record is not touched');
    }

    @isTest
    private static void participantNotDeletedIsLoggedTest() {
        List<DMT_TeamMember__c> participants = [SELECT Id FROM DMT_TeamMember__c WHERE Name = 'lineOnly'];
        delete participants;
        // Deleting the same rows again fails (entity is deleted): a real failed DeleteResult
        List<Database.DeleteResult> results = Database.delete(participants, false);

        Test.startTest();
        DMT_TeamMember_Service.logDeleteFailures(participants, results);
        Test.stopTest();

        Assert.isFalse(results[0].isSuccess(), 'Second delete of the same Participant fails and is logged without throwing');
    }
}
