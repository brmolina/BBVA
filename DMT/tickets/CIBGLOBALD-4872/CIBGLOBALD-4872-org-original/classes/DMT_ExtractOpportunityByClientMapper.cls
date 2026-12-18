/**
* @description Apex replacement for Omni DataMapper ExtractOpportunityByClient.
*/
public without sharing class DMT_ExtractOpportunityByClientMapper implements Callable {
    private static final String ACTION_EXTRACT = 'extractOpportunityByClient';

    public Object call(String action, Map<String, Object> args) {
        Map<String, Object> input = (Map<String, Object>) args.get('input');
        Map<String, Object> output = (Map<String, Object>) args.get('output');

        if (output == null) {
            output = new Map<String, Object>();
        }

        if (action == ACTION_EXTRACT) {
            output.putAll(extract(input));
            return output;
        }

        throw new AuraHandledException('Unsupported action: ' + action);
    }

    @AuraEnabled(cacheable=false)
    public static Map<String, Object> extract(Map<String, Object> input) {
        Map<String, Object> safeInput = (input == null) ? new Map<String, Object>() : input;

        Id originId = (Id) safeInput.get('originId');
        String clientId = (String) safeInput.get('ClientId');
        String groupCode = (String) safeInput.get('groupCode');
        String filteredLine = (String) safeInput.get('filteredLine');
        String statusLine = (String) safeInput.get('statusLine');
        Boolean scopeToMembers = safeInput.get('scopeToMembers') == true;
        List<String> scopeCustomerCodes = (List<String>) safeInput.get('scopeCustomerCodes');
        String scopeNodeType = (String) safeInput.get('scopeNodeType');
        List<String> scopeGoldenCodes = (List<String>) safeInput.get('scopeGoldenCodes');

        Set<Id> accountIds = resolveAccountIds(
            originId, clientId, groupCode, scopeCustomerCodes, scopeToMembers, scopeNodeType
        );
        Set<String> customerCodes = resolveCustomerCodes(accountIds);
        if (scopeToMembers == true && scopeCustomerCodes != null) {
            for (String customerCode : scopeCustomerCodes) {
                if (!String.isBlank(customerCode)) {
                    customerCodes.add(customerCode);
                }
            }
        }
        Set<Id> associatedLineIds = resolveAssociatedLineIds(customerCodes);
        associatedLineIds.addAll(resolveGoldenLineIds(scopeGoldenCodes));
        Set<Id> associatedOpportunityIds = resolveAssociatedOpportunityIds(accountIds, customerCodes);

        List<DMT_Line__c> lines = fetchLines(accountIds, associatedLineIds, filteredLine, statusLine);
        List<Opportunity> opportunities = fetchOpportunities(accountIds, associatedOpportunityIds);

        Set<Id> readableLineIds = resolveReadableIds(lines, true);
        Set<Id> readableOpportunityIds = resolveReadableIds(opportunities, false);
        Set<Id> parentLineIds = resolveParentLineIds(new Map<Id, DMT_Line__c>(lines).keySet());
        Set<Id> parentOpportunityIds = resolveParentOpportunityIds(new Map<Id, Opportunity>(opportunities).keySet());

        // Load deal type labels from J338 catalog
        Map<String, String> dealTypeLabelMap = getDealTypeLabelMap();

        List<Object> lineRows = new List<Object>();
        for (DMT_Line__c line : lines) {
            lineRows.add(toLineMap(line, readableLineIds.contains(line.Id), parentLineIds.contains(line.Id)));
        }

        List<Object> oppRows = new List<Object>();
        for (Opportunity opp : opportunities) {
            oppRows.add(toOppMap(opp, readableOpportunityIds.contains(opp.Id), parentOpportunityIds.contains(opp.Id), dealTypeLabelMap));
        }

        Map<String, Object> result = new Map<String, Object>{
            'line' => lineRows,
            'lineFil' => lineRows,
            'opp' => oppRows,
            'countType' => new Map<String, Object>{
                'line' => lineRows.size(),
                'opportunity' => oppRows.size()
            },
            'colLine' => buildLineColumns(),
            'colOpp' => buildOppColumns(),
            'localClient' => resolveLocalClientCode(accountIds),
            'filteredLine' => filteredLine,
            'statusLine' => statusLine
        };

        if (!String.isBlank(groupCode)) {
            result.put('groupCode', groupCode);
        }

        if (scopeToMembers == true) {
            Set<String> requestedCodes = new Set<String>();
            if (scopeCustomerCodes != null) {
                requestedCodes.addAll(scopeCustomerCodes);
            }
            result.put('extractionScope', new Map<String, Object>{
                'version' => 'DMT_MEMBERS_V1',
                'nodeType' => scopeNodeType,
                'customerCodes' => new List<String>(requestedCodes),
                'accountIds' => new List<Id>(accountIds),
                'associatedOpportunityCount' => associatedOpportunityIds.size()
            });
        }

        return result;
    }

    private static Set<Id> resolveAccountIds(
        Id originId,
        String clientId,
        String groupCode,
        List<String> scopeCustomerCodes,
        Boolean scopeToMembers,
        String scopeNodeType
    ) {
        Set<Id> accountIds = new Set<Id>();
        Id parsedClientId = tryParseId(clientId);

        if (scopeToMembers == true) {
            Set<String> memberCodes = new Set<String>();
            if (scopeCustomerCodes != null) {
                for (String customerCode : scopeCustomerCodes) {
                    if (!String.isBlank(customerCode)) {
                        memberCodes.add(customerCode);
                    }
                }
            }
            if (!memberCodes.isEmpty()) {
                for (Account member : [
                    SELECT Id FROM Account
                    WHERE g_customer_id__c IN :memberCodes WITH SYSTEM_MODE
                ]) {
                    accountIds.add(member.Id);
                }
            }

            // Include only the exact selected Subgroup node, never a parent used as
            // workspace context when the HPG subgroup has no structural Account.
            if (scopeNodeType == 'subgroup' && originId != null && !String.isBlank(groupCode)) {
                for (Account selectedSubgroup : [
                    SELECT Id FROM Account
                    WHERE Id = :originId AND DES_Group_Code__c = :groupCode
                    AND DES_Structure_Type__c = 'Subgroup' WITH SYSTEM_MODE
                ]) {
                    accountIds.add(selectedSubgroup.Id);
                }
            }
            return accountIds;
        }

        if (!String.isBlank(groupCode)) {
            // A group code identifies the selected node, not every client below it.
            for (Account root : [
                SELECT Id FROM Account
                WHERE DES_Group_Code__c = :groupCode
                AND DES_Structure_Type__c IN ('Supragroup', 'Group', 'Subgroup', 'Shared Management Group')
                WITH SYSTEM_MODE
            ]) {
                accountIds.add(root.Id);
            }
            return resolveHierarchyAccountIds(accountIds);
        }

        if (originId != null && originId.getSObjectType() == Account.SObjectType) {
            accountIds.add(originId);
        }
        if (parsedClientId != null && parsedClientId.getSObjectType() == Account.SObjectType) {
            accountIds.add(parsedClientId);
        } else if (originId == null && !String.isBlank(clientId)) {
            for (Account clientAccount : [
                SELECT Id FROM Account WHERE g_customer_id__c = :clientId WITH SYSTEM_MODE
            ]) {
                accountIds.add(clientAccount.Id);
            }
        }
        return accountIds;
    }

    private static Set<Id> resolveHierarchyAccountIds(Set<Id> rootIds) {
        Set<Id> accountIds = new Set<Id>(rootIds);
        Set<Id> children = resolveDirectChildAccountIds(rootIds);
        accountIds.addAll(children);
        children = resolveDirectChildAccountIds(children);
        accountIds.addAll(children);
        children = resolveDirectChildAccountIds(children);
        accountIds.addAll(children);
        children = resolveDirectChildAccountIds(children);
        accountIds.addAll(children);
        return accountIds;
    }

    private static Set<Id> resolveDirectChildAccountIds(Set<Id> parentIds) {
        Set<Id> childIds = new Set<Id>();
        if (parentIds.isEmpty()) return childIds;

        for (Account child : [
            SELECT Id FROM Account WHERE DES_Main_Parent__c IN :parentIds WITH SYSTEM_MODE
        ]) {
            childIds.add(child.Id);
        }
        for (AMH_GBL_Account_Relationship__c relation : [
            SELECT AMH_Child_Account__c FROM AMH_GBL_Account_Relationship__c
            WHERE AMH_Parent_Account__c IN :parentIds AND AMH_Child_Account__c != null
            AND AMH_Vision__c = 'Riesgos' WITH SYSTEM_MODE
        ]) {
            childIds.add(relation.AMH_Child_Account__c);
        }
        childIds.removeAll(parentIds);
        return childIds;
    }

    private static Set<String> resolveCustomerCodes(Set<Id> accountIds) {
        Set<String> codes = new Set<String>();
        if (accountIds.isEmpty()) return codes;
        for (Account accountRecord : [
            SELECT g_customer_id__c FROM Account
            WHERE Id IN :accountIds AND g_customer_id__c != null WITH SYSTEM_MODE
        ]) {
            codes.add(accountRecord.g_customer_id__c);
        }
        return codes;
    }

    private static Set<Id> resolveAssociatedLineIds(Set<String> customerCodes) {
        Set<Id> lineIds = new Set<Id>();
        if (customerCodes.isEmpty()) return lineIds;
        for (Custom_Association_Client__c participant : [
            SELECT Custom_Association__r.DMT_Line__c FROM Custom_Association_Client__c
            WHERE g_customer_id__c IN :customerCodes
            AND Custom_Association__r.DMT_Line__c != null WITH SYSTEM_MODE
        ]) {
            lineIds.add(participant.Custom_Association__r.DMT_Line__c);
        }
        return lineIds;
    }

    /**
 * Returns the Ids of the Golden Lines whose Golden Code matches any of the
 * Golden Codes of the clients in the selected scope.
 */
    private static Set<Id> resolveGoldenLineIds(List<String> goldenCodes) {
        Set<Id> lineIds = new Set<Id>();
        Set<String> codes = new Set<String>();
        if (goldenCodes != null) {
            for (String code : goldenCodes) {
                if (String.isNotBlank(code)) {
                    codes.add(code);
                }
            }
        }
        if (codes.isEmpty()) {
            return lineIds;
        }
        for (DMT_Line__c line : [
            SELECT Id FROM DMT_Line__c
            WHERE Golden_Code__c IN :codes
            WITH SYSTEM_MODE
        ]) {
            lineIds.add(line.Id);
        }
        return lineIds;
    }

    private static Set<Id> resolveAssociatedOpportunityIds(Set<Id> accountIds, Set<String> customerCodes) {
        Set<Id> opportunityIds = new Set<Id>();
        if (accountIds.isEmpty() && customerCodes.isEmpty()) return opportunityIds;
        for (DMT_Custom_Association_ClientOpportunity__c participant : [
            SELECT DMT_Custom_Association_Opportunity__r.Opportunity__c
            FROM DMT_Custom_Association_ClientOpportunity__c
            WHERE (DMT_Client__c IN :accountIds OR DMT_g_customer_id__c IN :customerCodes)
            AND DMT_Custom_Association_Opportunity__r.Opportunity__c != null WITH SYSTEM_MODE
        ]) {
            opportunityIds.add(participant.DMT_Custom_Association_Opportunity__r.Opportunity__c);
        }
        return opportunityIds;
    }

    private static List<DMT_Line__c> fetchLines(
        Set<Id> accountIds, Set<Id> associatedLineIds, String filteredLine, String statusLine
    ) {
        if (accountIds.isEmpty() && associatedLineIds.isEmpty()) {
            return new List<DMT_Line__c>();
        }

        List<String> conditions = new List<String>();
        conditions.add('(Client__c IN :accountIds OR Id IN :associatedLineIds)');
        conditions.add('Product__c != \'Sanction\'');
        if (!String.isBlank(filteredLine)) {
            conditions.add('Product__c = :filteredLine');
        }
        if (!String.isBlank(statusLine)) {
            conditions.add('Status__c = :statusLine');
        }

        String query =
            'SELECT Id, Name, OwnerId, Client__c, Product__c, Status__c, Booking_Geography__c, ' +
            'Start_Date__c, End_Date__c, DvP_Amount__c, DvP_Currency__c,RecordType.DeveloperName, ' +
            'FD_Amount__c, FD_Currency__c, Client_Type__c, Line_Details__c, Line_Id__c, Closed__c ' +
            'FROM DMT_Line__c WHERE ' + String.join(conditions, ' AND ') +
            '  ORDER BY LastModifiedDate DESC LIMIT 1000';

        return Database.query(query, AccessLevel.SYSTEM_MODE);
    }

    private static List<Opportunity> fetchOpportunities(Set<Id> accountIds, Set<Id> associatedOpportunityIds) {
        if (accountIds.isEmpty() && associatedOpportunityIds.isEmpty()) {
            return new List<Opportunity>();
        }

        return [
            SELECT Id, Name, OwnerId, StageName, AccountId, RecordType.Name, CurrencyIsoCode,
                   DMT_DATE_Initial_Date__c, DMT_DATE_Maturity_Date__c,
                   Entific__c, DMT_Client_Type__c, DMT_CUR_Notional_Amount__c, DMT_DealType__c
            FROM Opportunity
            WHERE (AccountId IN :accountIds OR Id IN :associatedOpportunityIds)
            AND RecordType.DeveloperName = 'DMT_Opportunity'
            WITH SYSTEM_MODE
            ORDER BY LastModifiedDate DESC
            LIMIT 500
        ];
    }

    private static Set<Id> resolveReadableIds(List<SObject> records, Boolean isLine) {
        Set<Id> recordIds = new Set<Id>();
        Set<Id> readableIds = new Set<Id>();
        Set<Id> teamMemberIds = new Set<Id>();
        Id currentUserId = UserInfo.getUserId();

        for (SObject record : records) {
            Id recordId = (Id) record.get('Id');
            recordIds.add(recordId);
            if ((Id) record.get('OwnerId') == currentUserId) {
                readableIds.add(recordId);
            }
        }

        if (recordIds.isEmpty()) {
            return readableIds;
        }

        if (isLine) {
            for (DMT_TeamMember__c member : [
                SELECT Line__c
                FROM DMT_TeamMember__c
                WHERE User__c = :currentUserId AND Line__c IN :recordIds
                WITH SYSTEM_MODE
            ]) {
                teamMemberIds.add(member.Line__c);
            }
        } else {
            for (DMT_TeamMember__c member : [
                SELECT Opportunity__c
                FROM DMT_TeamMember__c
                WHERE User__c = :currentUserId AND Opportunity__c IN :recordIds
                WITH SYSTEM_MODE
            ]) {
                teamMemberIds.add(member.Opportunity__c);
            }
        }
        readableIds.addAll(teamMemberIds);

        

        return readableIds;
    }

    @TestVisible
    private static Set<Id> resolveParentLineIds(Set<Id> lineIds) {
        Set<Id> parentLineIds = new Set<Id>();
        if (lineIds == null || lineIds.isEmpty()) {
            return parentLineIds;
        }
        if (!Schema.sObjectType.DMT_Line__c.isAccessible()
            || !Schema.sObjectType.DMT_Line__c.fields.DMT_Parent_Line__c.isAccessible()
            || !Schema.sObjectType.DMT_Line__c.fields.Status__c.isAccessible()
            || !Schema.sObjectType.DMT_Line__c.fields.Closed__c.isAccessible()) {
            throw new AuraHandledException('Unable to verify whether lines have already been renewed.');
        }

        // Check all children, including those outside the visible scope/sharing, without exposing them.
        // isParent means a blocking renewal exists; Closed Lost children remain historical only.
        for (AggregateResult parent : [
            SELECT DMT_Parent_Line__c parentId
            FROM DMT_Line__c
            WHERE DMT_Parent_Line__c IN :lineIds
            AND (Status__c = null OR Status__c != 'Closed' OR Closed__c = null OR Closed__c != 'Lost')
            WITH SYSTEM_MODE
            GROUP BY DMT_Parent_Line__c
        ]) {
            parentLineIds.add((Id) parent.get('parentId'));
        }
        return parentLineIds;
    }

    @TestVisible
    private static Set<Id> resolveParentOpportunityIds(Set<Id> opportunityIds) {
        Set<Id> parentOpportunityIds = new Set<Id>();
        if (opportunityIds == null || opportunityIds.isEmpty()) {
            return parentOpportunityIds;
        }
        if (!Schema.sObjectType.Opportunity.isAccessible()
            || !Schema.sObjectType.Opportunity.fields.DMT_Parent_Opportunity__c.isAccessible()
            || !Schema.sObjectType.Opportunity.fields.StageName.isAccessible()) {
            throw new AuraHandledException('Unable to verify whether opportunities have already been renewed.');
        }

        // Only return blocking parent IDs, not child data outside the visible scope/sharing.
        for (AggregateResult parent : [
            SELECT DMT_Parent_Opportunity__c parentId
            FROM Opportunity
            WHERE DMT_Parent_Opportunity__c IN :opportunityIds
            AND StageName != 'Closed Lost'
            WITH SYSTEM_MODE
            GROUP BY DMT_Parent_Opportunity__c
        ]) {
            parentOpportunityIds.add((Id) parent.get('parentId'));
        }
        return parentOpportunityIds;
    }

    @TestVisible
    private static Map<String, Object> toLineMap(DMT_Line__c line) {
        return toLineMap(line, false, false);
    }

    private static Map<String, Object> toLineMap(DMT_Line__c line, Boolean hasAccessLine, Boolean isParent) {
        return new Map<String, Object>{
            'Id' => line.Id,
            'Name' => line.Name,
            'NameURLLine' => '/' + line.Id,
            'hasAccessLine' => hasAccessLine,
            'isParent' => isParent,
            'Client__c' => line.Client__c,
            'Product__c' => line.Product__c,
            'Status__c' => line.Status__c,
            'Booking_Geography__c' => line.Booking_Geography__c,
            'Start_Date__c' => line.Start_Date__c,
            'End_Date__c' => line.End_Date__c,
            'DvP_Amount__c' => line.DvP_Amount__c,
            'DvP_Currency__c' => line.DvP_Currency__c,
            'FD_Amount__c' => line.FD_Amount__c,
            'FD_Currency__c' => line.FD_Currency__c,
            'Client_Type__c' => line.Client_Type__c,
            'RecordTypeDeveloperName' => line.RecordType.DeveloperName,
            'Line_Details__c' => line.Line_Details__c,
            'Line_Id__c' => line.Line_Id__c,
            'Closed__c' => line.Closed__c,
            'statusIcon' => lineStatusIcon(line),
            'statusIconColor' => lineStatusIconColor(line),
            'statusIconVariant' => '',
            'statusTooltip' => lineStatusTooltip(line)
        };
    }

    /**
     * @description Ported from the (inactive) OmniStudio DataMapper ExtractOpportunityByClient_1
     * formula on DMT_Line__c:statusIcon. Drives the icon shown in the Status column.
     */
    private static String lineStatusIcon(DMT_Line__c line) {
        if (line.Status__c == 'Closed') {
            if (String.isBlank(line.Closed__c)) {
                return '';
            }
            if (line.Closed__c == 'Won') {
                return (Date.today() < line.Start_Date__c) ? 'utility:clock' : 'utility:success';
            }
            return 'utility:clear';
        }
        if (line.Status__c == 'Ready to close') {
            return 'utility:clock';
        }
        return 'utility:edit_form';
    }

    /**
     * @description Ported from the OmniStudio DataMapper formula on DMT_Line__c:statusIconColor.
     */
    private static String lineStatusIconColor(DMT_Line__c line) {
        if (line.Status__c == 'Closed') {
            if (String.isBlank(line.Closed__c)) {
                return '';
            }
            if (line.Closed__c == 'Won') {
                if (Date.today() < line.Start_Date__c) {
                    return '#4E86C6';
                }
                return (Date.today() > line.End_Date__c) ? '' : '#1F7A4D';
            }
            return '#B93A3A';
        }
        if (line.Status__c == 'Ready to close') {
            return '#D9A441';
        }
        return '';
    }

    /**
     * @description Ported from the OmniStudio DataMapper formula on DMT_Line__c:statusTooltip.
     */
    private static String lineStatusTooltip(DMT_Line__c line) {
        if (line.Status__c == 'Closed') {
            if (String.isBlank(line.Closed__c)) {
                return '';
            }
            if (line.Closed__c == 'Won') {
                if (Date.today() < line.Start_Date__c) {
                    return 'Scheduled: the period has not started yet.';
                }
                return (Date.today() > line.End_Date__c)
                    ? 'Historical: it was successfully closed, but it is no longer active.'
                    : 'Successfully closed and currently active.';
            }
            return 'Closed unsuccessfully.';
        }
        if (line.Status__c == 'Ready to close') {
            return 'Ready to Close: only the last step remains to finalize the closure.';
        }
        return 'In progress: it is still open for editing, review, or approval.';
    }

    private static Map<String, Object> toOppMap(Opportunity opp, Boolean hasAccessOpp, Boolean isParent, Map<String, String> dealTypeLabelMap) {
        // Resolve deal type label from catalog
        String dealTypeLabel = opp.DMT_DealType__c != null && dealTypeLabelMap != null 
            ? dealTypeLabelMap.get(opp.DMT_DealType__c) 
            : opp.DMT_DealType__c;
        
        return new Map<String, Object>{
            'Id' => opp.Id,
            'Name' => opp.Name,
            'NameURL' => '/' + opp.Id,
            'hasAccessOpp' => hasAccessOpp,
            'isParent' => isParent,
            'StageName' => opp.StageName,
            'DMT_DATE_Initial_Date__c' => opp.DMT_DATE_Initial_Date__c,
            'DMT_DATE_Maturity_Date__c' => opp.DMT_DATE_Maturity_Date__c,
            'Entific__c' => opp.Entific__c,
            'DMT_Client_Type__c' => opp.DMT_Client_Type__c,
            'DMT_DealType__c' => opp.DMT_DealType__c,
            'DMT_DealTypeLabel' => dealTypeLabel,
            'RecordType' => new Map<String, Object>{ 'Name' => opp.RecordType?.Name },
            'RecordType.Name' => opp.RecordType?.Name,
            'Opportunity_Details__c' => opp.DMT_CUR_Notional_Amount__c,
            'AccountId' => opp.AccountId,
            'statusIcon' => oppStatusIcon(opp),
            'statusIconColor' => oppStatusIconColor(opp),
            'statusIconVariant' => '',
            'statusTextColor' => oppStatusTextColor(opp),
            'statusTooltip' => oppStatusTooltip(opp)
        };
    }

    /**
     * @description Loads deal type labels from J338 catalog.
     * Returns a map of DMT_Value__c -> DMT_Name_EN__c for display in UI.
     */
    private static Map<String, String> getDealTypeLabelMap() {
        try {
            List<Map<String, String>> catalogValues = DMT_CatalogHelper.getTaxonomyCatalogValuesByCode('J338');
            Map<String, String> labelMap = new Map<String, String>();
            if (catalogValues != null) {
                for (Map<String, String> item : catalogValues) {
                    String value = item.get('value');
                    String label = item.get('name'); // Use 'name' field which contains DMT_Name_EN__c
                    if (String.isNotBlank(value) && String.isNotBlank(label)) {
                        labelMap.put(value, label);
                    }
                }
            }
            return labelMap;
        } catch (Exception e) {
            // If catalog loading fails, return empty map (graceful degradation)
            return new Map<String, String>();
        }
    }

    /**
     * @description Ported from the OmniStudio DataMapper formula on Opportunity:statusIcon.
     */
    private static String oppStatusIcon(Opportunity opp) {
        if (opp.StageName == 'Closed Won') {
            return (Date.today() < opp.DMT_DATE_Initial_Date__c) ? 'utility:clock' : 'utility:success';
        }
        if (opp.StageName == 'Closed Lost') {
            return 'utility:clear';
        }
        if (opp.StageName == 'Ready to close') {
            return 'utility:clock';
        }
        return 'utility:edit_form';
    }

    /**
     * @description Ported from the OmniStudio DataMapper formula on Opportunity:statusIconColor.
     */
    private static String oppStatusIconColor(Opportunity opp) {
        if (opp.StageName == 'Closed Won') {
            if (Date.today() < opp.DMT_DATE_Initial_Date__c) {
                return '#4E86C6';
            }
            return (Date.today() > opp.DMT_DATE_Maturity_Date__c) ? '' : '#1F7A4D';
        }
        if (opp.StageName == 'Closed Lost') {
            return '#B93A3A';
        }
        if (opp.StageName == 'Ready to close') {
            return '#D9A441';
        }
        return '';
    }

    /**
     * @description Ported from the OmniStudio DataMapper formula on Opportunity:statusTextColor.
     */
    private static String oppStatusTextColor(Opportunity opp) {
        if (opp.StageName == 'Closed Won') {
            return '#22a562';
        }
        if (opp.StageName == 'Closed Lost') {
            return '#a30b0b';
        }
        if (opp.StageName == 'Ready to close') {
            return '#8F5E0A';
        }
        return '';
    }

    /**
     * @description Ported from the OmniStudio DataMapper formula on Opportunity:statusTooltip.
     */
    private static String oppStatusTooltip(Opportunity opp) {
        if (opp.StageName == 'Closed Won') {
            if (Date.today() < opp.DMT_DATE_Initial_Date__c) {
                return 'Scheduled: the period has not started yet.';
            }
            return (Date.today() > opp.DMT_DATE_Maturity_Date__c)
                ? 'Historical: it was successfully closed, but it is no longer active.'
                : 'Successfully closed and currently active.';
        }
        if (opp.StageName == 'Closed Lost') {
            return 'Closed unsuccessfully.';
        }
        if (opp.StageName == 'Ready to close') {
            return 'Ready to Close: only the last step remains to finalize the closure.';
        }
        return 'In progress: it is still open for editing, review, or approval.';
    }

    private static String resolveLocalClientCode(Set<Id> accountIds) {
        if (accountIds.isEmpty()) {
            return '';
        }

        List<Local_Client__c> localClients = [
            SELECT Alpha_code__c
            FROM Local_Client__c
            WHERE Cib_Client__c IN :accountIds
            ORDER BY LastModifiedDate DESC
            LIMIT 1
        ];

        return localClients.isEmpty() ? '' : localClients[0].Alpha_code__c;
    }

    private static Id tryParseId(String value) {
        if (String.isBlank(value)) {
            return null;
        }

        try {
            return (Id) value;
        } catch (Exception ex) {
            return null;
        }
    }

    private static List<Object> buildLineColumns() {
        return new List<Object>{
            new Map<String, Object>{
                'fieldName' => 'NameURLLine',
                'label' => 'Name',
                'type' => 'url',
                'typeAttributes' => new Map<String, Object>{
                    'label' => new Map<String, Object>{ 'fieldName' => 'Name' },
                    'target' => '_blank'
                }
            },
            new Map<String, Object>{ 'fieldName' => 'Product__c', 'label' => 'Product' },
            new Map<String, Object>{ 'fieldName' => 'Status__c', 'label' => 'Status' },
            new Map<String, Object>{ 'fieldName' => 'Booking_Geography__c', 'label' => 'Booking Geography' },
            new Map<String, Object>{ 'fieldName' => 'Start_Date__c', 'label' => 'Start Date' },
            new Map<String, Object>{ 'fieldName' => 'End_Date__c', 'label' => 'End Date' }
        };
    }

    private static List<Object> buildOppColumns() {
        return new List<Object>{
            new Map<String, Object>{
                'fieldName' => 'NameURL',
                'label' => 'Name',
                'type' => 'url',
                'typeAttributes' => new Map<String, Object>{
                    'label' => new Map<String, Object>{ 'fieldName' => 'Name' },
                    'target' => '_blank'
                }
            },
            new Map<String, Object>{ 'fieldName' => 'StageName', 'label' => 'Stage' },
            new Map<String, Object>{ 'fieldName' => 'DMT_RUP_Initial_Date__c', 'label' => 'Initial Date' },
            new Map<String, Object>{ 'fieldName' => 'DMT_RUP_Maturity_Date__c', 'label' => 'Maturity Date' }
        };
    }
}