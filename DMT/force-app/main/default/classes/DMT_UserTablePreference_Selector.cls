/**
 * @description CIBGLOBALD-5139 - Query of the per-user table preferences (DMT_User_Table_Preference__c), used by
 * DMT_CaseTasksTable_Controller.
 */
public with sharing class DMT_UserTablePreference_Selector {

    /**
     * @description CIBGLOBALD-5139 - Saved preferences of a user for one table (at most one record). User mode: the object
     * is Private and the user owns the record (access from the DMT permission sets).
     * @param ownerId user that owns the preferences (the running user)
     * @param tableKey table key, e.g. CaseTasks
     * @return List<DMT_User_Table_Preference__c> empty when the user never saved preferences
     */
    public static List<DMT_User_Table_Preference__c> getPreferences(Id ownerId, String tableKey) {
        return [
            SELECT Id, DMT_Preferences__c
            FROM DMT_User_Table_Preference__c
            WHERE OwnerId = :ownerId AND DMT_Table_Key__c = :tableKey
            WITH USER_MODE
            LIMIT 1
        ];
    }
}
