@IsTest
private with sharing class DMT_ExtractOpportunityByClientMapperTest {

    private static final DMT_UtilTestClass DMT_UTIL = new DMT_UtilTestClass();
    private static final DES_UtilTestClass DES_UTIL = new DES_UtilTestClass();

    @TestSetup
    static void setupData() {
        Account acc = DMT_UTIL.createAccount(
            new Map<Schema.SObjectField, Object>{
                Account.Name => 'DMT Test Client',
                Account.g_customer_id__c => 'CUST-001',
                Account.DES_Group_Code__c => 'GRP-001'
            }
        );

        Opportunity opp = DMT_UTIL.createOpportunityForAccount(
            acc.Id,
            new Map<Schema.SObjectField, Object>{
                Opportunity.Name => 'DMT Test Opportunity',
                Opportunity.StageName => 'Prospecting',
                Opportunity.CloseDate => Date.today().addDays(30),
                Opportunity.RecordtypeId => Schema.SObjectType.Opportunity.getRecordTypeInfosByDeveloperName().get('DMT_Opportunity').getRecordTypeId()
            }
        );
        DMT_Line__c treasuryLine = DMT_Test_DataFactory.generateTestTreasuryLines();
        treasuryLine.Client__c = acc.Id;
        update treasuryLine;

        TriggerBypass.bypassTrigger = true;
        try {
            Account groupAccount = DMT_UTIL.createAccount(
                new Map<Schema.SObjectField, Object>{
                    Account.Name => 'Scope Group',
                    Account.DES_Group_Code__c => 'SCOPE-GROUP',
                    Account.DES_Structure_Type__c => 'Group'
                }
            );
            List<Account> subgroups = new List<Account>{
                DMT_UTIL.createAccount(
                    new Map<Schema.SObjectField, Object>{
                        Account.Name => 'Scope Sub A',
                        Account.DES_Group_Code__c => 'SCOPE-SUB-A',
                        Account.DES_Structure_Type__c => 'Subgroup',
                        Account.DES_Main_Parent__c => groupAccount.Id
                    }
                ),
                DMT_UTIL.createAccount(
                    new Map<Schema.SObjectField, Object>{
                        Account.Name => 'Scope Sub B',
                        Account.DES_Group_Code__c => 'SCOPE-SUB-B',
                        Account.DES_Structure_Type__c => 'Subgroup',
                        Account.DES_Main_Parent__c => groupAccount.Id
                    }
                )
            };
            List<Account> clients = new List<Account>{
                DMT_UTIL.createAccount(
                    new Map<Schema.SObjectField, Object>{
                        Account.Name => 'Scope Client A',
                        Account.g_customer_id__c => 'SCOPE-CLIENT-A',
                        Account.DES_Structure_Type__c => 'Subsidiary',
                        Account.DES_Main_Parent__c => subgroups[0].Id
                    }
                ),
                DMT_UTIL.createAccount(
                    new Map<Schema.SObjectField, Object>{
                        Account.Name => 'Scope Client B',
                        Account.g_customer_id__c => 'SCOPE-CLIENT-B',
                        Account.DES_Structure_Type__c => 'Subsidiary'
                    }
                ),
                DMT_UTIL.createAccount(
                    new Map<Schema.SObjectField, Object>{
                        Account.Name => 'Scope Outside',
                        Account.g_customer_id__c => 'SCOPE-OUTSIDE'
                    }
                )
            };
            DES_UTIL.createAccRelationshipRecord(
                subgroups[1].Id,
                clients[1].Id,
                new Map<Schema.SObjectField, Object>{
                    AMH_GBL_Account_Relationship__c.AMH_Vision__c => 'Riesgos'
                }
            );

            Id recordTypeId = Schema.SObjectType.Opportunity.getRecordTypeInfosByDeveloperName()
                .get('DMT_Opportunity').getRecordTypeId();
            List<Opportunity> opportunities = new List<Opportunity>{
                scopeOpportunity('Scope Group Direct', groupAccount.Id, recordTypeId),
                scopeOpportunity('Scope A Direct', clients[0].Id, recordTypeId),
                scopeOpportunity('Scope B Direct', clients[1].Id, recordTypeId),
                scopeOpportunity('Scope A Associated', clients[2].Id, recordTypeId),
                scopeOpportunity('Scope B Associated', clients[2].Id, recordTypeId)
            };
            List<Custom_Association_Opportunity__c> associations = new List<Custom_Association_Opportunity__c>{
                DMT_UTIL.createCustomAssociationOpportunityRecord(
                    opportunities[3].Id,
                    new Map<Schema.SObjectField, Object>{
                        Custom_Association_Opportunity__c.Group__c => groupAccount.Id,
                        Custom_Association_Opportunity__c.g_customer_id__c => clients[0].g_customer_id__c,
                        Custom_Association_Opportunity__c.gf_customer_group_id__c => 'SCOPE-ASSOC-A'
                    }
                ),
                DMT_UTIL.createCustomAssociationOpportunityRecord(
                    opportunities[4].Id,
                    new Map<Schema.SObjectField, Object>{
                        Custom_Association_Opportunity__c.Group__c => groupAccount.Id,
                        Custom_Association_Opportunity__c.g_customer_id__c => clients[1].g_customer_id__c,
                        Custom_Association_Opportunity__c.gf_customer_group_id__c => 'SCOPE-ASSOC-B'
                    }
                )
            };
            DMT_UTIL.createCustomAssociationClientOpportunityRecord(
                associations[0].Id,
                clients[0].Id
            );
            DMT_UTIL.createCustomAssociationClientOpportunityRecord(
                associations[1].Id,
                null,
                new Map<Schema.SObjectField, Object>{
                    DMT_Custom_Association_ClientOpportunity__c.DMT_g_customer_id__c => clients[1].g_customer_id__c
                }
            );
        } finally {
            TriggerBypass.bypassTrigger = false;
        }
    }


    @IsTest
    static void extractReturnsExpectedContract() {
        Account testAcc = [SELECT Id, g_customer_id__c, DES_Group_Code__c
            FROM Account WHERE Name = 'DMT Test Client' LIMIT 1];

        Test.startTest();
        Map<String, Object> result = DMT_ExtractOpportunityByClientMapper.extract(
            new Map<String, Object>{
                'originId' => testAcc.Id,
                'ClientId' => testAcc.g_customer_id__c,
                'groupCode' => null,
                'filteredLine' => '',
                'statusLine' => ''
            }
        );
        Test.stopTest();

        Assert.isNotNull(result, 'Result map must be returned');
        Assert.isTrue(result.containsKey('line'), 'Result must include line key');
        Assert.isTrue(result.containsKey('lineFil'), 'Result must include lineFil key');
        Assert.isTrue(result.containsKey('opp'), 'Result must include opp key');
        Assert.isTrue(result.containsKey('countType'), 'Result must include countType key');
        Assert.isTrue(result.containsKey('colLine'), 'Result must include colLine key');
        Assert.isTrue(result.containsKey('colOpp'), 'Result must include colOpp key');

        List<Object> opportunities = (List<Object>) result.get('opp');
        Assert.areEqual(1, opportunities.size(), 'Expected one opportunity in response');
        Assert.isTrue(((Map<String, Object>) opportunities[0]).containsKey('hasAccessOpp'),
            'Opportunity rows must include the effective access flag');

        List<Object> lines = (List<Object>) result.get('line');
        Assert.isFalse(lines.isEmpty(), 'Expected treasury lines in response');
        Assert.isTrue(((Map<String, Object>) lines[0]).containsKey('hasAccessLine'),
            'Line rows must include the effective access flag');
    }

    @IsTest
    static void callableActionExtractReturnsOutputMap() {
        Account testAcc = [SELECT Id FROM Account WHERE Name = 'DMT Test Client' LIMIT 1];

        DMT_ExtractOpportunityByClientMapper mapper = new DMT_ExtractOpportunityByClientMapper();
        Map<String, Object> args = new Map<String, Object>{
            'input' => new Map<String, Object>{ 'originId' => testAcc.Id },
            'output' => new Map<String, Object>()
        };

        Test.startTest();
        Object callResult = mapper.call('extractOpportunityByClient', args);
        Test.stopTest();

        Map<String, Object> output = (Map<String, Object>) callResult;
        Assert.isTrue(output.containsKey('line'), 'Callable output must include line key');
        Assert.isTrue(output.containsKey('opp'), 'Callable output must include opp key');
        DMT_Line__c newLine = [SELECT Id,Name,Client__c,Product__c,Status__c,Booking_Geography__c,Start_Date__c,End_Date__c,DvP_Amount__c,DvP_Currency__c,FD_Amount__c,FD_Currency__c,Client_Type__c,Line_Details__c,Line_Id__c,Closed__c, RecordType.DeveloperName FROM DMT_Line__c LIMIT 1];
        DMT_ExtractOpportunityByClientMapper.toLineMap(newLine);
    }

    @IsTest
    static void groupIncludesDirectAndMultiholderFromBothSubgroups() {
        Account groupAccount = [SELECT Id, DES_Group_Code__c FROM Account WHERE Name = 'Scope Group'];

        Test.startTest();
        Map<String, Object> result = DMT_ExtractOpportunityByClientMapper.extract(
            new Map<String, Object>{ 'originId' => groupAccount.Id,
                'ClientId' => String.valueOf(groupAccount.Id), 'groupCode' => groupAccount.DES_Group_Code__c }
        );
        Test.stopTest();

        Set<String> names = opportunityNames(result);
        Assert.areEqual(5, names.size(), 'The group includes direct and associated operations from both subgroups.');
        Assert.isTrue(names.contains('Scope Group Direct'), 'The direct group operation must appear.');
        Assert.isTrue(names.contains('Scope A Direct'), 'Direct client A must appear.');
        Assert.isTrue(names.contains('Scope B Direct'), 'Direct client B must appear.');
        Assert.isTrue(names.contains('Scope A Associated'), 'The participant Account lookup must work.');
        Assert.isTrue(names.contains('Scope B Associated'), 'Legacy participant customer IDs must work.');
    }

    @IsTest
    static void subgroupDoesNotIncludeParentOrSibling() {
        Account subgroup = [SELECT Id, DES_Group_Code__c FROM Account WHERE Name = 'Scope Sub A'];

        Test.startTest();
        Map<String, Object> result = DMT_ExtractOpportunityByClientMapper.extract(
            new Map<String, Object>{ 'originId' => subgroup.Id,
                'ClientId' => String.valueOf(subgroup.Id), 'groupCode' => subgroup.DES_Group_Code__c }
        );
        Test.stopTest();

        Set<String> names = opportunityNames(result);
        Assert.areEqual(2, names.size(), 'Only direct and Multiholder operations of the selected subtree appear.');
        Assert.isTrue(names.contains('Scope A Direct'), 'Its direct opportunity must appear.');
        Assert.isTrue(names.contains('Scope A Associated'), 'Its associated opportunity must appear.');
        Assert.isFalse(names.contains('Scope B Direct'), 'Sibling opportunities must be excluded.');
        Assert.isFalse(names.contains('Scope Group Direct'), 'Parent opportunities must be excluded.');
    }

    @IsTest
    static void subgroupMemberScopeDoesNotExpandFallbackParent() {
        Account parent = [SELECT Id FROM Account WHERE Name = 'Scope Group'];

        Test.startTest();
        Map<String, Object> result = DMT_ExtractOpportunityByClientMapper.extract(
            new Map<String, Object>{
                'originId' => parent.Id,
                'ClientId' => String.valueOf(parent.Id),
                'groupCode' => 'SCOPE-SUB-A',
                'scopeToMembers' => true,
                'scopeNodeType' => 'subgroup',
                'scopeCustomerCodes' => new List<String>{ 'SCOPE-CLIENT-A' }
            }
        );
        Test.stopTest();

        Set<String> names = opportunityNames(result);
        Assert.areEqual(2, names.size(), 'A parent Account used only as context must not broaden a subgroup selection.');
        Assert.isTrue(names.contains('Scope A Direct'), 'The selected member direct opportunity must appear.');
        Assert.isTrue(names.contains('Scope A Associated'), 'The selected member association must appear.');
        Assert.isFalse(names.contains('Scope Group Direct'), 'The parent opportunity must be excluded.');
        Assert.isFalse(names.contains('Scope B Direct'), 'The sibling opportunity must be excluded.');
    }

    @IsTest
    static void clientDoesNotIncludeOtherClients() {
        Account client = [SELECT Id, g_customer_id__c FROM Account WHERE Name = 'Scope Client A'];

        Test.startTest();
        Map<String, Object> result = DMT_ExtractOpportunityByClientMapper.extract(
            new Map<String, Object>{ 'originId' => client.Id,
                'ClientId' => client.g_customer_id__c, 'groupCode' => null }
        );
        Test.stopTest();

        Set<String> names = opportunityNames(result);
        Assert.areEqual(2, names.size(), 'A client sees only its own direct and associated opportunities.');
        Assert.isTrue(names.contains('Scope A Direct'), 'Its direct opportunity must appear.');
        Assert.isTrue(names.contains('Scope A Associated'), 'Its Multiholder opportunity must appear.');
    }

    private static Opportunity scopeOpportunity(String name, Id accountId, Id recordTypeId) {
        return DMT_UTIL.createOpportunityForAccount(
            accountId,
            new Map<Schema.SObjectField, Object>{
                Opportunity.Name => name,
                Opportunity.RecordTypeId => recordTypeId,
                Opportunity.StageName => 'Prospecting',
                Opportunity.CloseDate => Date.today().addDays(30)
            }
        );
    }

    private static Set<String> opportunityNames(Map<String, Object> result) {
        Set<String> names = new Set<String>();
        for (Object row : (List<Object>) result.get('opp')) {
            names.add((String) ((Map<String, Object>) row).get('Name'));
        }
        return names;
    }
}