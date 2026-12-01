/*
Autor: fernando Gonzalez
Fecha: 2025-12-03
*/
public without sharing  class DMT_TeamMember_Selector { // CIBGLOBALD-5134 - without sharing; every query runs in system mode (background Participant processes)
    // CIBGLOBALD-5134 - getTeamMemberLinesApprover (no callers) and getTeamMemberLinesBaseInCaseLines removed; the Approvers admin now uses getTeamMembersByRecordsAndUsers

    // Método para obtener los teamMember en base a la linea
    public static List<DMT_TeamMember__c> getTeamMemberLines(Id lineId) {
        return [SELECT Id, User__c, Full_Name_User__c, Line__c, Line__r.Status__c, AccessLevel__c, Opportunity__c FROM DMT_TeamMember__c WHERE Line__c = :lineId WITH SYSTEM_MODE]; // CIBGLOBALD-5134
    }

    /**
     * CIBGLOBALD-5134 - Participants of the given users on the given Lines or Opportunities, for the Approvers admin
     * (DMT_CreateTeamMemberApprover, Flow DMT_Approvers_Admin_Screen). System mode: the user saving the approver must
     * see every Participant of the queue records, not only the ones shared with them. Callers pass sets without null
     * Ids (a null Line Id matched every Participant with no Line: 50,000 query rows limit); rows are capped at users x records.
     */
    public static List<DMT_TeamMember__c> getTeamMembersByRecordsAndUsers(Set<Id> lineIds, Set<Id> opportunityIds, Set<Id> userIds) {
        return [
            SELECT Id, User__c, Line__c, Opportunity__c, AccessLevel__c
            FROM DMT_TeamMember__c
            WHERE (Line__c IN :lineIds OR Opportunity__c IN :opportunityIds)
            AND User__c IN :userIds
            WITH SYSTEM_MODE
        ];
    }

    /**
     * CIBGLOBALD-5134 - Participants left with no parent once the given Lines and Opportunities are deleted
     * (DMT_TeamMember_Service): a Participant still linked to another Line or Opportunity is not returned.
     * System mode: the user deleting the parent may not see every Participant of it.
     */
    public static List<DMT_TeamMember__c> getTeamMembersOrphanedByDelete(Set<Id> lineIds, Set<Id> opportunityIds) {
        return [
            SELECT Id
            FROM DMT_TeamMember__c
            WHERE (Line__c IN :lineIds AND (Opportunity__c = null OR Opportunity__c IN :opportunityIds))
            OR (Opportunity__c IN :opportunityIds AND (Line__c = null OR Line__c IN :lineIds))
            WITH SYSTEM_MODE
        ];
    }
}
