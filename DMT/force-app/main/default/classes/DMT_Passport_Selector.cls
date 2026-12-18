public with sharing class DMT_Passport_Selector {
    public static DMT_Line__c getLine(String recordId) {
        // CIBGLOBALD-4613 - Enhancement to existing process: DMT_Parent_Line__r.Amount__c added to this query (DMT_LineFeatureGenCons_Calc.validationRenovationOtherLines no longer queries the parent line)
        // Changes been made for CIBGLOBALD-5136 - Retrieve CreatedDate to populate the shared request body for lines.
        return [SELECT Name, CreatedDate, Waiver__c, DMT_Parent_Line__r.Amount__c, DMT_DerivativesAmount__c, Line_Id__c, DMT_Client_Entific__c, Booking_Geography__c, OwnerId, DMT_Status_Completed__c, Start_Date__c, End_Date__c, CurrencyIsoCode, Line_Details__c, Client__c, Client_Code__c, Client__r.Name, Client_Type__c,
                    Client__r.DES_Tax_Identification_Number__c, Custom_Association__c, Custom_Association__r.Name, Client__r.Group_Code_EGS__c, Client__r.DES_Main_Parent__r.Name, DvP_Amount__c, FD_Amount__c, DMT_Total_Amount__c, Client__r.DES_Activity__c,
                    Repos_Limit_6M__c, Repos_Limit__c, DMT_ClientStarCode__c, DMT_Client_Rating_Date__c, DMT_ClientRating__c, DMT_ClientContracts__c, DMT_Parent_Line__r.Line_Id__c, DMT_Parent_Line__r.CurrencyIsoCode, DMT_Parent_Line__r.DvP_Amount__c,
                    DMT_Parent_Line__r.FD_Amount__c, DMT_Parent_Line__r.DMT_DerivativesAmount__c, DMT_Parent_Line__r.End_Date__c, DMT_Parent_Line__r.Start_Date__c , DMT_ApproverGlobalBanker__r.DMT_External_Id__c, DMT_Booking_Unit_Risk_Analyst__r.DMT_External_Id__c, DMT_Approver__r.DMT_External_Id__c,
                    DMT_ApproverGlobalBanker__r.DMT_Approver_Code__c, DMT_Booking_Unit_Risk_Analyst__r.DMT_Approver_Code__c, DMT_Approver__r.DMT_Approver_Code__c,
                    // Changes been made for CIBGLOBALD-4969 - Load institution type in the existing line payload query.
                    DMT_Institution_Type__c, RecordType.DeveloperName, DMT_LastLevelId__c, Amount__c, Status__c, Closed__c, DMT_line_template_type__c, DMT_Parent_Line__c, DMT_Parent_Code_Form__c, gf_min_raroec_wo_fcg_per__c, gf_min_rorc_wo_fcg_per__c, CoreDocsTaxonomyValues__c
        FROM DMT_Line__c
        WHERE Id = :recordId WITH USER_MODE];
    }

    public static List<DMT_Risk_Line_Term__c> getRiskLineTerm(String recordId) {
        return getRiskLineTerm(recordId, new Set<String>{ DMT_Constants.RSK_DERIVATIVES }); // CIBGLOBALD-4613
    }

    // CIBGLOBALD-4613 - Risk line terms of a line filtered by DMT_Risk_Type__c (Derivatives / Depos / Repos / Equities), so one query serves several line tables
    public static List<DMT_Risk_Line_Term__c> getRiskLineTerm(String recordId, Set<String> riskTypes) {
        if (String.isBlank(recordId) || !(recordId instanceof Id)) {
            return new List<DMT_Risk_Line_Term__c>();
        }
        return getRiskLineTermsByLines(new Set<Id>{ (Id) recordId }, riskTypes).get((Id) recordId);
    }

    /**
     * CIBGLOBALD-4613 - Enhancement to existing process: transaction cache of DMT_Risk_Line_Term__c by line. Each line
     * is queried once with all its risk types and every caller filters in memory, so the passport payload
     * (DMT_Passport_Helper.buildStandardLinePayload: validationRenovation, parentConsumsStandard, checkValidations)
     * runs one query instead of one per caller. Rows keep the query order inside each line.
     */
    private static Map<Id, List<DMT_Risk_Line_Term__c>> riskLineTermsByLine = new Map<Id, List<DMT_Risk_Line_Term__c>>();

    // CIBGLOBALD-4613 - Enhancement to existing process: risk line terms of several lines (e.g. line and parent line) loaded in one query, filtered by DMT_Risk_Type__c
    public static Map<Id, List<DMT_Risk_Line_Term__c>> getRiskLineTermsByLines(Set<Id> lineIds, Set<String> riskTypes) {
        Set<Id> linesToQuery = new Set<Id>();
        for (Id lineId : lineIds) {
            if (lineId != null && !riskLineTermsByLine.containsKey(lineId)) {
                linesToQuery.add(lineId);
                riskLineTermsByLine.put(lineId, new List<DMT_Risk_Line_Term__c>());
            }
        }
        if (!linesToQuery.isEmpty()) {
            for (DMT_Risk_Line_Term__c term : [SELECT Id, DMT_Line__c, DMT_Risk_Type__c, DMT_End_Term__c, DMT_Init_Term__c, DMT_Amount__c, DMT_Parent_Product__c, DMT_Parent_Product__r.DMT_End_Term__c, DMT_Parent_Product__r.DMT_Amount__c, DMT_Parent_Product__r.gf_group_priority_line_id__c,
                    DMT_Parent_Product__r.CurrencyIsoCode
                    FROM DMT_Risk_Line_Term__c
                    WHERE DMT_Line__c IN :linesToQuery WITH USER_MODE]) {
                riskLineTermsByLine.get(term.DMT_Line__c).add(term);
            }
        }

        Map<Id, List<DMT_Risk_Line_Term__c>> result = new Map<Id, List<DMT_Risk_Line_Term__c>>();
        for (Id lineId : lineIds) {
            List<DMT_Risk_Line_Term__c> filteredTerms = new List<DMT_Risk_Line_Term__c>();
            if (lineId != null) {
                for (DMT_Risk_Line_Term__c term : riskLineTermsByLine.get(lineId)) {
                    if (riskTypes.contains(term.DMT_Risk_Type__c)) {
                        filteredTerms.add(term);
                    }
                }
            }
            result.put(lineId, filteredTerms);
        }
        return result;
    }

    // CIBGLOBALD-4613 - Enhancement to existing process: empties the transaction caches (risk line terms, product items) when that data is changed and read again in the same transaction
    @TestVisible
    private static void clearTransactionCache() {
        riskLineTermsByLine.clear();
        productLineItemsByLine.clear();
        riskLineTermsWithoutRiskTypeByLine.clear();
    }

    public static List<DMT_OperationalRestrictionsTRSR__mdt> getOperationalRestrictionMDT(String entific){
        // CIBGLOBALD-4613 - layout2 fields added to this query (DMT_Derivatives_layout2__c, DMT_Depos_layout2__c, DMT_Repos_layout2__c)
        return [SELECT Id, DeveloperName, MasterLabel, Language, NamespacePrefix, Label, QualifiedApiName,
        SystemModstamp, Entific__c, Product_Group__c, DMT_Operational_Restrictions_Name__c, Description__c,
        DVP_dependent_Derivatives__c, FD_dependent_Derivatives__c, DERIVATIVES_Editable__c, FD_Editable__c,
        DVP_Editable__c, Apply_Validations_FD__c, Apply_Validations_DVP__c, DERIVATIVES_Disabled__c, DVP_Disabled__c,
        FD_Disabled__c, OrderRestriction__c, isActive__c, DMT_Derivatives_layout2__c, DMT_Depos_layout2__c, DMT_Repos_layout2__c
        FROM DMT_OperationalRestrictionsTRSR__mdt
        WHERE Entific__c = :entific AND isActive__c = true];
    }

    public static List<DMT_Risk_Line_Term__c> getRiskLineAll(String recordId) {
        return [SELECT DMT_Amount__c, Name
            FROM DMT_Risk_Line_Term__c
            WHERE DMT_Line__c = :recordId WITH USER_MODE];
    }

    public static List<DMT_Risk_Line_Term__c> getRiskLineTermWithoutDerivatives(List<String> recordsId) {
        return [SELECT Id, DMT_End_Term__c, DMT_Line__r.Line_Id__c
            FROM DMT_Risk_Line_Term__c
            WHERE DMT_Line__r.Line_Id__c IN :recordsId AND DMT_Risk_Type__c != 'Derivatives' WITH USER_MODE];
    }

    public static List<DMT_Risk_Line_Term__c> getRiskLineTermWhithoutRiskType(String recordId) {
        if (String.isBlank(recordId) || !(recordId instanceof Id)) { // CIBGLOBALD-4613
            return new List<DMT_Risk_Line_Term__c>(); // CIBGLOBALD-4613
        } // CIBGLOBALD-4613
        return getRiskLineTermWhithoutRiskTypeByLines(new Set<Id>{ (Id) recordId }).get((Id) recordId); // CIBGLOBALD-4613
    }

    // CIBGLOBALD-4613 - Enhancement to existing process: transaction cache of the OtherProducts risk line terms (DMT_Risk_Line_Term__c without DMT_Risk_Type__c) by line, read by DMT_Passport_Helper.buildProductsForOtherProducts and DMT_LineFeatureGenCons_Calc.validationRenovationOtherLines
    private static Map<Id, List<DMT_Risk_Line_Term__c>> riskLineTermsWithoutRiskTypeByLine = new Map<Id, List<DMT_Risk_Line_Term__c>>();

    // CIBGLOBALD-4613 - Enhancement to existing process: OtherProducts risk line terms of several lines (e.g. line and parent line) loaded in one query
    public static Map<Id, List<DMT_Risk_Line_Term__c>> getRiskLineTermWhithoutRiskTypeByLines(Set<Id> lineIds) {
        Set<Id> linesToQuery = new Set<Id>();
        for (Id lineId : lineIds) {
            if (lineId != null && !riskLineTermsWithoutRiskTypeByLine.containsKey(lineId)) {
                linesToQuery.add(lineId);
                riskLineTermsWithoutRiskTypeByLine.put(lineId, new List<DMT_Risk_Line_Term__c>());
            }
        }
        if (!linesToQuery.isEmpty()) {
            for (DMT_Risk_Line_Term__c term : [SELECT Id, DMT_Line__c, DMT_End_Term__c, DMT_Line__r.Line_Id__c, g_global_product_family_id__c, g_global_product_subfamily_id__c, g_global_product_category_id__c, g_gbl_product_subcategory_id__c, g_global_product_id__c,
                    DMT_Amount__c, CurrencyIsoCode, (SELECT Id, g_currency_id__c FROM DMT_Currency_Provisions__r), (SELECT Id, g_limits_grid_guarantee_type__c FROM DMT_Warranties__r), DMT_LastLevelId__c, DMT_Product__r.DMT_Product_family__c,
                    DMT_Product__r.DMT_Product_Subfamily__c, DMT_Product__r.DMT_Product_category__c, DMT_Product__r.DMT_Product_Subcategory__c, DMT_Product__r.ProductCode, g_bullet_ind_type__c, DMT_Init_Term__c,
                    g_limit_sinds_ast_sctr_id__c, g_limit_sinds_ast_subsec_id__c, gf_inscol_months_grace_number__c, gf_loan_value_per__c, g_notary_crtfn_ind_type__c, g_gtee_public_adm_ind_type__c, gf_loan_eca_cntrb_per__c,
                    gf_min_raroec_fcg_per__c, gf_min_raroec_wo_fcg_per__c, gf_min_rorc_fcg_per__c, gf_min_rorc_wo_fcg_per__c, gf_revolvence_pd_days_number__c, g_multioperation_ind_type__c, DMT_Comments__c, g_branch_id__c, gf_group_priority_line_id__c,
                    DMT_Parent_Product__c, DMT_Parent_Product__r.DMT_End_Term__c, DMT_Parent_Product__r.DMT_Amount__c, DMT_Parent_Product__r.gf_group_priority_line_id__c,
                    DMT_Parent_Product__r.CurrencyIsoCode, DMT_Product__r.Name, g_expert_criteria_risk_type__c, Name
                    FROM DMT_Risk_Line_Term__c
                    WHERE DMT_Line__c IN :linesToQuery AND DMT_Risk_Type__c = '' WITH USER_MODE]) {
                riskLineTermsWithoutRiskTypeByLine.get(term.DMT_Line__c).add(term);
            }
        }

        Map<Id, List<DMT_Risk_Line_Term__c>> result = new Map<Id, List<DMT_Risk_Line_Term__c>>();
        for (Id lineId : lineIds) {
            result.put(lineId, lineId == null ? new List<DMT_Risk_Line_Term__c>() : new List<DMT_Risk_Line_Term__c>(riskLineTermsWithoutRiskTypeByLine.get(lineId)));
        }
        return result;
    }

    public static List<Opportunity> getOpportunity(String recordId) {
        // Changes been made for CIBGLOBALD-5136 - Retrieve CreatedDate to populate the shared request body for opportunities.
        List<Opportunity> opp = [SELECT Name, CreatedDate, DMT_Entity__c ,DMT_Sanction__c, DMT_CurrencyText__c,DMT_Opp_Id__c,DMT_CUR_Notional_Amount__c,DMT_Opportunity_amount__c,DMT_DATE_Maturity_Date__c,opp_external_id__c, DES_Client_Text__c,Booking__c,
                DES_Booking_Geography__c, OwnerId, StageName, DMT_DATE_Initial_Date__c, DES_Date_Won_Lost__c,Account.g_customer_id__c, CurrencyIsoCode, Account.Client_STAR_ID__c, Account.Name,
                Account.DES_Client_Type__c, Account.DES_Tax_Identification_Number__c, AccountId, Account.Group_Code_EGS__c, Account.DES_Main_Parent__r.Name, DMT_NUM_Version__c, Entific__c, CoreDocsTaxonomyValues__c,
                Account.DES_Group_Code__c, DMT_Threshold_Type__c, DMT_Parent_Opportunity__c
        FROM Opportunity
        WHERE Id = :recordId OR DMT_Opp_Id__c = :recordId WITH USER_MODE LIMIT 1];
        return opp;
    }

    public static Account getAccountWithRelatedListsFromOppId(String oppRecordId){ // CIBGLOBALD-2027
        return [SELECT Id, Name, Industry, DES_Group_Code__c,DES_Rating_Int__c, DES_Main_Parent__c, DES_Main_Parent__r.Name,g_customer_id__c, Client_STAR_ID__c, DES_Client_Type__c, DES_Tax_Identification_Number__c, Group_Code_EGS__c, DES_Structure_Type__c,DES_Segment__c, RecordType.DeveloperName,
                    /* Child Opportunity */
                    (
                        // Changes been made for CIBGLOBALD-5136 - Load CreatedDate for the Opportunity payload.
                        SELECT Id, Name, CreatedDate, DMT_Entity__c, DMT_Bussiness_Approved_Date__c,DMT_Opp_Id__c, DMT_branch_id_c__c, DMT_CUR_Notional_Amount__c, DMT_Opportunity_amount__c, DMT_DATE_Maturity_Date__c, opp_external_id__c, DES_Client_Text__c, Booking__c, DES_Booking_Geography__c,
                        OwnerId, StageName, DMT_DATE_Initial_Date__c, DES_Date_Won_Lost__c, CurrencyIsoCode, DMT_NUM_Version__c, Entific__c, AccountId, DMT_CurrencyText__c, DMT_Client_Type__c, Account.DES_Client_Type__c, Account.DES_Rating_Int__c,
                        Account.Client_STAR_ID__c, Account.Name,Account.g_customer_id__c, DMT_Sanction__c,DMT_Sanction__r.Start_Date__c,DMT_Sanction__r.End_Date__c,DMT_Sanction__r.DMT_Bussiness_Approved_Date__c,DMT_Sanction__r.DMT_Business_Approved_End_Date__c,DMT_Sanction__r.Line_Id__c,DMT_Sanction__r.DMT_Opportunity__c, DMT_Threshold_Type__c, DMT_Booking_Unit_Risk_Analyst__r.DMT_External_Id__c, DMT_ApproverGlobalBanker__r.DMT_External_Id__c, DMT_Approver__r.DMT_External_Id__c, CoreDocsTaxonomyValues__c,
                        DMT_Booking_Unit_Risk_Analyst__r.DMT_Approver_Code__c, DMT_ApproverGlobalBanker__r.DMT_Approver_Code__c, DMT_Approver__r.DMT_Approver_Code__c,
                        underwriting_agreement_type__c, RecordTypeId,DMT_Product_Area__c,DMT_CUR_Notional__c, DMT_Tenor__c, DMT_Capital_Action__c, DMT_ContingentCommitments__c, DMT_Confidential__c, DMT_Defense_Due_Diligence__c,
                        DMT_Booking_EFAN__c, DMT_SPPI_File_Uploaded__c, DMT_SPPI_Status__c, DMT_SPPI_User__c,
                        DMT_Financial_Sponsors__c, DMT_Structured_GTB__c, DMT_Credentials__c,
                        DMT_Sanction__r.DMT_Individual_Disposal_Approval__c, DMT_DealType__c, DMT_ProjectFinanceModality__c,DMT_ISF__c,
                            /* Child Opportunity Custom Association */
                            (
                            SELECT Id, g_customer_id__c
                            FROM Custom_Associations__r
                            LIMIT 1
                            ),
                            /* Child Opportunity Client */
                            (
                                // Changes been made for CIBGLOBALD-4969 - Load institution type for the existing Opportunity Client selection.
                                SELECT Id, DMT_Institution_Type__c, Counterpart__c,DMT_External_Rating_SP__c,DMT_External_Rating_Moodys__c,DMT_Sector_Head__c,DMT_External_Rating_Fitch__c,DMT_CAMN__c,DMT_Show_PAWIF_Feature__c,DMT_Leveraged_Lending__c,DMT_Industry__c,DMT_Sector__c, DMT_Subsector__c, DMT_Activity__c, Alpha_Code_Client__c, AVC_Check__c, Group_Sales_Check__c, European_Bank_Check__c, g_upd_lmscl_internal_ratg_type__c, External_Rating__c, SCRA__c, Group_Sales__c, DMT_Scoring__c,DMT_Pure_Player__c, DMT_Currency__c, DMT_Client_Net_Incomes__c, DMT_Client_RWA__c,
                                        Past2_FY_Total_X_Sell_amount__c, Past2_FY_Child_X_Sell_amount__c,
                                        Past_FY_Total_X_Sell_amount__c, Past_FY_Child_X_Sell_amount__c,
                                        Current_FY_Total_X_Sell_amount__c, Current_FY_Child_X_Sell_amount__c,
                                        Next_FY_Total_X_Sell_amount__c, Next_FY_Child_X_Sell_amount__c, DMT_Xsell_Cost_to_Income__c, DMT_Guarantor_Name_Fiscal_ID__c, DMT_Sustainable_Deal__c, DMT_Subsidiary_Type__c
                                                                FROM DMT_MDE_Opportunities_Clients__r
                            ),
                            // Child Opportunity DMT_X_Sell__c
                            (
                                SELECT Id, OwnerId, Name, CurrencyIsoCode, g_year__c, g_notional_amount__c, DMT_Currency__c, Opportunity__c, Year__c
                                FROM X_sell__r
                            ),
                            // Child Opportunity Line Items
                            (
                                SELECT Id,Name,gf_maturity_date__c,DMT_TXT_ProductNameOLI__c,DMT_Associated_Line_Product__c,ProductCode,gf_accrual_fees_bp__c,DMT_NewMoney_BBVA__c,DMT_OldMoney_BBVA__c,DMT_balloon_amortization_indicator__c,DMT_bullet_amortization_indicator__c,DMT_Expected_Drawn__c,DMT_PricingGrid_OR_StepUps__c, syndicated_loan_drawn_amount__c, DMT_Extension_Duration_Fees__c, DMT_Risk_Type__c,DMT_TXT_Comentarios__c,loan_purpose_desc__c, Product2Id,gf_entity_id__c,gf_financing_type__c,gf_funding_cost_db__c,gf_green_bonus__c,gf_social_bond__c,gf_funding_cost_fb__c,
                                CurrencyIsoCode,g_product_id__c,gf_country_risk__c,gf_country_rating__c,gf_crr2_essential_public_services__c,Funding_Curve__c,Life_Funding_Type__c,gf_amortization_type__c,gf_payment_frequency__c,
                                gf_intermediate_date__c,g_branch_id__c,gf_initial_date__c,g_currency_id__c, DMT_Associated_Line_Product__r.gf_group_priority_line_id__c, gf_group_priority_opportunity_id__c, DMT_Deal_Amount_Tenors__c,
                                // Changes been made for CIBGLOBALD-5020 - Fetch individual disposal approval from the associated line product.
                                DMT_Associated_Line_Product__r.DMT_Individual_Disposal_Approval__c,
                                DMT_sustainable_deal_assessment__c,DMT_PER_Sustainability_Percentage__c,DMT_Sustainable_Deal_Subtype__c,DMT_Sustainability_bonus_eligible__c,DMT_sustainable_deal_value__c, DMT_RateType__c ,DMT_Sustainability_deal_value_criteria__c,DMT_Deal_amount__c, DMT_Liquidity_Fee__c, entity_role_type__c, DMT_Sub_Limit__c,DMT_Line_LC_LNC__c,DMT_Line_Oneoffdeal__c,
                                bbva_prtcp_tranche_amount__c, g_line_commitment_level_type__c, DMT_ConstructionCompletionDate__c, DMT_Currency_Disposal__c,
                                // Child Opportunity Mitigants
                                (
                                    SELECT id,AVC__c,AVC_Check__c,Internal_Rating__c,DMT_Country_Guarantor__c,European_Bank_Check__c,CurrencyIsoCode, DMT_Currency__c, european_Bank__c,DMT_Opportunity_Product__c,Mitigant__c,mitigant_type__c,counterpart__c,
                                    rating_long_Scale__c,External_Rating__c,SCRA__c,Liquidation_Period__c,End_Date__c,Commercial_Percentage__c,Political_Percentage__c,Garantor_European_ECA__c, DMT_Scoring__c,
                                    DMT_Guarantor_Account__c, DMT_Guarantor_Account__r.g_customer_id__c
                                    FROM Opportunity_Mitigants__r
                                ),
                                // Child Opportunity Tenors
                                (
                                    SELECT Id,DMT_Opportunity_Product__c,gf_tenor_date__c,gj_nominal_amount_db__c,gf_nominal_amount_fb__c,gf_spread_db__c,gf_spread_fb__c,gf_accrual_fees_bp__c,gf_non_accrual_fees_bp__c,DMT_Manual_RW__c, DMT_Slotting__c, DMT_LossGivenDefault__c
                                    FROM Opportunity_Tenors__r
                                ),
                                // Child Underlyings
                                (
                                    SELECT Id, Name, CreatedDate, DMT_Amortization_Type__c, DMT_Opportunity_Product__c, DMT_Currency__c, DMT_Drawn_Reference_Amount__c, DMT_Drawn_Speed__c, DMT_Interest_Payment_Frequency__c, DMT_Max_Amount__c, DMT_Max_Term__c, DMT_Other_restrictions__c, DMT_Term__c, DMT_Underlying_Type__c, DMT_Undrawn_Reference_Amount__c, DMT_Undrawn_Spread__c, DMT_Upfront_Fees_amount__c, DMT_Upfront_Fees__c
                                    FROM Underlyings__r
                                )
                            FROM OpportunityLineItems
                            )
                        FROM Opportunities WHERE Id = :oppRecordId LIMIT 1
                    )
                FROM Account
                WHERE Id IN (SELECT AccountId FROM Opportunity WHERE Id = :oppRecordId)
                WITH USER_MODE LIMIT 1];
    }

    public static List<Custom_Association_Client__c> getLineClients(List<String> customAIds) {
        return [SELECT  Id, IsDeleted, Name, CurrencyIsoCode, CreatedDate, CreatedById, LastModifiedDate, LastModifiedById, SystemModstamp, Custom_Association__c,
        g_entific_id__c, Alpha_Code_Client__c, g_customer_id__c,
        DMT_Amount__c, DMT_Term__c, gf_cutoff_date__c, DMT_ClientContracts__c, DMT_ClientRating__c, DMT_Client_Rating_Date__c, DMT_ClientStarCode__c
        FROM Custom_Association_Client__c
        WHERE Custom_Association__c IN :customAIds WITH USER_MODE];
    }
    public static List<DMT_Line__c> getCurrentLinesByClient(Date startDateLine, String recordId, String parentId) { // check if we can exclude the current line
        return [SELECT Name, Line_Id__c, DMT_Client_Entific__c, Booking_Geography__c, OwnerId, DMT_Status_Completed__c, Start_Date__c, End_Date__c, CurrencyIsoCode, Line_Details__c, Client__c, Client_Code__c, Client__r.Name, Client_Type__c,
        Client__r.DES_Tax_Identification_Number__c, Custom_Association__c, Custom_Association__r.Name, Client__r.Group_Code_EGS__c, Client__r.DES_Main_Parent__r.Name
        FROM DMT_Line__c
        WHERE Status__c = 'Closed' AND Closed__c = 'Won' AND End_Date__c > = :startDateLine AND Id != :recordId AND Line_Id__c != :parentId AND Product__c = 'Treasury Line' WITH USER_MODE];
    //    WHERE DMT_Status_Completed__c = : 'Closed Won' AND End_Date__c > = :startDateLine AND Id != :recordId WITH USER_MODE];
    }
    public static List<DMT_Line_Product_Item__c> getProductLineItems(String recordId){
        if (String.isBlank(recordId) || !(recordId instanceof Id)) { // CIBGLOBALD-4613
            return new List<DMT_Line_Product_Item__c>(); // CIBGLOBALD-4613
        } // CIBGLOBALD-4613
        return getProductLineItemsByLines(new Set<Id>{ (Id) recordId }).get((Id) recordId); // CIBGLOBALD-4613
    }

    // CIBGLOBALD-4613 - Enhancement to existing process: transaction cache of DMT_Line_Product_Item__c by line, read by DMT_LineFeatureGenCons_Calc.checkValidations and validationRenovation in the same passport payload
    private static Map<Id, List<DMT_Line_Product_Item__c>> productLineItemsByLine = new Map<Id, List<DMT_Line_Product_Item__c>>();

    // CIBGLOBALD-4613 - Enhancement to existing process: product items of several lines (e.g. line and parent line) loaded in one query, at most 200 per line as before
    public static Map<Id, List<DMT_Line_Product_Item__c>> getProductLineItemsByLines(Set<Id> lineIds) {
        Integer maxItemsPerLine = 200;
        Set<Id> linesToQuery = new Set<Id>();
        for (Id lineId : lineIds) {
            if (lineId != null && !productLineItemsByLine.containsKey(lineId)) {
                linesToQuery.add(lineId);
                productLineItemsByLine.put(lineId, new List<DMT_Line_Product_Item__c>());
            }
        }
        if (!linesToQuery.isEmpty()) {
            Integer queryLimit = maxItemsPerLine * linesToQuery.size();
            for (DMT_Line_Product_Item__c item : [SELECT CurrencyIsoCode,Max_Tenor_WC__c ,Max_Tenor_WOC__c,Product__c,  Id, Name, Product__r.ProductCode,
                    Product__r.DMT_Product_family__c,Line__c,Product__r.DMT_Product_Subfamily__c,Product__r.DMT_Product_category__c,Product__r.DMT_Product_Subcategory__c,
                    Product__r.DMT_Global_Product_Id__c, Product__r.Name, Product_Code_Value__c,
                    DMT_DerivativeRestriction__c,DMT_FDRestriction__c,DMT_DVPRestriction__c,DMT_RestrictionActive__c, Line__r.Booking_Geography__c FROM DMT_Line_Product_Item__c WHERE Line__c IN :linesToQuery WITH USER_MODE LIMIT :queryLimit]) {
                List<DMT_Line_Product_Item__c> lineItems = productLineItemsByLine.get(item.Line__c);
                if (lineItems.size() < maxItemsPerLine) {
                    lineItems.add(item);
                }
            }
        }

        Map<Id, List<DMT_Line_Product_Item__c>> result = new Map<Id, List<DMT_Line_Product_Item__c>>();
        for (Id lineId : lineIds) {
            result.put(lineId, lineId == null ? new List<DMT_Line_Product_Item__c>() : new List<DMT_Line_Product_Item__c>(productLineItemsByLine.get(lineId)));
        }
        return result;
    }

    public static Id getRecordTypeId(String name,String sobjectType) {
        return [SELECT Id, Name, DeveloperName, SobjectType FROM RecordType WHERE SobjectType =: sobjectType AND Name =: name WITH USER_MODE].Id;
    }

    public static Id getAppproverId(String approverId) {
        if (String.isBlank(approverId)) {
            return null;
        }

        List<DMT_Approver__c> approvers = [
            SELECT DMT_Group__c
            FROM DMT_Approver__c
            WHERE DMT_External_Id__c = :approverId
            WITH USER_MODE
            LIMIT 1
        ];
        if (approvers.isEmpty() || String.isBlank(approvers[0].DMT_Group__c)) {
            return null;
        }

        List<Group> queues = [
            SELECT Id
            FROM Group
            WHERE Type = 'Queue' AND DeveloperName = :approvers[0].DMT_Group__c
            LIMIT 1
        ];
        return queues.isEmpty() ? null : queues[0].Id;
    }
    public static DMT_Approver__c getApprover(String approverId) {
        List<DMT_Approver__c> approvers = [SELECT Id,DMT_ApproverType__r.name FROM DMT_Approver__c WHERE DMT_External_Id__c =: approverId WITH USER_MODE LIMIT 1];
        if(approvers.isEmpty()){
            System.debug(System.LoggingLevel.ERROR, 'No approver found for approverId: ' + approverId + '. DMT_Passport_Selector.getApprover() returning null.');
            return null;
        }
        return approvers[0];
    }

    public static List<DMT_Task_Type__c> getTaskType(String taskId) {
        List<DMT_Task_Type__c> taskTypes = [SELECT Id,Name, DMT_ApprovalEdit__c FROM DMT_Task_Type__c WHERE DMT_External_Id__c =: taskId WITH USER_MODE LIMIT 1];
        if(taskTypes.isEmpty()){
            System.debug(System.LoggingLevel.ERROR, 'No task type found for taskId: ' + taskId + '. DMT_Passport_Selector.getTaskType() returning an empty list.');
        }
        return taskTypes;
    }

    public static List<DMT_Line__c> getLineByExternalId(String externalId) {
        List<DMT_Line__c> lines = [SELECT Name, Line_Id__c, DMT_Client_Entific__c, Booking_Geography__c, OwnerId, DMT_Status_Completed__c, Start_Date__c, End_Date__c, CurrencyIsoCode, Line_Details__c, Client__c, Client_Code__c, Client__r.Name, Client_Type__c,
                    Client__r.DES_Tax_Identification_Number__c, Custom_Association__c, Custom_Association__r.Name, Client__r.Group_Code_EGS__c, Client__r.DES_Main_Parent__r.Name, DvP_Amount__c, FD_Amount__c, DMT_Total_Amount__c, DMT_Parent_Line__c, (SELECT Id, DMT_Amount__c, DMT_Risk_Type__c, DMT_Product__c FROM Risk_Line_Terms__r)
        FROM DMT_Line__c
        WHERE Line_Id__c = :externalId WITH USER_MODE LIMIT 1];

        return lines;
    }

    public static Passport__c getPassport(String lineId) {
        return [SELECT Id,DMT_Passport_Save__c,DMT_Is_Obsoleted_Passport_Save__c, DMT_Line__r.Line_Id__c, DMT_Line__r.Status__c,DMT_Line__r.DMT_Additional_Restrictions__c, DMT_Line__c, DMT_Line__r.OwnerId, DMT_Line__r.Client_Type__c, DMT_Line__r.Client__c, DMT_Line__r.Client_Code__c, DMT_Line__r.RecordType.DeveloperName FROM Passport__c WHERE DMT_Line__c =: lineId WITH USER_MODE LIMIT 1];
    }

    public static List<Task> getTask(String lineId) {
        List<Case> cases = [SELECT Id, DMT_Line__c FROM Case WHERE DMT_Line__c =: lineId WITH USER_MODE];
        return [SELECT Id FROM Task WHERE WhatId = :cases WITH USER_MODE];
    }
    public static List<Task> getTaskbyOpp(String opportunityId) {
        List<Case> cases = [SELECT Id, opportunity_id__c  FROM Case WHERE opportunity_id__c =: opportunityId WITH USER_MODE];
        return [SELECT Id FROM Task WHERE WhatId = :cases WITH USER_MODE];
    }

    public static List<Case> getCaseByLineFeature(Id lineId, String featureId) {
        return [SELECT Id, DMT_Line__c, opportunity_id__c, DMT_Feature_Id__c FROM Case WHERE (DMT_Line__c = :lineId OR opportunity_id__c = :lineId) AND DMT_Feature_Id__c = :featureId WITH USER_MODE];
    }

    public static List<DMT_Selected_Features__c> getSelectedFeatures(Id lineId) {
        return [
            SELECT Id, Line__c, Feature__c, Feature__r.gf_code_value_id__c
            FROM DMT_Selected_Features__c
            WHERE Line__c = :lineId
            WITH USER_MODE
        ];
    }

    public static List<DMT_Selected_Features__c> getSelectedFeaturesOPP(Id recordId) {
        return [
            SELECT Id, Opportunity__c, Feature__c, Feature__r.gf_code_value_id__c
            FROM DMT_Selected_Features__c
            WHERE Opportunity__c = :recordId
            WITH USER_MODE
        ];
    }

    public static List<Task> getApprovalEditTasks(String lineId) {
        List<Case> cases = [SELECT Id, DMT_Line__c, opportunity_id__c FROM Case WHERE DMT_Line__c =: lineId OR opportunity_id__c = :lineId WITH USER_MODE];
        return [SELECT Id, Owner.Name, DMT_Task_Type__r.Name FROM Task WHERE WhatId = :cases AND Status != :DMT_Constants.COMPLETED AND Status != :DMT_Constants.CANCELLED AND Status != :DMT_Constants.FINISHED AND DMT_Task_Type__r.DMT_ApprovalEdit__c = true WITH USER_MODE];
    }

    public static Passport__c passportById(Id recordId) {
        return [SELECT Id,DMT_Passport_Save__c,DMT_Is_Obsoleted_Passport_Save__c,Opportunity__c,Opportunity__r.RecordType.DeveloperName,Opportunity__r.StageName,Opportunity__r.DMT_Opp_Id__c ,Opportunity__r.OwnerId,DMT_Line__r.Line_Id__c, DMT_Line__r.Status__c, DMT_Line__c, DMT_Line__r.DMT_Additional_Restrictions__c, DMT_Line__r.OwnerId, DMT_Line__r.Client_Type__c, DMT_Line__r.Client__c, DMT_Line__r.Client_Code__c, DMT_Line__r.RecordType.DeveloperName FROM Passport__c WHERE Id = :recordId WITH USER_MODE];
    }

    public static Passport__c passportByIdOpportunity(String recordId) {
        Id opportunityId;
        try {
            opportunityId = Id.valueOf(recordId);
        } catch (StringException exceptionCustom ) {
            opportunityId = null;
        }

        if (opportunityId != null) {
            List<Passport__c> passports = [
                SELECT Id, Opportunity__r.dmt_opp_id__c, DMT_Line__c, Opportunity__c,
                       DMT_Is_Obsoleted_Passport_Save__c, DMT_Passport_Save__c,
                       Opportunity__r.StageName, Opportunity__r.OwnerId,
                       Opportunity__r.RecordType.DeveloperName,
                       DMT_Line__r.DMT_Additional_Restrictions__c
                FROM Passport__c
                WHERE Opportunity__c = :opportunityId
                WITH USER_MODE
                ORDER BY LastModifiedDate DESC
                LIMIT 1
            ];
            return passports.isEmpty() ? null : passports[0];
        }

        List<Passport__c> passports = [
            SELECT Id, Opportunity__r.dmt_opp_id__c, DMT_Line__c, Opportunity__c,
                   DMT_Is_Obsoleted_Passport_Save__c, DMT_Passport_Save__c,
                   Opportunity__r.StageName, Opportunity__r.OwnerId,
                   Opportunity__r.RecordType.DeveloperName,
                   DMT_Line__r.DMT_Additional_Restrictions__c
            FROM Passport__c
            WHERE Opportunity__r.dmt_opp_id__c = :recordId
            WITH USER_MODE
            ORDER BY LastModifiedDate DESC
            LIMIT 1
        ];
        return passports.isEmpty() ? null : passports[0];
    }

    public static Boolean hasValidPassportForOpportunity(Id opportunityId) {
        if (opportunityId == null) {
            return false;
        }
        
        List<Passport__c> passports = [
            SELECT Id, DMT_Passport_Save__c
            FROM Passport__c
            WHERE Opportunity__c = :opportunityId
            WITH USER_MODE
        ];
        for (Passport__c passport : passports) {
            if (String.isNotBlank(passport.DMT_Passport_Save__c)) {
                return true;
            }
        }
        return false;
    }

    public static List<Account> getLocalclient (List<String> localclientId) {
        return [SELECT Id, g_customer_id__c FROM Account WHERE g_customer_id__c IN :localclientId WITH USER_MODE];
    }

    public static List<DMT_TeamMember__c> getTeamMember (String recordId) {
        return [SELECT Id, AccessLevel__c FROM DMT_TeamMember__c WHERE Line__c = :recordId AND User__c = :UserInfo.getUserId() WITH USER_MODE];
    }

   /* public static List<DMT_TeamMember__c> getTeamMemberBulk (Set<Id> recordsId) {
        return [SELECT Id, AccessLevel__c FROM DMT_TeamMember__c WHERE Line__c IN :recordsId AND User__c = :UserInfo.getUserId() WITH USER_MODE];
    }*/

    public static List<DMT_TeamMember__c> getTeamMemberOpportunity (String recordId) {
        return [SELECT Id, AccessLevel__c FROM DMT_TeamMember__c WHERE Opportunity__c = :recordId AND User__c = :UserInfo.getUserId() WITH USER_MODE];
    }

    public static List<DMT_Taxonomy_Values__c > getTaxonomyValues(String catalog) {
        return [SELECT Id, DMT_Key__c, DMT_Catalog__c, DMT_Name_EN__c, DMT_Name__c, DMT_Value__c FROM DMT_Taxonomy_Values__c WHERE DMT_Catalog__c  = :catalog WITH USER_MODE];
    }

    public static List<DMT_Fuature_Rule__c> getFeatureRulesDMTO () {
        return [SELECT Id, DMT_Validate_Type__c, dmt_message__c, DMT_Field__c FROM DMT_Fuature_Rule__c WHERE DMT_Validate_Type__c = 'DMTO' WITH USER_MODE];
    }
    public static DMT_Opportunity_Client__c getOpportunityClient(String recordId){
        return [SELECT Id, Counterpart__c, AVC_Check__c,Group_Sales_Check__c, European_Bank_Check__c, g_upd_lmscl_internal_ratg_type__c, External_Rating__c, SCRA__c, Group_Sales__c, DMT_Xsell_Cost_to_Income__c
            FROM DMT_Opportunity_Client__c
            WHERE DMT_MDE_Opportunity__c = :recordId WITH USER_MODE];
    }

    public static List<OpportunityLineItem> getOpportunityLineItems(String recordId){
        return [SELECT Id,gf_maturity_date__c,ProductCode,DMT_Risk_Type__c,Product2Id,gf_entity_id__c,gf_financing_type__c,gf_funding_cost_db__c,gf_green_bonus__c,gf_social_bond__c,gf_funding_cost_fb__c,CurrencyIsoCode,g_product_id__c,gf_country_risk__c,gf_country_rating__c,gf_crr2_essential_public_services__c,Funding_Curve__c,Life_Funding_Type__c,gf_amortization_type__c,gf_payment_frequency__c,gf_intermediate_date__c,g_branch_id__c,gf_initial_date__c,g_currency_id__c, DMT_Deal_amount__c, DMT_Liquidity_Fee__c, g_line_commitment_level_type__c, DMT_Currency_Disposal__c
        FROM OpportunityLineItem
        WHERE OpportunityId  = :recordId WITH USER_MODE];
    }

    /* public static List<DMT_Opportunity_Mitigant__c > getMitigantsOpportunity(List<Id> oppLineitemsIds) {
        return [SELECT id,AVC__c,AVC_Check__c,European_Bank_Check__c,CurrencyIsoCode,european_Bank__c,DMT_Opportunity_Product__c,Mitigant__c,mitigant_type__c,counterpart__c,rating_long_Scale__c,External_Rating__c,SCRA__c,Liquidation_Period__c,End_Date__c,DMT_Currency__c,Commercial_Percentage__c,Political_Percentage__c,Garantor_European_ECA__c
            FROM DMT_Opportunity_Mitigant__c
            WHERE DMT_Opportunity_Product__c IN :oppLineitemsIds WITH USER_MODE];
    } */

    /**
    * @description  This method get the amortization payments by opportunity line items id set
    * @author BBVA DMT | 07-10-2025
    * @param oppLineitemsIds
    * @return List<DMT_Opportunity_Tenor__c>
    **/
    public static List<DMT_Opportunity_Tenor__c> getAmortizationPayments(Set<Id> oppLineitemsIds) {
        return [SELECT Id,DMT_Opportunity_Product__c,gf_tenor_date__c,gj_nominal_amount_db__c,gf_nominal_amount_fb__c,gf_spread_db__c,gf_spread_fb__c,gf_accrual_fees_bp__c,gf_non_accrual_fees_bp__c
        FROM DMT_Opportunity_Tenor__c
        WHERE DMT_Opportunity_Product__c  IN :oppLineitemsIds WITH USER_MODE];
    }

    public static List<GroupMember> getUserGroupMembers(){
        return [SELECT  Group.Name from GroupMember  where UserOrGroupId = :UserInfo.getUserId() WITH USER_MODE];
    }

    public static Passport__c passportByOppExtId(String extId) {
        return [SELECT Id, DMT_Is_Obsoleted_Passport_Save__c FROM Passport__c WHERE Opportunity__r.DMT_Opp_Id__c  = :extId WITH USER_MODE LIMIT 1];
    }

    public static List<DMT_Taxonomy_Values__c> getTaxonomyValuesByValueAndCatalog(String value, String catalog){
        return [SELECT DMT_Key__c, DMT_Value__c, gf_catalog_atrb_val1_name_c__c, DMT_Name_EN__c from DMT_Taxonomy_Values__c WHERE DMT_Value__c LIKE :value AND DMT_Catalog__c =: catalog AND DMT_Active__c = :true WITH USER_MODE];
    }

    // CIBGLOBALD-4630 - Same query as above with the access level chosen by the caller, for reference
    // data reads that must not fail on field-level security (callers pass AccessLevel.SYSTEM_MODE).
    public static List<DMT_Taxonomy_Values__c> getTaxonomyValuesByValueAndCatalog(String value, String catalog, System.AccessLevel accessLevel){
        return Database.queryWithBinds(
            'SELECT DMT_Key__c, DMT_Value__c, gf_catalog_atrb_val1_name_c__c, DMT_Name_EN__c ' +
            'FROM DMT_Taxonomy_Values__c ' +
            'WHERE DMT_Value__c LIKE :value AND DMT_Catalog__c = :catalog AND DMT_Active__c = true',
            new Map<String, Object>{ 'value' => value, 'catalog' => catalog },
            accessLevel
        );
    }

    public static List<DMT_Taxonomy_Values__c> getTaxonomyValuesByCatalogsAndNames(List<String> catalogsList, List<String> namesList_en){
        return [SELECT Name, DMT_Value__c, DMT_Name_EN__c, DMT_Catalog__c FROM DMT_Taxonomy_Values__c
            WHERE DMT_Catalog__c IN :catalogsList AND DMT_Name_EN__c IN :namesList_en
            WITH USER_MODE
            ORDER BY DMT_Catalog__c, DMT_Name_EN__c];
    }

    public static List<DMT_Taxonomy_Relationship__c> getCountryRiskRelationships(Set<String> countryRiskValues) {
        if (countryRiskValues == null || countryRiskValues.isEmpty()) {
            return new List<DMT_Taxonomy_Relationship__c>();
        }

        return [
            SELECT Id, DMT_Id_Catalog__c, DMT_Id_Catalog_Initial__c, DMT_Value_Catalog_Initial__c,
                DMT_Id_Catalog_Final__c, DMT_Value_Catalog_Final__c
            FROM DMT_Taxonomy_Relationship__c
            WHERE DMT_Id_Catalog__c = 'I194'
                AND DMT_Value_Catalog_Initial__c IN :countryRiskValues
            WITH USER_MODE
        ];
    }

    public static List<DMT_Taxonomy_Values__c> getTaxonomyValuesByCatalogAndValues(String catalog, Set<String> values) {
        if (String.isBlank(catalog) || values == null || values.isEmpty()) {
            return new List<DMT_Taxonomy_Values__c>();
        }

        return [
            SELECT Id, DMT_Name_EN__c, DMT_Value__c
            FROM DMT_Taxonomy_Values__c
            WHERE DMT_Catalog__c = :catalog
                AND DMT_Value__c IN :values
            WITH USER_MODE
        ];
    }

    public static Map<Id, DMT_Taxonomy_Values__c> getTaxonomyByIds(List<Id> taxoIds) {
        Map<Id, DMT_Taxonomy_Values__c> taxMap = new Map<Id, DMT_Taxonomy_Values__c>([SELECT Id,gf_catalog_atrb_val3_name__c, gf_catalog_atrb_val4_name__c, gf_catalog_atrb_val5_name__c FROM DMT_Taxonomy_Values__c]);
        return taxMap;
    }

    public static Custom_Association__c getCustomAssoById(String caId) {
        return [SELECT Id, gf_customer_group_id__c FROM Custom_Association__c WHERE gf_customer_group_id__c  = :caId WITH USER_MODE LIMIT 1];
    }

    public static List<DMT_Consolidated_Line__c> getConsolidatedById(String lineId) {
        return [SELECT Id, gf_group_line_id__c,g_line_status_type__c FROM DMT_Consolidated_Line__c WHERE gf_group_line_id__c  = :lineId FOR UPDATE];
    }
    public static List<DMT_Approver__c> getApprovers(List<String> featuresApproverIds){
        return [SELECT Id, Name, DMT_ApproverType__r.Name, DMT_External_Id__c FROM DMT_Approver__c WHERE DMT_ApproverType__r.Name IN ('Risk', 'Business') AND DMT_External_Id__c IN :featuresApproverIds];
    }

    public static List<DMT_Risk_Line_Term__c> getSingularRisk(Id lineId){
        return [SELECT DMT_Singular__c, DMT_Line__c, DMT_Max_Date__c, DMT_Singular_FD__c, DMT_Singular_DvP__c, DMT_Risk_Type__c
                             FROM DMT_Risk_Line_Term__c
                             WHERE DMT_Line__c = : lineId AND  DMT_Singular__c = true
                             WITH USER_MODE];
    }

    public static List<Custom_Association_Client__c> getCustomAssociationClientLine(Id lineId){
        return [SELECT Id, IsDeleted, Name, CurrencyIsoCode, CreatedDate, Custom_Association__r.DMT_Line__c, CreatedById, LastModifiedDate, LastModifiedById, SystemModstamp, Custom_Association__c, Alpha_Code_Client__c, DMT_Amount__c, DMT_Term__c, g_customer_id__c, g_entific_id__c, gf_customer_group_id__c, gf_cutoff_date__c, DMT_DVPAmount__c, DMT_FDAmount__c, DMT_ClientContracts__c, DMT_ClientRating__c, DMT_ClientStarCode__c, DMT_Client_Rating_Date__c, gf_origin_application_type__c
        FROM Custom_Association_Client__c
        WHERE Custom_Association__r.DMT_Line__c =: lineId WITH USER_MODE];
    }

    public static List<Custom_Association_Client__c> getCustomAssociationByList( Set<Id> LineIds){
        return [SELECT Id, IsDeleted, Name, CurrencyIsoCode, Custom_Association__r.DMT_Line__c, CreatedDate, CreatedById, LastModifiedDate, LastModifiedById, SystemModstamp, Alpha_Code_Client__c, DMT_Amount__c, DMT_Term__c, g_customer_id__c, g_entific_id__c, gf_customer_group_id__c, gf_cutoff_date__c, DMT_DVPAmount__c, DMT_FDAmount__c, DMT_ClientContracts__c, DMT_ClientRating__c, DMT_ClientStarCode__c, DMT_Client_Rating_Date__c, gf_origin_application_type__c
        FROM Custom_Association_Client__c
        WHERE Custom_Association__r.DMT_Line__c IN: LineIds WITH USER_MODE];
    }

    public static List<DMT_Line__c> getLinesByCustomerId( List<String> customersList){
        return [SELECT Id from DMT_Line__c
        WHERE (Client__r.g_customer_id__c IN: customersList OR Client__c IN: customersList)
        AND Product__c = 'Treasury Line'];
    }

    public static List<DMT_Line__c> getLinesByIdList( Set<Id> LineIds){
        return [SELECT Id, Name,Waiver__c, Product__c, DMT_DerivativesAmount__c, Line_Id__c, DMT_Client_Entific__c, Booking_Geography__c, OwnerId, DMT_Status_Completed__c, Start_Date__c, End_Date__c, CurrencyIsoCode, Line_Details__c, Client__c, Client_Code__c, Client__r.Name, Client_Type__c,
                    Client__r.DES_Tax_Identification_Number__c, Custom_Association__c, Custom_Association__r.Name, Client__r.Group_Code_EGS__c, Client__r.DES_Main_Parent__r.Name, DvP_Amount__c, FD_Amount__c, DMT_Total_Amount__c, Client__r.DES_Activity__c,
                    Repos_Limit_6M__c,Client__r.g_customer_id__c, Repos_Limit__c, DMT_ClientStarCode__c, DMT_Client_Rating_Date__c, DMT_ClientRating__c, DMT_ClientContracts__c, DMT_Parent_Line__r.Line_Id__c, DMT_Parent_Line__r.CurrencyIsoCode, DMT_Parent_Line__r.DvP_Amount__c,
                    DMT_Parent_Line__r.FD_Amount__c, DMT_Parent_Line__r.DMT_DerivativesAmount__c, DMT_Parent_Line__r.End_Date__c, DMT_Parent_Line__r.Start_Date__c , DMT_ApproverGlobalBanker__r.DMT_External_Id__c, DMT_Booking_Unit_Risk_Analyst__r.DMT_External_Id__c, DMT_Approver__r.DMT_External_Id__c,
                    DMT_ApproverGlobalBanker__r.DMT_Approver_Code__c, DMT_Booking_Unit_Risk_Analyst__r.DMT_Approver_Code__c, DMT_Approver__r.DMT_Approver_Code__c,
                    RecordType.DeveloperName, DMT_LastLevelId__c, Amount__c, Status__c, Closed__c, DMT_line_template_type__c, DMT_Parent_Line__c, DMT_Parent_Code_Form__c
        FROM DMT_Line__c
        WHERE Id IN: LineIds
        WITH USER_MODE];
    }

    public static Account getAccountFromCustomerId(String customerId) {
    if (String.isBlank(customerId)) {
        return null;
    }
        // Search Account directly by g_customer_id__c.
    List<Account> accList = [
        SELECT Id, DES_Group_Code__c, DES_Rating_Int__c, DES_Client_Type__c, Name, DES_Segment__c
        FROM Account
            WHERE g_customer_id__c = :customerId
            WITH USER_MODE
        LIMIT 1
    ];
    return accList.isEmpty() ? null : accList[0];
}

    public static List<Case> getActiveProposalCasesByOpportunityAndFeatureIds(Id opportunityId, Set<String> featureIds) {
        if (opportunityId == null || featureIds == null || featureIds.isEmpty()) {
            return new List<Case>();
        }

        return [SELECT Id, Status, DMT_Feature_Id__c, DMT_Passport_Sanction__c, opportunity_id__c FROM Case WHERE opportunity_id__c = :opportunityId AND DMT_Feature_Id__c IN :featureIds AND DMT_Passport_Sanction__c = 'passport' AND Status != 'Finished' WITH USER_MODE];
    }

    public static List<Task> getActiveTasksByCaseIds(Set<Id> caseIds) {
        if (caseIds == null || caseIds.isEmpty()) {
            return new List<Task>();
        }

        return [SELECT Id, WhatId, Status FROM Task WHERE WhatId IN :caseIds AND Status != 'Finished' AND Status != 'Cancelled' WITH USER_MODE];
    }

    public static Custom_Association_Opportunity__c getMainHolderAssociation(Id oppId) {
        List<Custom_Association_Opportunity__c> assocs = [
            SELECT g_customer_id__c, Opportunity__r.AccountId
            FROM Custom_Association_Opportunity__c
            WHERE Opportunity__c = :oppId
            WITH USER_MODE
            LIMIT 1
        ];
        return assocs.isEmpty() ? null : assocs[0];
    }

    public static Id getOpportunityAccountId(Id oppId) {
        List<Opportunity> opps = [
            SELECT AccountId
            FROM Opportunity
            WHERE Id = :oppId
            WITH USER_MODE
            LIMIT 1
        ];
        return opps.isEmpty() ? null : opps[0].AccountId;
    }

    public static Account getAccountById(Id accountId) {
        if (accountId == null) return null;
        List<Account> accs = [
            SELECT Id, DES_Client_Type__c
            FROM Account
            WHERE Id = :accountId
            WITH USER_MODE
            LIMIT 1
        ];
        return accs.isEmpty() ? null : accs[0];
    }

    public static List<DMT_Opportunity_Business_Plan__c> getGlobalBusinessPlansByOpportunity(Id opportunityId) {
        return [
            SELECT DMT_Year__c, Current_FY_Total_X_Sell_amount__c, DMT_Currency__c
            FROM DMT_Opportunity_Business_Plan__c
            WHERE DMT_Opportunity__c = :opportunityId
            AND DMT_Booking_Geography__c = 'GLOBAL'
            AND Current_FY_Total_X_Sell_amount__c != null
            WITH USER_MODE
        ];
    }

    public static List<DMT_Taxonomy_Values__c> getUnderlyingTaxonomyByNames(Set<String> names, String catalog) {
        if (names == null || names.isEmpty() || catalog == null) {
            return new List<DMT_Taxonomy_Values__c>();
        }
        return [
            SELECT DMT_Name_EN__c, gf_catalog_atrb_val1_name_c__c
            FROM DMT_Taxonomy_Values__c
            WHERE DMT_Catalog__c = :catalog
              AND DMT_Name_EN__c IN :names
            WITH USER_MODE
        ];
    }
}

//Campos no encontrados en Salesforce
//gf_booking_id__c
//gf_greater_one_year_term_ind_type__c
//gf_trade_guaranties_ind_type__c