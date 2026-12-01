/**
 * CIBGLOBALD-5134 - Deletes the Participants (DMT_TeamMember__c) of deleted Lines and DMT Opportunities.
 * DMT_TeamMember__c.Line__c and Opportunity__c are lookups with deleteConstraint SetNull, so deleting the parent
 * leaves Participants with no Line and no Opportunity. Called in before delete, while the lookup still points to
 * the parent: dmt_line_trigger (DMT_Line_TriggerHandler.beforeDelete -> DMT_Line_Helper.deleteParticipantsOfDeletedLines) and the DMT block of the Opportunity trigger
 * (DMT_OpportunityTriggerHandler.deleteParticipantsOfDeletedOpportunities).
 * Runs without sharing: the user deleting the parent may not see every Participant of it (data read through
 * DMT_TeamMember_Selector, also without sharing).
 */
public without sharing class DMT_TeamMember_Service {

    /**
     * CIBGLOBALD-5134 - Participants of the Lines being deleted.
     */
    public static void deleteParticipantsOfLines(Set<Id> lineIds) {
        deleteParticipants(lineIds, new Set<Id>());
    }

    /**
     * CIBGLOBALD-5134 - Participants of the DMT Opportunities (record type DMT_Opportunity) being deleted.
     */
    public static void deleteParticipantsOfOpportunities(List<Opportunity> opportunities) {
        Id dmtRecordTypeId = Schema.SObjectType.Opportunity.getRecordTypeInfosByDeveloperName()
            .get(DMT_Constants.RT_OPP_DMT_NAME).getRecordTypeId();
        Set<Id> opportunityIds = new Set<Id>();
        for (Opportunity opp : opportunities) {
            if (opp.RecordTypeId == dmtRecordTypeId) {
                opportunityIds.add(opp.Id);
            }
        }
        deleteParticipants(new Set<Id>(), opportunityIds);
    }

    /**
     * CIBGLOBALD-5134 - Deletes the Participants left with no parent. A Participant linked to a deleted Line and to an
     * Opportunity that still exists (or the other way round) keeps its other link, so it is not deleted.
     * allOrNone false: a Participant that cannot be deleted never blocks the delete of the Line or Opportunity; the
     * failure is logged (DMT_LogExceptionPayload).
     */
    private static void deleteParticipants(Set<Id> lineIds, Set<Id> opportunityIds) {
        if (lineIds.isEmpty() && opportunityIds.isEmpty()) {
            return;
        }
        List<DMT_TeamMember__c> participants = DMT_TeamMember_Selector.getTeamMembersOrphanedByDelete(lineIds, opportunityIds);
        if (participants.isEmpty()) {
            return;
        }

        logDeleteFailures(participants, Database.delete(participants, false, AccessLevel.SYSTEM_MODE));
    }

    /**
     * CIBGLOBALD-5134 - Logs the Participants that could not be deleted (one DMT_LogExceptionPayload for all of them).
     * Only enqueues: the caller flushes DMT_AsyncOrchestrator once at the end of the delete context
     * (DMT_Line_TriggerHandler.beforeDelete, DMT_OpportunityTriggerHandler.deleteParticipantsOfDeletedOpportunities).
     */
    @TestVisible
    private static void logDeleteFailures(List<DMT_TeamMember__c> participants, List<Database.DeleteResult> results) {
        List<String> errors = new List<String>();
        for (Integer i = 0; i < results.size(); i++) {
            if (!results[i].isSuccess()) {
                errors.add(participants[i].Id + ': ' + results[i].getErrors()[0].getMessage());
            }
        }
        if (!errors.isEmpty()) {
            DMT_AsyncOrchestrator.enqueue(new DMT_LogExceptionPayload(
                'Participants not deleted with their parent: ' + String.join(errors, ' | '),
                null,
                null,
                'DmlException',
                'DMT_TeamMember_Service',
                'logDeleteFailures',
                'DMT',
                'DMT_TeamMember__c'
            ));
        }
    }
}
