/**
 * CIBGLOBALD-5134 - Tests for DMT_User_Selector.
 */
@isTest
private class DMT_User_Selector_Test {

    @isTest
    private static void getLoginUserTest() {
        Test.startTest();
        User loginUser = DMT_User_Selector.getLoginUser();
        Test.stopTest();

        Assert.areEqual(UserInfo.getUserId(), loginUser.Id, 'Returns the running user');
    }

    @isTest
    private static void getCustomPermissionAccessTest() {
        Test.startTest();
        CustomPermission permission = DMT_User_Selector.getCustomPermission('DMT_Access');
        List<SetupEntityAccess> accesses = DMT_User_Selector.getSetupEntityAccess(permission);
        Test.stopTest();

        Assert.isNotNull(permission.Id, 'Custom permission DMT_Access is found');
        Assert.isNotNull(accesses, 'Setup entity access list is returned');
    }

    @isTest
    private static void getActiveUsersByIdsTest() {
        User inactiveUser = [SELECT Id FROM User WHERE IsActive = false LIMIT 1];

        Test.startTest();
        List<User> users = DMT_User_Selector.getActiveUsersByIds(new Set<Id>{ UserInfo.getUserId(), inactiveUser.Id });
        Test.stopTest();

        Assert.areEqual(1, users.size(), 'Only the active user is returned');
        Assert.areEqual(UserInfo.getUserId(), users[0].Id, 'Active user is the running user');
        Assert.isNotNull(users[0].Name, 'Name is returned');
    }
}
