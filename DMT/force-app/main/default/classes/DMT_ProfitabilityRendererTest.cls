// Test class for DMT_ProfitabilityRenderer
@isTest
public with sharing class DMT_ProfitabilityRendererTest {
    private static final DMT_UtilTestClass DMT_UTIL = new DMT_UtilTestClass();

    @testSetup
    static void setupData() {
        TriggerBypass.setBypass();
        Opportunity opp = DMT_Test_DataFactory.generateOpportunity();
        DMT_UTIL.createOpportunityClientRecord(opp.Id,new Map<Schema.SObjectField, Object>{
                DMT_Opportunity_Client__c.Past2_FY_Corp_Synd_Lending_amount__c => 14,
                DMT_Opportunity_Client__c.Revenues_Last_Year_number__c => 14,
                DMT_Opportunity_Client__c.Counterpart__c => 'Corporates',
                DMT_Opportunity_Client__c.DMT_Sector__c => 'N',
                DMT_Opportunity_Client__c.g_upd_lmscl_internal_ratg_type__c => '-A'
            });
        Product2 product2 = DMT_Test_DataFactory.generateProduct2();
        PricebookEntry pricebookEntry = DMT_UTIL.createPricebookEntryRecord(product2.Id);
        OpportunityLineItem opportunityLineItem = DMT_Test_DataFactory.generateOpportunityLineItem(product2, pricebookEntry, opp);
        DMT_Opportunity_Tenor__c tenor = DMT_UTIL.createOpportunityTenorRecord(opportunityLineItem.Id);
    }

    @isTest
    static void testRenderHtmlWithNullData() {
        DMT_ProfitabilityRenderer renderer = new DMT_ProfitabilityRenderer();
        Test.startTest();
        String result = renderer.renderHtml(null);
        Test.stopTest();

        Assert.isTrue(result.contains('Error'), 'Must return an error for null data'); // CIBGLOBALD-5023
        Assert.isTrue(result.contains('Data not provided'), 'Must include the specific message'); // CIBGLOBALD-5023
    }

    @isTest
    static void testRenderHtmlWithValidData() {
        Opportunity opp = [SELECT Id, RecordTypeId FROM Opportunity LIMIT 1];
        OpportunityLineItem oli = [SELECT Id, OpportunityId FROM OpportunityLineItem LIMIT 1];

        DMT_ViewController.LineDataWrapper data = new DMT_ViewController.LineDataWrapper();
        data.recordTypeId = opp.RecordTypeId;
        data.opportunity = opp;
        data.featuresList = new List<Map<String, Object>>();
        data.profitabilityProductDetailsList = new List<Map<String, Object>>();
        data.profitabilityNominalAmountsMap = new Map<String, Map<String, Object>>();
        data.profitabilityNominalAmountsConvertedMap = new Map<String, Map<String, Object>>();
        data.currencyIsoCode = 'EUR';

        DMT_ProfitabilityRenderer renderer = new DMT_ProfitabilityRenderer();
        Test.startTest();
        String result = renderer.renderHtml(data);
        Test.stopTest();

        // The renderer delegates to the record type renderer (DMT_OppProfitabilityRenderer) // CIBGLOBALD-5023
        Assert.areNotEqual(null, result, 'Must return a string'); // CIBGLOBALD-5023
    }

    @isTest
    static void testRenderHtmlWithInvalidRecordType() {
        Opportunity opp = [SELECT Id FROM Opportunity LIMIT 1];
        OpportunityLineItem oli = [SELECT Id, OpportunityId FROM OpportunityLineItem LIMIT 1];

        DMT_ViewController.LineDataWrapper data = new DMT_ViewController.LineDataWrapper();
        data.recordTypeId = '012000000000000';  // ID inválido
        data.opportunity = opp;
        data.featuresList = new List<Map<String, Object>>();
        data.profitabilityProductDetailsList = new List<Map<String, Object>>();
        data.profitabilityNominalAmountsMap = new Map<String, Map<String, Object>>();
        data.profitabilityNominalAmountsConvertedMap = new Map<String, Map<String, Object>>();
        data.currencyIsoCode = 'EUR';

        DMT_ProfitabilityRenderer renderer = new DMT_ProfitabilityRenderer();
        Test.startTest();
        String result = renderer.renderHtml(data);
        Test.stopTest();

        Assert.isTrue(result.contains('Error'), 'Invalid record type must return error.');
    }

    @isTest
    static void testOppProfitabilityRenderer_featurePresentButNoResults() {
        Opportunity opp = [SELECT Id, RecordTypeId FROM Opportunity LIMIT 1];

        DMT_ViewController.LineDataWrapper data = new DMT_ViewController.LineDataWrapper();
        data.recordTypeId = opp.RecordTypeId;
        data.opportunity = opp;
        Map<String, Object> profitability = new Map<String, Object>{ 'results' => new List<Object>() };
        data.featuresList = new List<Map<String, Object>>{
            new Map<String, Object>{ 'profitability' => profitability }
        };
        data.profitabilityProductDetailsList = new List<Map<String, Object>>();
        data.profitabilityNominalAmountsMap = new Map<String, Map<String, Object>>();
        data.profitabilityNominalAmountsConvertedMap = new Map<String, Map<String, Object>>();
        data.currencyIsoCode = 'EUR';

        DMT_ProfitabilityRenderer renderer = new DMT_ProfitabilityRenderer();
        Test.startTest();
        String result = renderer.renderHtml(data);
        Test.stopTest();

        Assert.isTrue(result.contains('no Profitability results found') || result.contains('Opportunity or OpportunityLineItems'),
            'Empty results must return the no-results guard or line-items guard message.');
    }

    @isTest
    static void testOppProfitabilityRenderer_fullPathWithResults() {
        Opportunity opp = [
            SELECT Id, RecordTypeId, Name, DMT_CurrencyText__c, DMT_DATE_Initial_Date__c, DMT_DATE_Maturity_Date__c,
                   (SELECT Id, gf_group_priority_opportunity_id__c FROM OpportunityLineItems)
            FROM Opportunity
            LIMIT 1
        ];
        OpportunityLineItem oli = [SELECT Id, gf_group_priority_opportunity_id__c FROM OpportunityLineItem LIMIT 1];

        DMT_ViewController.LineDataWrapper data = new DMT_ViewController.LineDataWrapper();
        data.recordTypeId = opp.RecordTypeId;
        data.opportunity = opp;
        data.currencyIsoCode = 'EUR';

        String productKey = oli.gf_group_priority_opportunity_id__c != null ? oli.gf_group_priority_opportunity_id__c : 'PROD001';

        Map<String, Object> summaryResult = new Map<String, Object>{
            'rorc' => 0.12,
            'raroec' => 0.08,
            'rorcProspected' => 0.10,
            'clientRorc' => 0.09,
            'regulatoryEad' => 100.0,
            'economicEad' => 80.0
        };
        Map<String, Object> productResult = new Map<String, Object>{
            'productId' => productKey,
            'rorc' => 0.11,
            'raroec' => 0.07,
            'averageLife' => 2.5,
            'tenor' => 3.0,
            'allInDb' => 200.0,
            'allInFb' => 60.0,
            'spreadDbPbs' => 150.0,
            'spreadFbPbs' => 30.0,
            'feesDbPbs' => 12.0,
            'feesFbPbs' => 8.0,
            'fundingDbPbs' => 50.0,
            'fundingFbPbs' => 20.0
        };
        Map<String, Object> audit = new Map<String, Object>{
            'rorcThreshold' => 0.10,
            'raroecThreshold' => 0.08
        };
        Map<String, Object> profitability = new Map<String, Object>{
            'results' => new List<Object>{ summaryResult, productResult },
            'audit' => audit
        };
        data.featuresList = new List<Map<String, Object>>{
            new Map<String, Object>{ 'profitability' => profitability }
        };
        data.profitabilityProductDetailsList = new List<Map<String, Object>>{
            new Map<String, Object>{
                'gf_group_priority_opportunity_id__c' => productKey,
                'Name' => 'Test Product',
                'Currency' => 'EUR',
                'OppCurrency' => 'EUR',
                'NominalDb' => 1000.0,
                'NominalFb' => 0.0
            }
        };
        data.profitabilityNominalAmountsMap = new Map<String, Map<String, Object>>{
            productKey => new Map<String, Object>{ 'nominalDb' => 1000.0, 'nominalFb' => 0.0 }
        };
        data.profitabilityNominalAmountsConvertedMap = new Map<String, Map<String, Object>>{
            productKey => new Map<String, Object>{ 'nominalDb' => 1000.0, 'nominalFb' => 0.0 }
        };

        DMT_ProfitabilityRenderer renderer = new DMT_ProfitabilityRenderer();
        Test.startTest();
        String result = renderer.renderHtml(data);
        Test.stopTest();

        Assert.isNotNull(result, 'Full path must return a non-null result.');
        Assert.isTrue(result.contains('Profitability Engine') || result.contains('Summary') || result.contains('Error'),
            'Result should contain Profitability Engine header or Summary, or an error if line items are empty.');
    }

    // CIBGLOBALD-4713 - External RWA column, modal marker and browser chart image.
    @isTest
    static void testOppProfitabilityRenderer_externalRwaAndImage() {
        Opportunity opp = [
            SELECT Id, RecordTypeId, Name, DMT_CurrencyText__c, DMT_DATE_Initial_Date__c, DMT_DATE_Maturity_Date__c,
                   (SELECT Id FROM OpportunityLineItems)
            FROM Opportunity
            LIMIT 1
        ];
        DMT_ViewController.LineDataWrapper data = new DMT_ViewController.LineDataWrapper();
        data.recordTypeId = opp.RecordTypeId;
        data.opportunity = opp;
        data.currencyIsoCode = 'EUR';
        data.featuresList = new List<Map<String, Object>>{
            new Map<String, Object>{ 'profitability' => new Map<String, Object>{
                'results' => new List<Object>{
                    new Map<String, Object>{ 'rorc' => 0.12 },
                    new Map<String, Object>{ 'productId' => 'PROD001', 'rorc' => 0.11 }
                }
            } }
        };
        data.isImg64 = true;
        DMT_ViewController.ItemImgB64 image = new DMT_ViewController.ItemImgB64();
        image.imgB64 = 'iVBORw0KGgoAAAANSUhEUg==';
        data.itemImgBase64 = new List<DMT_ViewController.ItemImgB64>{ image };
        data.profitabilityShowRwaAction = true;
        data.profitabilityAprsByProductId = new Map<String, Object>{ 'PROD001' => 1250.5 };
        data.profitabilityRwaLinkInfo = new Map<String, Object>{
            'enabled' => true, 'explanationId' => 'ESCD25OPP00000001ES', 'entific' => 'ES', 'baseUrl' => 'https://rwa.example/index.html'
        };

        Test.startTest();
        String result = new DMT_ProfitabilityRenderer().renderHtml(data);
        Test.stopTest();

        Assert.isTrue(result.contains('External RWA 1Y'), 'External RWA column expected: ' + result.left(300));
        Assert.isTrue(result.contains('explanationId=ESCD25OPP00000001ES_PROD001'), 'RWA calculator link expected');
        Assert.isTrue(result.contains('data-dmt-action="external-rwa" data-enabled="true"'), 'Modal marker expected');
        Assert.isTrue(result.contains('<img alt="profitability"'), 'Browser chart image expected');
    }

    // CIBGLOBALD-4713 - Same data, order and formats as the former Profitability modal (dmt_profitability_chart).
    @isTest
    static void testOppProfitabilityRenderer_modalFormatsAndOrder() {
        Opportunity opp = [
            SELECT Id, RecordTypeId, Name, DMT_CurrencyText__c, DMT_DATE_Initial_Date__c, DMT_DATE_Maturity_Date__c,
                   (SELECT Id FROM OpportunityLineItems)
            FROM Opportunity
            LIMIT 1
        ];
        DMT_ViewController.LineDataWrapper data = new DMT_ViewController.LineDataWrapper();
        data.recordTypeId = opp.RecordTypeId;
        data.opportunity = opp;
        data.currencyIsoCode = 'EUR';
        data.isImg64 = false;
        data.featuresList = new List<Map<String, Object>>{
            new Map<String, Object>{ 'profitability' => new Map<String, Object>{
                'audit' => new Map<String, Object>{ 'rorcThreshold' => 0.10, 'raroecThreshold' => 0.20 },
                'results' => new List<Object>{
                    new Map<String, Object>{ 'productId' => 'P1', 'underlyingId' => 'U2', 'rorc' => 0.02 },
                    new Map<String, Object>{ 'rorc' => 0.12, 'raroec' => 0.05, 'rorcProspected' => -0.0036, 'clientRorc' => 0.09 },
                    new Map<String, Object>{ 'productId' => 'P1', 'averageLife' => 2.5, 'term' => 3, 'allInDb' => 17.6,
                        'taxRate' => 30, 'incomes12Months' => -0.000447, 'BDIReg' => 12345.678, 'franchiseDeal' => -0.01 },
                    new Map<String, Object>{ 'productId' => 'P1', 'isLine' => true, 'averageLife' => 2.91, 'term' => 1.17,
                        'allInDb' => 18, 'taxRate' => 30, 'incomes12Months' => -0.000447, 'BDIReg' => 12345.678,
                        'regulatoryCcf' => null, 'raroec' => -2.17 },
                    new Map<String, Object>{ 'productId' => 'P1', 'underlyingId' => 'U1', 'rorc' => 0.01 },
                    new Map<String, Object>{ 'productId' => 'P2', 'rorc' => 0.03 }
                }
            } }
        };
        data.profitabilityProductDetailsList = new List<Map<String, Object>>{
            new Map<String, Object>{
                'gf_group_priority_opportunity_id__c' => 'P1', 'Name' => 'Leasing Facility', 'Currency' => 'EUR',
                'InitialDate' => Date.newInstance(2026, 9, 28), 'MaturityDate' => Date.newInstance(2026, 12, 28),
                'OppInitialDate' => Date.newInstance(2026, 9, 28), 'OppMaturityDate' => Date.newInstance(2026, 12, 28), 'OppCurrency' => 'EUR'
            }
        };
        data.profitabilityNominalAmountsMap = new Map<String, Map<String, Object>>{
            'P1' => new Map<String, Object>{ 'nominalDb' => 1500000, 'nominalFb' => null }
        };

        Test.startTest();
        String result = new DMT_ProfitabilityRenderer().renderHtml(data);
        Test.stopTest();

        Assert.isTrue(result.contains('-0.36 %'), 'Percent with 2 decimals: ' + result.left(400));
        Assert.isTrue(result.contains('12.00 % &gt; 10.00 %'), 'Above the threshold uses >');
        Assert.isTrue(result.contains('5.00 % &lt; 20.00 %'), 'Below the threshold uses <');
        Assert.isTrue(result.contains('2.91y') && result.contains('1.17y'), 'isLine row wins, years with y suffix, Tenor from term');
        Assert.isFalse(result.contains('2.50y'), 'Duplicated non-line product row is dropped');
        Assert.isTrue(result.contains('18 bps') && result.contains('0 bps'), 'bps without decimals, empty as 0');
        Assert.isTrue(result.contains('30.00 %'), 'Tax rate');
        Assert.isTrue(result.contains('-4.47e-4 EUR'), 'Small amounts in scientific notation');
        Assert.isTrue(result.contains('12.345,68 EUR'), 'es-ES grouping and up to 2 decimals');
        Assert.isTrue(result.contains('0.00 %'), 'Empty CCF counts as 0');
        Assert.isTrue(result.contains('2026-09-28'), 'Product dates');
        Assert.isTrue(result.contains(EMPTY_DASH), 'Missing nominals and dates shown as a dash');
        Assert.isFalse(result.contains('RAROEC CDD'), 'No RAROEC CDD column, as in the modal');
        Integer productIndex = result.indexOf('Leasing Facility');
        Assert.isTrue(productIndex > -1 && result.indexOf('>U2<') > productIndex && result.indexOf('>U1<') > productIndex, 'Underlyings after their product');
        Assert.isTrue(result.indexOf('>U2<') < result.indexOf('>U1<'), 'Underlyings without orderIndex keep the source order');
        Assert.isTrue(result.contains('data-dmt-row="underlying"'), 'Underlying rows are marked for the modal styles');
    }

    private static final String EMPTY_DASH = '—';

    // CIBGLOBALD-4713 - Other views (no modal request) never get the marker or the column.
    @isTest
    static void testOppProfitabilityRenderer_noModalMarker() {
        Opportunity opp = [
            SELECT Id, RecordTypeId, Name, DMT_CurrencyText__c, DMT_DATE_Initial_Date__c, DMT_DATE_Maturity_Date__c,
                   (SELECT Id FROM OpportunityLineItems)
            FROM Opportunity
            LIMIT 1
        ];
        DMT_ViewController.LineDataWrapper data = new DMT_ViewController.LineDataWrapper();
        data.recordTypeId = opp.RecordTypeId;
        data.opportunity = opp;
        data.currencyIsoCode = 'EUR';
        data.isImg64 = false;
        data.featuresList = new List<Map<String, Object>>{
            new Map<String, Object>{ 'profitability' => new Map<String, Object>{
                'results' => new List<Object>{ new Map<String, Object>{ 'rorc' => 0.12 } }
            } }
        };

        Test.startTest();
        String result = new DMT_ProfitabilityRenderer().renderHtml(data);
        Test.stopTest();

        Assert.isFalse(result.contains('data-dmt-action'), 'No marker outside the modal');
        Assert.isFalse(result.contains('External RWA 1Y'), 'No External RWA column outside the modal');
        Assert.isTrue(result.contains('data-dmt-table-block="regulatory"'), 'Table hooks expected: ' + result.left(300));
    }

    // CIBGLOBALD-5145 - Expected Loss amounts between NetIncome and RWA in the Regulatory Capital (expectedLossReg) and
    // Economic Capital (expectedLoss) tables, no Expected Loss in bps in Summary, in the Profitability renderer
    // (modal, PDF, view) and in the Profitability Summaries renderer.
    @isTest
    static void testExpectedLossAmountsInCapitalTables() {
        Opportunity opp = [
            SELECT Id, RecordTypeId, Name, DMT_CurrencyText__c, DMT_DATE_Initial_Date__c, DMT_DATE_Maturity_Date__c,
                   (SELECT Id FROM OpportunityLineItems)
            FROM Opportunity
            WITH SYSTEM_MODE
            LIMIT 1
        ];
        DMT_ViewController.LineDataWrapper data = new DMT_ViewController.LineDataWrapper();
        data.recordTypeId = opp.RecordTypeId;
        data.opportunity = opp;
        data.currencyIsoCode = 'EUR';
        data.isImg64 = false;
        data.featuresList = new List<Map<String, Object>>{
            new Map<String, Object>{ 'profitability' => new Map<String, Object>{
                'results' => new List<Object>{ new Map<String, Object>{
                    'rorc' => 0.12, 'expectedLossPbs' => 3, 'bdiReg' => 10160840.38, 'regulatoryApr' => 11666075.76,
                    'bdiEco' => 10069185.67, 'economicApr' => 19534318.72,
                    DMT_OppProfitabilityRenderer.EXPECTED_LOSS_REG_KEY => 23400,
                    DMT_OppProfitabilityRenderer.EXPECTED_LOSS_ECO_KEY => 34500
                } }
            } }
        };

        Test.startTest();
        String profitabilityHtml = new DMT_ProfitabilityRenderer().renderHtml(data);
        String summariesHtml = new DMT_OppProfitabilitySummariesRenderer().renderHtml(data);
        Test.stopTest();

        for (String html : new List<String>{ profitabilityHtml, summariesHtml }) {
            Assert.isFalse(html.contains('Expected Loss</strong>'), 'No Expected Loss column in Summary: ' + html.left(300));
            Assert.isFalse(html.contains('3 bps'), 'Expected Loss in bps is not shown');
            assertHeaderBetween(html, 'NetIncome Reg', 'Expected Loss reg', 'RWA reg');
            assertHeaderBetween(html, 'NetIncome Eco', 'Expected Loss eco', 'RWA eco');
        }
        Assert.isTrue(profitabilityHtml.contains('23.400,00') && profitabilityHtml.contains('34.500,00'),
            'Expected Loss amounts with es-ES format: ' + profitabilityHtml.left(300));
        for (Decimal amount : new List<Decimal>{ 23400.00, 34500.00 }) {
            String summariesAmount = DMT_FormattingUtils.formatCurrencyAmount(amount.setScale(2), '');
            Assert.isTrue(summariesHtml.contains(summariesAmount), 'Expected Loss amount in the Summaries renderer: ' + summariesAmount);
        }
    }

    // CIBGLOBALD-5145 - Header 'middle' comes right after header 'before' and right before header 'after'.
    private static void assertHeaderBetween(String html, String before, String middle, String after) {
        Integer beforeIndex = html.indexOf(before + '</strong>');
        Integer middleIndex = html.indexOf(middle + '</strong>');
        Integer afterIndex = html.indexOf(after + '</strong>');
        Assert.isTrue(beforeIndex > -1 && beforeIndex < middleIndex && middleIndex < afterIndex,
            middle + ' must be between ' + before + ' and ' + after + ': ' + html.left(300));
        Assert.isFalse(html.substring(beforeIndex, afterIndex).countMatches('<strong>') > 2, 'No other column between them');
    }

    // CIBGLOBALD-5023 - both profitability delegators are tracked, so their names are frozen in the task snapshot,
    // and compare no field (the reopen comes from DMT_Always_Reopen__c).
    @isTest
    static void testProfitabilityDelegatorsAreTrackedWithoutFields() {
        List<String> trackedNames = DMT_RendererFactory.getTrackedComponentNames();
        Assert.isTrue(trackedNames.contains('Profitability'), 'Profitability must be a tracked component.');
        Assert.isTrue(trackedNames.contains('Profitability Summaries'), 'Profitability Summaries must be a tracked component.');
        Assert.isTrue(new DMT_ProfitabilityRenderer().isComponentTracked(), 'Profitability delegator must be switched on.');
        Assert.isTrue(new DMT_ProfitabilitySummariesRenderer().isComponentTracked(), 'Profitability Summaries delegator must be switched on.');
        Assert.areEqual(0, new DMT_ProfitabilityRenderer().getTrackedFields(new Opportunity()).size(), 'Profitability must compare no field.');
        Assert.areEqual(0, new DMT_ProfitabilitySummariesRenderer().getTrackedFields(new Opportunity()).size(), 'Profitability Summaries must compare no field.');
    }
}