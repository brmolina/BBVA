public without sharing class DMT_CreateTeamMemberApprover {
    // CIBGLOBALD-5134 - Values of the Participants (DMT_TeamMember__c) this admin process creates and keeps
    private static final String ACCESS_LEVEL_READ = 'Read';
    private static final String ACCESS_LEVEL_ALL = 'All';
    private static final String TEAM_ROLE_APPROVER = 'approver';

    public class InputWrapper {
        @InvocableVariable
        public List<DMT_Approver_Member__c> listCreatedApproverMembers;
        @InvocableVariable
        public Id groupId;
        @InvocableVariable
        public List<DMT_Approver_Member__c> oldApproverMembers;
    }

    @InvocableMethod(label = 'createTeamMemberFromApproverMember' description = 'Se hacen comprobaciones para poder crear team members a partir de los approver members creados')
    public static void invokeCreateTeamMember(List<InputWrapper> input) {

        try {
            List<DMT_Approver_Member__c> listCreatedApproverMembers = input.get(0).listCreatedApproverMembers;
            Id groupId =  input.get(0).groupId;
            List<DMT_Approver_Member__c> oldApproverMembers = input.get(0).oldApproverMembers;
            Set<Id> usersFromCreatedApproverMembers = new Set<Id>();
            Set<Id> usersToDeleteFromParticipants = new Set<Id>();
            Map<Id, String> userNamesById = new Map<Id, String>(); // CIBGLOBALD-5134

            for (DMT_Approver_Member__c approverMember : listCreatedApproverMembers) {
                // CIBGLOBALD-5134 - Skip members without user: a null in the user filter would match Participants with no user
                if (approverMember.DMT_User__c != null) {
                    usersFromCreatedApproverMembers.add(approverMember.DMT_User__c);
                }
            }

            // CIBGLOBALD-5134 - Only active users get new Participants (same rule as DMT_CreateTeamMemberCase). The Participant
            // Name comes from the User record: the Flow (DMT_Approvers_Admin_Screen) sends the members without DMT_User__r.Name
            for (User activeUser : DMT_User_Selector.getActiveUsersByIds(usersFromCreatedApproverMembers)) {
                userNamesById.put(activeUser.Id, activeUser.Name);
            }

            if (oldApproverMembers != null) {
                for (DMT_Approver_Member__c approverMember : oldApproverMembers) {
                    if (approverMember != null && approverMember.DMT_User__c != null && !usersFromCreatedApproverMembers.contains(approverMember.DMT_User__c)) { // CIBGLOBALD-5134
                        usersToDeleteFromParticipants.add(approverMember.DMT_User__c);
                    }
                }
            }

            // CIBGLOBALD-5134 - Lines and Opportunities of every DMT approval Case of the queue, open or closed, so a user
            // added to the approver also sees past operations. Null Ids are left out (cause of the 50,000 rows error).
            // System mode: the admin saving the approver may not have access to every Case of the queue.
            List<Case> caseRecords = [SELECT Id, DMT_Line__c, opportunity_id__c, OwnerId FROM Case WHERE OwnerId = :groupId AND RecordType.DeveloperName = :DMT_Constants.CASE_RT_APPROVAL WITH SYSTEM_MODE];
            Set<Id> lineIds = new Set<Id>();
            Set<Id> opportunityIds = new Set<Id>();
            for (Case caseRecord : caseRecords) {
                if (caseRecord.DMT_Line__c != null) {
                    lineIds.add(caseRecord.DMT_Line__c);
                }
                if (caseRecord.opportunity_id__c != null) {
                    opportunityIds.add(caseRecord.opportunity_id__c);
                }
            }

            Set<Id> usersToCheck = new Set<Id>(usersFromCreatedApproverMembers);
            usersToCheck.addAll(usersToDeleteFromParticipants);
            if ((lineIds.isEmpty() && opportunityIds.isEmpty()) || usersToCheck.isEmpty()) {
                return;
            }

            // CIBGLOBALD-5134 - Existing Participants by record + user key; one key can hold several rows (old duplicates)
            Map<String, List<DMT_TeamMember__c>> teamMembersByKey = new Map<String, List<DMT_TeamMember__c>>();
            for (DMT_TeamMember__c teamMember : DMT_TeamMember_Selector.getTeamMembersByRecordsAndUsers(lineIds, opportunityIds, usersToCheck)) {
                if (lineIds.contains(teamMember.Line__c)) {
                    addToKey(teamMembersByKey, buildKey(teamMember.Line__c, teamMember.User__c), teamMember);
                }
                if (opportunityIds.contains(teamMember.Opportunity__c)) {
                    addToKey(teamMembersByKey, buildKey(teamMember.Opportunity__c, teamMember.User__c), teamMember);
                }
            }

            // CIBGLOBALD-5134 - New approvers get a Read Participant on each Line and Opportunity where they have none;
            // an existing Participant is kept as it is, whatever its access level
            List<DMT_TeamMember__c> newTeamMembers = new List<DMT_TeamMember__c>();
            for (Id userId : userNamesById.keySet()) { // CIBGLOBALD-5134
                for (Id lineId : lineIds) {
                    addNewTeamMember(newTeamMembers, teamMembersByKey, lineId, null, userId, userNamesById.get(userId));
                }
                for (Id opportunityId : opportunityIds) {
                    addNewTeamMember(newTeamMembers, teamMembersByKey, null, opportunityId, userId, userNamesById.get(userId));
                }
            }

            // CIBGLOBALD-5134 - Users removed from the approver lose their Participants on those Lines and Opportunities,
            // except AccessLevel All (same rule as before, now also on Opportunities and on every duplicate row)
            Map<Id, DMT_TeamMember__c> teamMembersToDelete = new Map<Id, DMT_TeamMember__c>();
            Set<Id> recordIds = new Set<Id>(lineIds);
            recordIds.addAll(opportunityIds);
            for (Id userToDelete : usersToDeleteFromParticipants) {
                for (Id recordId : recordIds) {
                    List<DMT_TeamMember__c> existingMembers = teamMembersByKey.get(buildKey(recordId, userToDelete));
                    if (existingMembers == null) {
                        continue;
                    }
                    for (DMT_TeamMember__c teamMember : existingMembers) {
                        if (teamMember.Id != null && teamMember.AccessLevel__c != ACCESS_LEVEL_ALL) {
                            teamMembersToDelete.put(teamMember.Id, new DMT_TeamMember__c(Id = teamMember.Id));
                        }
                    }
                }
            }

            if (!newTeamMembers.isEmpty()) {
                insert as system newTeamMembers; // CIBGLOBALD-5134
            }
            if (!teamMembersToDelete.isEmpty()) {
                delete as system teamMembersToDelete.values(); // CIBGLOBALD-5134
            }
        } catch (Exception e) {
            // CIBGLOBALD-5134 - Log through the DMT async log instead of DES_Exception_Utils
            DMT_AsyncOrchestrator.enqueue(new DMT_LogExceptionPayload(
                e.getMessage(),
                e.getStackTraceString(),
                e.getLineNumber(),
                e.getTypeName(),
                'DMT_CreateTeamMemberApprover',
                'invokeCreateTeamMember',
                'DMT',
                'DMT_TeamMember__c'
            ));
            DMT_AsyncOrchestrator.flush();
        }
    }

    /**
     * CIBGLOBALD-5134 - Key of a Participant: Line or Opportunity Id + user Id (same idea as DMT_AssignParticipantsByUO.buildKey).
     */
    private static String buildKey(Id recordId, Id userId) {
        return String.valueOf(recordId) + '_' + String.valueOf(userId);
    }

    /**
     * CIBGLOBALD-5134 - Adds a Participant to the list kept under its key.
     */
    private static void addToKey(Map<String, List<DMT_TeamMember__c>> teamMembersByKey, String key, DMT_TeamMember__c teamMember) {
        if (!teamMembersByKey.containsKey(key)) {
            teamMembersByKey.put(key, new List<DMT_TeamMember__c>());
        }
        teamMembersByKey.get(key).add(teamMember);
    }

    /**
     * CIBGLOBALD-5134 - Builds a Read approver Participant for the Line or the Opportunity when the user has none there yet,
     * and registers it under its key so the same user is never added twice in one run.
     */
    private static void addNewTeamMember(List<DMT_TeamMember__c> newTeamMembers, Map<String, List<DMT_TeamMember__c>> teamMembersByKey,
                                         Id lineId, Id opportunityId, Id userId, String userName) {
        String key = buildKey(lineId != null ? lineId : opportunityId, userId);
        if (teamMembersByKey.containsKey(key)) {
            return;
        }
        DMT_TeamMember__c newTeamMember = new DMT_TeamMember__c(
            User__c = userId,
            AccessLevel__c = ACCESS_LEVEL_READ,
            Team_Role__c = TEAM_ROLE_APPROVER,
            Name = userName,
            Line__c = lineId,
            Opportunity__c = opportunityId
        );
        newTeamMembers.add(newTeamMember);
        addToKey(teamMembersByKey, key, newTeamMember);
    }
}
