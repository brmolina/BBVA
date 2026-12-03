/**
 * @description CIBGLOBALD-5139 - Tests of the saved Case Tasks view: DMT_CaseTasksTable_Controller and
 * DMT_UserTablePreference_Selector, plus the validation rule DMT_Key_Matches_Owner_And_Table. Users come from
 * DMT_Test_DataFactory.generateUserWithoutPermissions (Read Only profile) and get the DMT_Access permission set, which
 * grants DMT_User_Table_Preference__c (owner access, OWD Private).
 */
@isTest
private class DMT_CaseTasksTable_Controller_Test {

    private static final String TABLE_KEY = DMT_CaseTasksTable_Controller.TABLE_KEY;
    private static final String VIEW_JSON = '{"version":1,"columns":[{"key":"Client","visible":true,"width":200,"format":"text_wrap"}]}';
    private static final String OTHER_VIEW_JSON = '{"version":1,"columns":[{"key":"Client","visible":false,"width":250,"format":"text_truncate"}]}';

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
    static void nothingSavedReturnsNoView() {
        User user = caseTasksUser();
        DMT_CaseTasksTable_Controller.TableResult result;
        System.runAs(user) {
            Test.startTest();
            result = DMT_CaseTasksTable_Controller.getCaseTasksTablePreferences();
            Test.stopTest();
        }
        Assert.isTrue(result.success, 'Read should succeed: ' + result.message);
        Assert.isNull(result.preferencesJson, 'No record: the LWC shows its default columns');
    }

    @isTest
    static void saveCreatesTheRecordAndReadsItBack() {
        User user = caseTasksUser();
        DMT_CaseTasksTable_Controller.TableResult saved;
        DMT_CaseTasksTable_Controller.TableResult loaded;
        System.runAs(user) {
            Test.startTest();
            saved = DMT_CaseTasksTable_Controller.saveCaseTasksTablePreferences(VIEW_JSON);
            loaded = DMT_CaseTasksTable_Controller.getCaseTasksTablePreferences();
            Test.stopTest();
        }
        Assert.isTrue(saved.success, 'Save should succeed: ' + saved.message);
        Assert.areEqual(VIEW_JSON, loaded.preferencesJson, 'The saved JSON is returned as it was sent');
        List<DMT_User_Table_Preference__c> rows = [SELECT OwnerId, DMT_Unique_Key__c, DMT_Table_Key__c FROM DMT_User_Table_Preference__c WITH SYSTEM_MODE];
        Assert.areEqual(1, rows.size(), 'One record per user and table');
        Assert.areEqual(user.Id, rows[0].OwnerId, 'The user owns the record');
        Assert.areEqual(user.Id + '_' + TABLE_KEY, rows[0].DMT_Unique_Key__c, 'Unique key is user + table');
        Assert.areEqual(TABLE_KEY, rows[0].DMT_Table_Key__c, 'Table key is CaseTasks');
    }

    @isTest
    static void secondSaveUpdatesTheSameRecord() {
        User user = caseTasksUser();
        System.runAs(user) {
            Test.startTest();
            DMT_CaseTasksTable_Controller.saveCaseTasksTablePreferences(VIEW_JSON);
            DMT_CaseTasksTable_Controller.saveCaseTasksTablePreferences(OTHER_VIEW_JSON);
            Test.stopTest();
        }
        List<DMT_User_Table_Preference__c> rows = [SELECT DMT_Preferences__c FROM DMT_User_Table_Preference__c WHERE OwnerId = :user.Id WITH SYSTEM_MODE];
        Assert.areEqual(1, rows.size(), 'Upsert keeps one record');
        Assert.areEqual(OTHER_VIEW_JSON, rows[0].DMT_Preferences__c, 'Latest save wins');
    }

    @isTest
    static void viewsAreIsolatedPerUser() {
        User firstUser = caseTasksUser();
        User secondUser = caseTasksUser();
        DMT_CaseTasksTable_Controller.TableResult secondView;
        Test.startTest();
        System.runAs(firstUser) {
            DMT_CaseTasksTable_Controller.saveCaseTasksTablePreferences(VIEW_JSON);
        }
        System.runAs(secondUser) {
            secondView = DMT_CaseTasksTable_Controller.getCaseTasksTablePreferences();
        }
        Test.stopTest();
        Assert.isTrue(secondView.success, 'Read should succeed: ' + secondView.message);
        Assert.isNull(secondView.preferencesJson, 'The second user does not see the first user view');
    }

