// CIBGLOBALD-4117 - this renderer had no test coverage at all before this fix. Self-contained
// tracking, same as every other Treasury geography variant - DMT_ProductsRenderer resolves to this
// class only when the Line is Treasury + Booking_Geography__c = 'MX'.
@IsTest
private class DMT_TreasuryProductsRenderer_MXTest {
    // CIBGLOBALD-5255 - record type the Products delegator routes to the Treasury variants
    private static final Id TREASURY_RECORD_TYPE_ID = Schema.SObjectType.DMT_Line__c.getRecordTypeInfosByDeveloperName().get('TreasurySettlement').getRecordTypeId();

    @IsTest
    static void testNullData() {
        DMT_TreasuryProductsRenderer_MX renderer = new DMT_TreasuryProductsRenderer_MX();
        Assert.areEqual('', renderer.renderHtml(null), 'Null data must return an empty string, same as every other Treasury geography variant.');
    }

    @IsTest
    static void testNullLineProductList() {
        DMT_TreasuryProductsRenderer_MX renderer = new DMT_TreasuryProductsRenderer_MX();
        DMT_ViewController.LineDataWrapper data = new DMT_ViewController.LineDataWrapper();
        data.line = new DMT_Line__c(Name = 'MX Line');
        data.lineProductList = null;
        Assert.areEqual('', renderer.renderHtml(data), 'Null lineProductList must return an empty string.');
    }

    @IsTest
    static void testHappyPathRendersSummaryAndRiskTables() {
        DMT_TreasuryProductsRenderer_MX renderer = new DMT_TreasuryProductsRenderer_MX();
        DMT_ViewController.LineDataWrapper data = new DMT_ViewController.LineDataWrapper();
        data.line = new DMT_Line__c(
            Name = 'MX Line',
            CurrencyIsoCode = 'MXN',
            DvP_Amount__c = 1000,
            FD_Amount__c = 2000,
            DMT_Additional_Restrictions__c = 'No repos allowed',
            DMT_Comments__c = 'Reviewed quarterly'
        );
        data.lineProductList = new List<DMT_Line_Product_Item__c>();
        data.riskLineList = new List<DMT_Risk_Line_Term__c>{
            (DMT_Risk_Line_Term__c) JSON.deserialize(
                '{"DMT_Risk_Type__c":"Derivatives","DMT_Amount__c":50}',
                DMT_Risk_Line_Term__c.class
            )
        };

        String result = renderer.renderHtml(data);

        Assert.isTrue(result.contains('No repos allowed'), 'DMT_Additional_Restrictions__c value must be rendered.');
        Assert.isTrue(result.contains('Reviewed quarterly'), 'DMT_Comments__c value must be rendered.');
        Assert.isTrue(result.contains('COUNTERPARTY RISK (DERIVATIVES RISK LINE)'), 'Derivatives risk table must be rendered.');
    }

    // CIBGLOBALD-4117 - exercises the restriction-table path (Product_Code_Value__c matching
    // against DMT_OperationalRestrictionsTRSR__mdt), untouched by the other tests here. No MX
    // configuration records are guaranteed to exist in every org, so this only proves the method
    // runs end to end without throwing - not that a specific restriction row renders.
    @IsTest
    static void testRenderHtmlWithLineProductsDoesNotThrow() {
        DMT_TreasuryProductsRenderer_MX renderer = new DMT_TreasuryProductsRenderer_MX();
        DMT_ViewController.LineDataWrapper data = new DMT_ViewController.LineDataWrapper();
        data.line = new DMT_Line__c(Name = 'MX Line', CurrencyIsoCode = 'MXN');
        data.riskLineList = new List<DMT_Risk_Line_Term__c>();
        data.lineProductList = new List<DMT_Line_Product_Item__c>{
            new DMT_Line_Product_Item__c(
                Name = 'Product A',
                Product_Code_Value__c = 'DOES-NOT-MATCH-ANY-CONFIG',
                DMT_DerivativeRestriction__c = false,
                DMT_FDRestriction__c = false,
                DMT_DVPRestriction__c = false
            )
        };

        // CIBGLOBALD-5255 - the restrictions come from the wrapper, loaded by DMT_ViewController.loadDataForComponents (routed by the Products delegator)
        data.recordTypeId = TREASURY_RECORD_TYPE_ID;
        data.line.Booking_Geography__c = 'MX';
        DMT_ViewController.loadDataForComponents(data, new Set<String>{ 'Products' });
        String result = renderer.renderHtml(data);

        Assert.isNotNull(result, 'Renderer must return a non-null result even when no restriction configuration matches.');
    }

