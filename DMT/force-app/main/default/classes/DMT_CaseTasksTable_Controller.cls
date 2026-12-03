/**
 * @description CIBGLOBALD-5139 - Saved view of the Case Tasks table (LWC dmt_case_tasks_alternative) for the running
 * user: one DMT_User_Table_Preference__c record per user and table, owned by the user (OWD Private, access from the DMT
 * permission sets, user mode). The columns and their defaults live in the LWC (dmt_case_tasks_alternative_columns.js);
 * this class only reads, saves and deletes the user's JSON. No record = default view. Errors are logged through
 * DMT_AsyncOrchestrator (DMT_LogExceptionPayload) and returned in the result instead of thrown.
 */
public with sharing class DMT_CaseTasksTable_Controller {

    public static final String TABLE_KEY = 'CaseTasks';
    private static final Integer MAX_PREFERENCES_LENGTH = 131072;
    private static final String CLASS_NAME = 'DMT_CaseTasksTable_Controller';
    private static final String PROJECT_CODE = 'DMT';
    private static final String OBJECT_NAME = 'DMT_User_Table_Preference__c';

    /**
     * @description CIBGLOBALD-5139 - The running user's saved view of the Case Tasks table.
     * @return TableResult success + preferencesJson (null when nothing is saved), or success false + message
     */
    @AuraEnabled
    public static TableResult getCaseTasksTablePreferences() {
        TableResult result = new TableResult();
        try {
            List<DMT_User_Table_Preference__c> saved = DMT_UserTablePreference_Selector.getPreferences(UserInfo.getUserId(), TABLE_KEY);
            result.preferencesJson = saved.isEmpty() ? null : saved[0].DMT_Preferences__c;
            result.success = true;
        } catch (Exception e) {
            logError(e, 'getCaseTasksTablePreferences', result);
        }
        return result;
    }

    /**
     * @description CIBGLOBALD-5139 - Saves the running user's view (creates the record the first time, then updates it).
     * @param preferencesJson {"version":1,"columns":[{"key":"Task","visible":true,"width":260,"format":"link"}]}
     * @return TableResult success, or success false + message
     */
    @AuraEnabled
    public static TableResult saveCaseTasksTablePreferences(String preferencesJson) {
        TableResult result = new TableResult();
        try {
            if (String.isBlank(preferencesJson) || preferencesJson.length() > MAX_PREFERENCES_LENGTH) {
                throw new PreferenceException('The table preferences are empty or too long.');
            }
            try {
                JSON.deserializeUntyped(preferencesJson);
            } catch (JSONException e) {
                throw new PreferenceException('The table preferences are not valid JSON: ' + e.getMessage());
            }
            // Owner = the user who creates the record; the unique key keeps one record per user and table
            // (validation rule DMT_Key_Matches_Owner_And_Table)
            DMT_User_Table_Preference__c row = new DMT_User_Table_Preference__c(
                DMT_Table_Key__c = TABLE_KEY,
                DMT_Unique_Key__c = UserInfo.getUserId() + '_' + TABLE_KEY,
                DMT_Preferences__c = preferencesJson
            );
            Database.upsert(row, DMT_User_Table_Preference__c.DMT_Unique_Key__c, true, AccessLevel.USER_MODE);
            result.success = true;
        } catch (Exception e) {
            logError(e, 'saveCaseTasksTablePreferences', result);
        }
        return result;
    }

    /**
     * @description CIBGLOBALD-5139 - Deletes the running user's record: the table goes back to the default view, and
     * later changes of the defaults in the LWC reach the user.
     * @return TableResult success, or success false + message
     */
    @AuraEnabled
    public static TableResult resetCaseTasksTablePreferences() {
        TableResult result = new TableResult();
        try {
            List<DMT_User_Table_Preference__c> saved = DMT_UserTablePreference_Selector.getPreferences(UserInfo.getUserId(), TABLE_KEY);
            if (!saved.isEmpty()) {
                Database.delete(saved, true, AccessLevel.USER_MODE);
            }
            result.success = true;
        } catch (Exception e) {
            logError(e, 'resetCaseTasksTablePreferences', result);
        }
        return result;
    }

    private static void logError(Exception e, String methodName, TableResult result) {
        result.success = false;
        result.message = e.getMessage();
        DMT_AsyncOrchestrator.enqueue(new DMT_LogExceptionPayload(e.getMessage(), e.getStackTraceString(), e.getLineNumber(),
            e.getTypeName(), CLASS_NAME, methodName, PROJECT_CODE, OBJECT_NAME));
        DMT_AsyncOrchestrator.flush();
    }

    /** @description CIBGLOBALD-5139 - Result returned to the LWC. */
    public class TableResult {
        @AuraEnabled public Boolean success = false;
        @AuraEnabled public String message;
        @AuraEnabled public String preferencesJson;
    }

    /** @description CIBGLOBALD-5139 - Preferences sent by the LWC that cannot be saved. */
    public class PreferenceException extends Exception {}
}
