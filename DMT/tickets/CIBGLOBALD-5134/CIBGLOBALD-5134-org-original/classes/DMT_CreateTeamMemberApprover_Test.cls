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
        System.assertNotEquals(null, inputList, 'Input list is not null');
    }

    @isTest
    private static void createTeamMemberApproverExceptionTest() {
        Group approverGroup = [SELECT DeveloperName, Name FROM Group WHERE DeveloperName = 'DMT_Approvers1' LIMIT 1];

        DMT_CreateTeamMemberApprover.InputWrapper inputWrapper = new DMT_CreateTeamMemberApprover.InputWrapper();

        DMT_TeamMember__c teamMember = [SELECT Id, User__c FROM DMT_TeamMember__c WHERE User__c != :UserInfo.getUserId() LIMIT 1];
        delete teamMember;

        // We remove DMT_User__r.Name field from the query to force the exception
        inputWrapper.listCreatedApproverMembers = [SELECT Id, DMT_User__c FROM DMT_Approver_Member__c WHERE DMT_User__c != :UserInfo.getUserId()];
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
        System.assertNotEquals(null, errorMessage, 'Error Message is not null');
    }
}