    @isTest
    static void resetDeletesTheRecord() {
        User user = caseTasksUser();
        DMT_CaseTasksTable_Controller.TableResult reset;
        DMT_CaseTasksTable_Controller.TableResult resetWithoutRecord;
        DMT_CaseTasksTable_Controller.TableResult loaded;
        System.runAs(user) {
            Test.startTest();
            DMT_CaseTasksTable_Controller.saveCaseTasksTablePreferences(VIEW_JSON);
            reset = DMT_CaseTasksTable_Controller.resetCaseTasksTablePreferences();
            resetWithoutRecord = DMT_CaseTasksTable_Controller.resetCaseTasksTablePreferences();
            loaded = DMT_CaseTasksTable_Controller.getCaseTasksTablePreferences();
            Test.stopTest();
        }
        Assert.isTrue(reset.success, 'Reset should succeed: ' + reset.message);
        Assert.isTrue(resetWithoutRecord.success, 'Reset without a record does nothing and succeeds');
        Assert.isNull(loaded.preferencesJson, 'No view after reset');
        Assert.areEqual(0, [SELECT COUNT() FROM DMT_User_Table_Preference__c WHERE OwnerId = :user.Id WITH SYSTEM_MODE], 'Record deleted');
    }

    @isTest
    static void userWithoutAccessGetsNoPersonalization() {
        User user = DMT_Test_DataFactory.generateUserWithoutPermissions();
        DMT_CaseTasksTable_Controller.TableResult loaded;
        System.runAs(user) {
            Test.startTest();
            loaded = DMT_CaseTasksTable_Controller.getCaseTasksTablePreferences();
            Test.stopTest();
        }
        // The LWC then keeps its original columns without the settings button, so this user never calls the save
        Assert.isFalse(loaded.success, 'Without the permission set the view cannot be read');
        Assert.isNotNull(loaded.message, 'The reason is returned');
    }

    @isTest
    static void invalidPreferencesAreRejected() {
        User user = caseTasksUser();
        DMT_CaseTasksTable_Controller.TableResult notJson;
        DMT_CaseTasksTable_Controller.TableResult blank;
        System.runAs(user) {
            Test.startTest();
            notJson = DMT_CaseTasksTable_Controller.saveCaseTasksTablePreferences('{not json');
            blank = DMT_CaseTasksTable_Controller.saveCaseTasksTablePreferences('');
            Test.stopTest();
        }
        Assert.isFalse(notJson.success, 'Invalid JSON is rejected');
        Assert.isTrue(notJson.message.contains('not valid JSON'), 'Message explains the problem: ' + notJson.message);
        Assert.isFalse(blank.success, 'Empty preferences are rejected');
        Assert.areEqual(0, [SELECT COUNT() FROM DMT_User_Table_Preference__c WHERE OwnerId = :user.Id WITH SYSTEM_MODE], 'Nothing saved');
    }

    // Validation rule DMT_Key_Matches_Owner_And_Table: owner, table key and unique key cannot change
    @isTest
    static void ownerAndKeysCannotChange() {
        User user = caseTasksUser();
        User otherUser = caseTasksUser();
        System.runAs(user) {
            DMT_CaseTasksTable_Controller.saveCaseTasksTablePreferences(VIEW_JSON);
        }
        Id rowId = [SELECT Id FROM DMT_User_Table_Preference__c WHERE OwnerId = :user.Id WITH SYSTEM_MODE].Id;
        List<DMT_User_Table_Preference__c> changes = new List<DMT_User_Table_Preference__c>{
            new DMT_User_Table_Preference__c(Id = rowId, OwnerId = otherUser.Id),
            new DMT_User_Table_Preference__c(Id = rowId, DMT_Unique_Key__c = otherUser.Id + '_' + TABLE_KEY),
            new DMT_User_Table_Preference__c(Id = rowId, DMT_Table_Key__c = 'OtherTable')
        };
        Integer blocked = 0;
        Test.startTest();
        for (DMT_User_Table_Preference__c change : changes) {
            // One update per change: each must fail on its own (an admin in system mode, the rule still applies)
            Database.SaveResult result = Database.update(change, false, AccessLevel.SYSTEM_MODE);
            blocked += result.isSuccess() ? 0 : 1;
        }
        Test.stopTest();
        Assert.areEqual(changes.size(), blocked, 'Owner, unique key and table key changes are all blocked');
        Assert.areEqual(user.Id, [SELECT OwnerId FROM DMT_User_Table_Preference__c WHERE Id = :rowId WITH SYSTEM_MODE].OwnerId, 'The owner is unchanged');
    }
}