    // CIBGLOBALD-5255 - Products on a Treasury MX Line with products: the MX restrictions are loaded once, in display order,
    // with no SOQL counted (custom metadata), and renderHtml does not query
    @IsTest
    static void testLoadDataForComponentsLoadsMxRestrictionsOnce() {
        DMT_ViewController.LineDataWrapper data = mxDataWithOneProduct();

        Test.startTest();
        Integer queriesStart = Limits.getQueries();
        DMT_ViewController.loadDataForComponents(data, new Set<String>{ 'Products' });
        List<DMT_OperationalRestrictionsTRSR__mdt> firstLoad = data.operationalRestrictionsMX;
        DMT_ViewController.loadDataForComponents(data, new Set<String>{ 'Products' });
        String result = new DMT_ProductsRenderer().renderHtml(data);
        Integer queries = Limits.getQueries() - queriesStart;
        Test.stopTest();

        List<DMT_OperationalRestrictionsTRSR__mdt> expected = DMT_View_Selector.getOperationalRestrictionsOrdered('MX');
        Assert.isTrue(data.loadedDataRequirements.contains(DMT_ViewController.DATA_OPERATIONAL_RESTRICTIONS_MX), 'The MX restrictions must be marked as loaded.');
        Assert.areEqual(expected, data.operationalRestrictionsMX, 'The wrapper holds the active MX restrictions in OrderRestriction__c order.');
        Assert.isTrue(firstLoad === data.operationalRestrictionsMX, 'A second load must not replace the list already loaded.');
        Assert.areEqual(0, queries, 'Custom metadata reads and renderHtml count no SOQL.');
        Assert.isFalse(result.contains('<div>Error:'), 'Products must render the MX layout: ' + result);
    }

    // CIBGLOBALD-5255 - rendering the restriction tables without the loader fails loud instead of rendering without restrictions
    @IsTest
    static void testRenderHtmlFailsLoudWhenRestrictionsNotLoaded() {
        DMT_ViewController.LineDataWrapper data = mxDataWithOneProduct();

        String result = new DMT_ProductsRenderer().renderHtml(data);

        Assert.isTrue(result.contains(DMT_ViewController.DATA_OPERATIONAL_RESTRICTIONS_MX + ' not loaded by DMT_ViewController.loadDataForComponents'), 'Products must show the not-loaded error: ' + result);
    }

    // CIBGLOBALD-5255 - the Products delegator declares only what the routed variant needs: MX with products -> the restrictions;
    // MX without products, another geography or an Opportunity view -> nothing
    @IsTest
    static void testProductsDelegatorDeclaresRequirementsOfTheRoutedVariant() {
        DMT_ViewController.LineDataWrapper mxData = mxDataWithOneProduct();
        DMT_ViewController.LineDataWrapper mxNoProducts = mxDataWithOneProduct();
        mxNoProducts.lineProductList = new List<DMT_Line_Product_Item__c>();
        DMT_ViewController.LineDataWrapper coData = mxDataWithOneProduct();
        coData.line.Booking_Geography__c = 'CO';
        DMT_ViewController.LineDataWrapper oppData = new DMT_ViewController.LineDataWrapper();
        oppData.recordTypeId = Schema.SObjectType.Opportunity.getRecordTypeInfosByDeveloperName().get('DMT_Opportunity').getRecordTypeId();
        DMT_ProductsRenderer delegator = new DMT_ProductsRenderer();

        Assert.areEqual(new Set<String>{ DMT_ViewController.DATA_OPERATIONAL_RESTRICTIONS_MX }, delegator.getDataRequirements(mxData), 'MX with products needs the restrictions.');
        Assert.isTrue(delegator.getDataRequirements(mxNoProducts).isEmpty(), 'MX without products renders no restriction table.');
        Assert.isTrue(delegator.getDataRequirements(coData).isEmpty(), 'Other geographies route to another variant.');
        Assert.isTrue(delegator.getDataRequirements(oppData).isEmpty(), 'An Opportunity view routes to the Opportunity products renderer.');
        Assert.isTrue(delegator.getDataRequirements(null).isEmpty(), 'No data means no requirement.');
    }

