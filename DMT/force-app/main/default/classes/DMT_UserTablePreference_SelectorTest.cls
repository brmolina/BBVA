/**
 * @description CIBGLOBALD-5139 - Tests of DMT_UserTablePreference_Selector.getPreferences. Users come from
 * DMT_Test_DataFactory.generateUserWithoutPermissions (Read Only profile) and get the DMT_Access permission set, which
 * grants DMT_User_Table_Preference__c (owner access, OWD Private). Records are created through
 * DMT_CaseTasksTable_Controller.saveCaseTasksTablePreferences, the same path the LWC uses.
 */
@isTest
private class DMT_UserTablePreference_SelectorTest {

    private static final String TABLE_KEY = DMT_CaseTasksTable_Controller.TABLE_KEY;
    private static final String VIEW_JSON = '{"version":1,"columns":[{"key":"Client","visible":true,"width":200,"format":"text_wrap"}]}';

    private static User caseTasksUser() {
        User user = DMT_Test_DataFactory.generateUserWithoutPermissions();
        // Manual setup row: permission set assignment, no factory support for it
        Id permissionSetId = [SELECT Id FROM PermissionSet WHERE Name = 'DMT_Access' WITH SYSTEM_MODE LIMIT 1].Id;
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert as system new PermissionSetAssignment(AssigneeId = user.Id, PermissionSetId = permissionSetId);
        }
        return user;
    }

    @isTest
    static void returnsNothingWhenNoPreferencesSaved() {
        User user = caseTasksUser();
        List<DMT_User_Table_Preference__c> rows;
        System.runAs(user) {
            Test.startTest();
            rows = DMT_UserTablePreference_Selector.getPreferences(user.Id, TABLE_KEY);
            Test.stopTest();
        }
        Assert.isTrue(rows.isEmpty(), 'No saved view: empty list');
    }

    @isTest
    static void returnsTheSavedPreferencesOfTheUser() {
        User user = caseTasksUser();
        List<DMT_User_Table_Preference__c> rows;
        System.runAs(user) {
            DMT_CaseTasksTable_Controller.saveCaseTasksTablePreferences(VIEW_JSON);
            Test.startTest();
            rows = DMT_UserTablePreference_Selector.getPreferences(user.Id, TABLE_KEY);
            Test.stopTest();
        }
        Assert.areEqual(1, rows.size(), 'One record per user and table');
        Assert.areEqual(VIEW_JSON, rows[0].DMT_Preferences__c, 'The saved JSON is returned');
    }

    @isTest
    static void filtersByTableKey() {
        User user = caseTasksUser();
        List<DMT_User_Table_Preference__c> rows;
        System.runAs(user) {
            DMT_CaseTasksTable_Controller.saveCaseTasksTablePreferences(VIEW_JSON);
            Test.startTest();
            rows = DMT_UserTablePreference_Selector.getPreferences(user.Id, 'OtherTable');
            Test.stopTest();
        }
        Assert.isTrue(rows.isEmpty(), 'A different table key returns nothing');
    }

    @isTest
    static void doesNotReturnAnotherUsersPreferences() {
        User owner = caseTasksUser();
        User otherUser = caseTasksUser();
        System.runAs(owner) {
            DMT_CaseTasksTable_Controller.saveCaseTasksTablePreferences(VIEW_JSON);
        }
        List<DMT_User_Table_Preference__c> rows;
        System.runAs(otherUser) {
            Test.startTest();
            rows = DMT_UserTablePreference_Selector.getPreferences(owner.Id, TABLE_KEY);
            Test.stopTest();
        }
        Assert.isTrue(rows.isEmpty(), 'User mode and OWD Private: another user cannot read the record');
    }
}
