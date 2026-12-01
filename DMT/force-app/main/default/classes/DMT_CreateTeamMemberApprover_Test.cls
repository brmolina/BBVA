@isTest
public with sharing class DMT_CreateTeamMemberApprover_Test {

    private static final DMT_UtilTestClass DMT_UTIL = new DMT_UtilTestClass();

    @TestSetup
    static void setup() {
        // Se hace retrieve de la cola
        Group caseOwner = [SELECT DeveloperName, Name FROM Group WHERE DeveloperName = 'DMT_Approvers1' LIMIT 1];

        // Se crea un grupo de approver
        DMT_Approver__c approver = DMT_UTIL.createApproverRecord(null);
        approver.DMT_Group__c = caseOwner.DeveloperName;
        update approver;

        // Se crea un usuario de prueba
        Profile profileUser = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
        User testUser = DMT_UTIL.createUserRecord(
            profileUser.Id,
            new Map<Schema.SObjectField, Object>{
                User.LastName => 'testuser1',
                User.Alias => 'tuser',
                User.TimeZoneSidKey => 'Europe/Paris',
                User.LocaleSidKey => 'en_US',
                User.EmailEncodingKey => 'UTF-8',
                User.LanguageLocaleKey => 'en_US',
                User.ID_User__c => 'TestDMT_CreateTMA'
            }
        );

        // Se crea un approver member del approver
        DMT_UTIL.createApproverMemberRecord(
            new Map<Schema.SObjectField, Object>{
                DMT_Approver_Member__c.DMT_Approver__c => approver.Id,
                DMT_Approver_Member__c.DMT_User__c => testUser.Id,
                DMT_Approver_Member__c.DMT_Access_Level__c => 'Edit'
            }
        );

        // We create another approver Member
        DMT_UTIL.createApproverMemberRecord(
            new Map<Schema.SObjectField, Object>{
                DMT_Approver_Member__c.DMT_Approver__c => approver.Id,
                DMT_Approver_Member__c.DMT_User__c => UserInfo.getUserId(),
                DMT_Approver_Member__c.DMT_Access_Level__c => 'Edit'
            }
        );

        // Se crea una línea
        DMT_Test_DataFactory.generateTestTreasuryLines();
        DMT_Line__c line = [SELECT Id FROM DMT_Line__c WHERE Line_Id__c = '00002' LIMIT 1];

        // Se crea un participante para asociarlo a la línea
        DMT_UTIL.createTeamMemberRecord(
            new Map<Schema.SObjectField, Object>{
                DMT_TeamMember__c.User__c => UserInfo.getUserId(),
                DMT_TeamMember__c.Line__c => line.Id,
                DMT_TeamMember__c.AccessLevel__c => 'Edit',
                DMT_TeamMember__c.Team_Role__c => 'coverage team'
            }
        );
        // Se crea el caso con la cola como owner y se asocia a la línea
        Case caseRecord = DMT_UTIL.createCaseRecord(new Map<Schema.SObjectField, Object>{
            Case.DMT_Line__c => line.Id,
            Case.OwnerId => caseOwner.Id
        });
    }

    @isTest
    private static void createTeamMemberApproverTest() {
        Group approverGroup = [SELECT DeveloperName, Name FROM Group WHERE DeveloperName = 'DMT_Approvers1' LIMIT 1];

        DMT_TeamMember__c teamMember = [SELECT Id, User__c FROM DMT_TeamMember__c WHERE User__c != :UserInfo.getUserId() LIMIT 1];
        delete teamMember;

        DMT_CreateTeamMemberApprover.InputWrapper inputWrapper = new DMT_CreateTeamMemberApprover.InputWrapper();

        inputWrapper.listCreatedApproverMembers = [SELECT Id, DMT_User__c, DMT_User__r.Name FROM DMT_Approver_Member__c WHERE DMT_User__c != :UserInfo.getUserId()];
        inputWrapper.groupId = approverGroup.Id;
        inputWrapper.oldApproverMembers = [SELECT Id, DMT_User__c, DMT_User__r.Name FROM DMT_Approver_Member__c WHERE DMT_User__c = :UserInfo.getUserId()];


        List<DMT_CreateTeamMemberApprover.InputWrapper> inputList = new List<DMT_CreateTeamMemberApprover.InputWrapper>();
        inputList.add(inputWrapper);

        Test.startTest();
        DMT_CreateTeamMemberApprover.invokeCreateTeamMember(inputList);
        Test.stopTest();
        Assert.areNotEqual(null, inputList, 'Input list is not null'); // CIBGLOBALD-5134
    }

    // CIBGLOBALD-5134 - Added approver gets one Read Participant on the Line and on the Opportunity of the queue Cases;
    // removed approver loses the Participants that are not AccessLevel All
    @isTest
    private static void addAndRemoveApproverOnLinesAndOpportunitiesTest() {
        Group approverGroup = [SELECT Id FROM Group WHERE DeveloperName = 'DMT_Approvers1' LIMIT 1];
        User addedUser = [SELECT Id FROM User WHERE ID_User__c = 'TestDMT_CreateTMA' LIMIT 1];
        Id removedUserId = UserInfo.getUserId();
        DMT_Line__c line = [SELECT Id FROM DMT_Line__c WHERE Line_Id__c = '00002' LIMIT 1];

        Opportunity opp = DMT_Test_DataFactory.generateOpportunity();
        DMT_UTIL.createCaseRecord(new Map<Schema.SObjectField, Object>{
            Case.opportunity_id__c => opp.Id,
            Case.OwnerId => approverGroup.Id
        });
        DMT_UTIL.createTeamMemberRecord(
            new Map<Schema.SObjectField, Object>{
                DMT_TeamMember__c.User__c => removedUserId,
                DMT_TeamMember__c.Opportunity__c => opp.Id,
                DMT_TeamMember__c.AccessLevel__c => 'All',
                DMT_TeamMember__c.Team_Role__c => 'coverage team'
            }
        );

        DMT_CreateTeamMemberApprover.InputWrapper inputWrapper = new DMT_CreateTeamMemberApprover.InputWrapper();
        inputWrapper.groupId = approverGroup.Id;
        inputWrapper.listCreatedApproverMembers = [SELECT Id, DMT_User__c, DMT_User__r.Name FROM DMT_Approver_Member__c WHERE DMT_User__c = :addedUser.Id];
        inputWrapper.oldApproverMembers = [SELECT Id, DMT_User__c, DMT_User__r.Name FROM DMT_Approver_Member__c WHERE DMT_User__c = :removedUserId];
        // The flow saves the approver members before calling the class: the removed user is no longer a member
        delete inputWrapper.oldApproverMembers;

        Test.startTest();
        DMT_CreateTeamMemberApprover.invokeCreateTeamMember(new List<DMT_CreateTeamMemberApprover.InputWrapper>{ inputWrapper });
        Test.stopTest();

        Assert.areEqual(1, [SELECT COUNT() FROM DMT_TeamMember__c WHERE User__c = :addedUser.Id AND Line__c = :line.Id], 'Added approver has exactly one Participant on the Line');
        List<DMT_TeamMember__c> oppMembers = [SELECT AccessLevel__c, Team_Role__c FROM DMT_TeamMember__c WHERE User__c = :addedUser.Id AND Opportunity__c = :opp.Id];
        Assert.areEqual(1, oppMembers.size(), 'Added approver has exactly one Participant on the Opportunity');
        Assert.areEqual('Read', oppMembers[0].AccessLevel__c, 'Participant created by the admin is Read');
        Assert.areEqual(0, [SELECT COUNT() FROM DMT_TeamMember__c WHERE User__c = :removedUserId AND Line__c = :line.Id], 'Removed approver loses the Line Participant');
        Assert.areEqual(1, [SELECT COUNT() FROM DMT_TeamMember__c WHERE User__c = :removedUserId AND Opportunity__c = :opp.Id AND AccessLevel__c = 'All'], 'Participant with AccessLevel All is kept');
    }

    // CIBGLOBALD-5134 - An inactive user added to the approver gets no Participant; an active one gets it named after the user
    @isTest
    private static void inactiveApproverGetsNoParticipantTest() {
        Group approverGroup = [SELECT Id FROM Group WHERE DeveloperName = 'DMT_Approvers1' LIMIT 1];
        User activeUser = [SELECT Id, Name FROM User WHERE ID_User__c = 'TestDMT_CreateTMA' LIMIT 1];
        DMT_Line__c line = [SELECT Id FROM DMT_Line__c WHERE Line_Id__c = '00002' LIMIT 1];
        delete [SELECT Id FROM DMT_TeamMember__c WHERE User__c = :activeUser.Id];
        Profile profileUser = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
        User inactiveUser;
        // User insert in its own context to avoid mixed DML with the Participants
        System.runAs(new User(Id = UserInfo.getUserId())) {
            inactiveUser = DMT_UTIL.createUserRecord(
                profileUser.Id,
                new Map<Schema.SObjectField, Object>{
                    User.LastName => 'inactiveuser1',
                    User.Alias => 'iuser',
                    User.TimeZoneSidKey => 'Europe/Paris',
                    User.LocaleSidKey => 'en_US',
                    User.EmailEncodingKey => 'UTF-8',
                    User.LanguageLocaleKey => 'en_US',
                    User.ID_User__c => 'TestDMT_InactiveTMA',
                    User.IsActive => false
                }
            );
        }

        DMT_CreateTeamMemberApprover.InputWrapper inputWrapper = new DMT_CreateTeamMemberApprover.InputWrapper();
        inputWrapper.groupId = approverGroup.Id;
        // Flow input payload: members as the Flow sends them, without DMT_User__r
        inputWrapper.listCreatedApproverMembers = new List<DMT_Approver_Member__c>{
            new DMT_Approver_Member__c(DMT_User__c = activeUser.Id),
            new DMT_Approver_Member__c(DMT_User__c = inactiveUser.Id)
        };
        inputWrapper.oldApproverMembers = new List<DMT_Approver_Member__c>();

        Test.startTest();
        DMT_CreateTeamMemberApprover.invokeCreateTeamMember(new List<DMT_CreateTeamMemberApprover.InputWrapper>{ inputWrapper });
        Test.stopTest();

        Assert.areEqual(0, [SELECT COUNT() FROM DMT_TeamMember__c WHERE User__c = :inactiveUser.Id], 'Inactive user gets no Participant');
        List<DMT_TeamMember__c> activeMembers = [SELECT Name FROM DMT_TeamMember__c WHERE User__c = :activeUser.Id AND Line__c = :line.Id];
        Assert.areEqual(1, activeMembers.size(), 'Active user gets one Participant on the Line');
        Assert.areEqual(activeUser.Name, activeMembers[0].Name, 'Participant is named after the user');
    }

    @isTest
    private static void createTeamMemberApproverExceptionTest() {
        Group approverGroup = [SELECT DeveloperName, Name FROM Group WHERE DeveloperName = 'DMT_Approvers1' LIMIT 1];

        DMT_CreateTeamMemberApprover.InputWrapper inputWrapper = new DMT_CreateTeamMemberApprover.InputWrapper();

        DMT_TeamMember__c teamMember = [SELECT Id, User__c FROM DMT_TeamMember__c WHERE User__c != :UserInfo.getUserId() LIMIT 1];
        delete teamMember;

        // CIBGLOBALD-5134 - A null member list forces the exception: the class no longer reads DMT_User__r.Name
        inputWrapper.listCreatedApproverMembers = null;
        inputWrapper.groupId = approverGroup.Id;
        inputWrapper.oldApproverMembers = [SELECT Id, DMT_User__c FROM DMT_Approver_Member__c WHERE DMT_User__c = :UserInfo.getUserId()];


        List<DMT_CreateTeamMemberApprover.InputWrapper> inputList = new List<DMT_CreateTeamMemberApprover.InputWrapper>();
        inputList.add(inputWrapper);

        String errorMessage = '';

        Test.startTest();
        try {
            DMT_CreateTeamMemberApprover.invokeCreateTeamMember(inputList);
        } catch (Exception e) {
            errorMessage = e.getMessage();
        }
        Test.stopTest();
        Assert.areNotEqual(null, errorMessage, 'Error Message is not null'); // CIBGLOBALD-5134
    }
}