    // CIBGLOBALD-5255 - the restrictions come from the wrapper, so the test supplies them: a product matching a restriction
    // shown in the three layout2 sections renders one row per section, with the columns the restriction does not disable
    @IsTest
    static void testRestrictionTablesRenderTheLoadedRestrictions() {
        DMT_ViewController.LineDataWrapper data = mxDataWithOneProduct();
        data.lineProductList[0].Product_Code_Value__c = 'UT-MX-PRODUCT';
        data.lineProductList[0].DMT_DerivativeRestriction__c = true;
        data.loadedDataRequirements.add(DMT_ViewController.DATA_OPERATIONAL_RESTRICTIONS_MX);
        data.operationalRestrictionsMX = new List<DMT_OperationalRestrictionsTRSR__mdt>{
            new DMT_OperationalRestrictionsTRSR__mdt(
                DMT_Operational_Restrictions_Name__c = 'ut-mx-product',
                DMT_Derivatives_layout2__c = true,
                DMT_Depos_layout2__c = true,
                DMT_Repos_layout2__c = true,
                MaturityTerm_Disabled__c = false,
                FD_Disabled__c = true,
                DVP_Disabled__c = false
            )
        };

        String result = new DMT_TreasuryProductsRenderer_MX().renderHtml(data);

        Assert.areEqual(3, result.countMatches('data-dmt-table-row="true"'), 'One row per section the restriction is shown in: ' + result);
        Assert.isTrue(result.contains('DERIVATIVES RESTRICTIONS') && result.contains('DEPOS RESTRICTIONS') && result.contains('REPOS RESTRICTIONS'), 'The three restriction tables must render: ' + result);
        Assert.isTrue(result.contains('MATURITY TERM'), 'Maturity term is not disabled for the row.');
        Assert.isFalse(result.contains('FD LINE'), 'FD is disabled for every row of the tables.');
        Assert.isTrue(result.contains('DVP LINE'), 'DvP is not disabled for the row.');
    }

    // CIBGLOBALD-5255 - Treasury MX Line wrapper with one product (in memory)
    private static DMT_ViewController.LineDataWrapper mxDataWithOneProduct() {
        DMT_ViewController.LineDataWrapper data = new DMT_ViewController.LineDataWrapper();
        data.recordTypeId = TREASURY_RECORD_TYPE_ID;
        data.line = new DMT_Line__c(Name = 'MX Line', CurrencyIsoCode = 'MXN', Booking_Geography__c = 'MX');
        data.riskLineList = new List<DMT_Risk_Line_Term__c>();
        data.lineProductList = new List<DMT_Line_Product_Item__c>{
            new DMT_Line_Product_Item__c(Name = 'Product A', Product_Code_Value__c = 'DOES-NOT-MATCH-ANY-CONFIG')
        };
        return data;
    }

    // CIBGLOBALD-4117 - self-reports its own tracked fields; this is the sole place
    // Product_Code_Value__c can be tracked at all, since DMT_ProductsRenderer resolves straight to
    // this renderer for MX Treasury Lines - there is no union step to fall back on.
    @IsTest
    static void testTrackingMethodsAreSelfContained() {
        DMT_TreasuryProductsRenderer_MX renderer = new DMT_TreasuryProductsRenderer_MX();
        DMT_Line__c record = new DMT_Line__c();

        Set<String> lineFields = new Set<String>(renderer.getTrackedFields(record));
        Assert.isTrue(lineFields.contains('Booking_Geography__c'), 'Must self-fold the geography switch field.');
        Assert.isTrue(lineFields.contains('DvP_Amount__c'), 'Must track its own displayed fields.');

        Map<String, List<String>> byObject = renderer.getTrackedFieldsByObject(record);
        Assert.areEqual(lineFields, new Set<String>(byObject.get('DMT_Line__c')), 'DMT_Line__c key must match getTrackedFields exactly.');
        Assert.isTrue(
            new Set<String>(byObject.get('DMT_Line_Product_Item__c')).contains('Product_Code_Value__c'),
            'Product_Code_Value__c must be tracked - it decides which restriction section a product falls into.'
        );

        List<DMT_ApprovalChangeStep_Helper.ChildSection> sections = renderer.getChildSections(record);
        Assert.areEqual(2, sections.size(), 'Must declare both child sections independently.');
    }
}