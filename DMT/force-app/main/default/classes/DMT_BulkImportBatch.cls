/**
 * @description Bulk Import load (LWC dmt_bulk_import, Process). Reworked in CIBGLOBALD-4851: one unit per line with its
 * products; the Lines file creates / updates the line, a loaded products table replaces all Risk Line Terms / Line Product
 * Items of that line; client from Client_Code__c (customer or group code); a line outside Draft whose blocked fields change
 * is saved through Draft and moved back to its status (or to the status of its g_line_status_type__c code) by
 * DMT_BatchSanctionAMIWEB; row errors and progress go to the screen through DMT_BulkImportProgress__e.
 * CIBGLOBALD-5228: loads of hundreds of lines - the load is read in start (asynchronous heap) and not kept in the job
 * state, each chunk reports its own failed rows, the final error list is never cut, and the line by line retry of a chunk
 * stops before the transaction limits. Before the save, a line that breaks a copied org rule (validation rules, text
 * lengths, restricted picklists, term continuity when the save changes its status) is rejected alone, so it does not fail
 * the save of its group.
 */
// without sharing: the import is a system load run by the Bulk Import users (DMT_Line_God); clients
// (Account, Private sharing) and existing lines must be found whether or not the running user can see them.
public without sharing class DMT_BulkImportBatch implements Database.Batchable<Object>, Database.Stateful {

    // Process: one unit per line, built by the LWC (dmt_bulk_import.processImport). Keys:
    //   line       = the Lines file row (Map, Line_Id__c required)
    //   rowNumber  = the row of the line in the Lines file (error list)
    //   updateLine = false when the line has no change (only its products are replaced)
    //   rlt / lpi  = Risk Line Terms / Line Product Items file rows of the line (List of Map); present = every record of
    //                that object on the line is deleted and these rows are inserted; absent = that object is not touched
    public static final String IMPORT_TYPE_PROCESS = 'PROCESS';
    public static final String UNIT_LINE        = 'line';
    public static final String UNIT_ROW_NUMBER  = 'rowNumber';
    public static final String UNIT_UPDATE_LINE = 'updateLine';
    public static final String UNIT_RLT         = 'rlt';
    public static final String UNIT_LPI         = 'lpi';
    // stayDraft = true when the LWC found that the move after the load would be rejected by the org
    // rules (dmt_bulk_import._stayDraftReasons): the line is saved as planned but not moved; Update Line Status retries it
    public static final String UNIT_STAY_DRAFT  = 'stayDraft';
    // rltDelete / lpiDelete = Ids of single Salesforce records of the line the user removed on the screen
    // (that table not loaded): only those are deleted, and only when they belong to the line
    public static final String UNIT_RLT_DELETE  = 'rltDelete';
    public static final String UNIT_LPI_DELETE  = 'lpiDelete';
    // lines per batch chunk (each with its products): the chunk runs delete + insert + update once
    public static final Integer UNITS_PER_CHUNK = 10;

    // CIBGLOBALD-5228 - length of DMT_BulkImportProgress__e.Errors_JSON__c: the error list is cut to whole entries
    // that fit (errorsJsonThatFits). The 500 entries cap is removed: every failed row is reported.
    @TestVisible private static final Integer ERRORS_JSON_MAX = 131072;
    // CIBGLOBALD-5228 - years of the dates a Salesforce Date field stores (parseDateValue)
    private static final Integer DATE_MIN_YEAR = 1700;
    private static final Integer DATE_MAX_YEAR = 4000;
    // CIBGLOBALD-5228 - message of a line not tried in the line by line retry of its chunk (saveWorks)
    @TestVisible private static final String NOT_TRIED_MESSAGE = 'Not tried: the other lines of its group used up the '
        + 'Salesforce limits of the transaction while being saved one by one. Load this line again with Start Over.';
    // CIBGLOBALD-5228 - record type whose lines may have an amount without DMT_LastLevelId__c (validation rule
    // DMT_Line__c.LastLevelIdBlankWhenAmountFilled)
    private static final String RECORD_TYPE_TREASURY = 'TreasurySettlement';
    // CIBGLOBALD-5228 - geographies whose Singular terms are not checked for continuity (DMT_Line_Helper.validateRiskLineTermContinuity)
    private static final Set<String> SINGULAR_UNCHECKED_GEOGRAPHIES = new Set<String>{ 'CO', 'PE' };
    // CIBGLOBALD-5228 - active values of the restricted picklists of the file columns, by value in upper case (putValue)
    private static final Map<Schema.SObjectField, Map<String, String>> RESTRICTED_VALUES = new Map<Schema.SObjectField, Map<String, String>>();
    // line statuses by g_line_status_type__c code (same map as DMT_BatchSanctionAMIWEB)
    public static final Map<String, String> STATUS_BY_CODE = new Map<String, String>{
        'DR' => 'Draft', 'PR' => 'Proposal', 'AP' => 'Approval', 'RC' => 'Ready to close', 'CL' => 'Closed', 'CW' => 'Closed'
    };
    private static final String STATUS_DRAFT          = 'Draft';
    private static final String STATUS_READY_TO_CLOSE = 'Ready to close';
    private static final String STATUS_CLOSED         = 'Closed';
    // fields the validation rule DMT_Line__c.AvoidEditNotDraft blocks outside Draft: a change to one of
    // them sends a non-Draft line to Draft (status rules approved by Diego, 2026-11-16).
    private static final List<String> BLOCKED_OUTSIDE_DRAFT = new List<String>{
        'Name', 'Booking_Geography__c', 'CurrencyIsoCode', 'Start_Date__c', 'DvP_Amount__c', 'FD_Amount__c', 'Repos_Limit__c',
        'Repos_Limit_6M__c', 'First_Breakclause__c', 'Breakclause_Frequency__c', 'Waiver__c', 'Client__c', 'Amount__c',
        'DMT_LastLevelId__c'
    };
    // fields the validation rule DMT_Line__c.ApprovalProcessDataEdit blocks in Approval, Ready to close and
    // Closed; the rule reads the new status, so a change to one of them also sends the line to Draft (approvalDataLocked)
    private static final List<String> APPROVAL_DATA_FIELDS = new List<String>{
        'DMT_Operation__c', 'DMT_Nominal__c', 'DMT_RAROEC_RORC_Proposal__c', 'DMT_Franchise_L12M__c', 'DMT_Comments__c',
        'DMT_Additional_Restrictions__c', 'DMT_Client_Use__c', 'DMT_ApproverGlobalBanker__c', 'DMT_Booking_Unit_Risk_Analyst__c',
        'DMT_Approver__c'
    };
    private static final Set<String> APPROVAL_DATA_STATUSES = new Set<String>{ 'Approval', 'Ready to close', 'Closed' };
    // child fields a file column can write (columns with other names are ignored, e.g. the line
    // columns of an old Other Products file); the LWC sends 'DMT_Risk_Line_Term__c <field>' columns as <field>.
    // Name: the Name column of a Products file names the term (kept from the previous products import).
    private static final List<String> RLT_FILE_FIELDS = new List<String>{
        'Name', 'DMT_Risk_Type__c', 'DMT_Amount__c', 'DMT_Init_Term__c', 'DMT_End_Term__c', 'DMT_RiskLineTermId__c', 'DMT_LastLevelId__c',
        'g_global_product_family_id__c', 'g_global_product_subfamily_id__c', 'g_global_product_category_id__c',
        'g_gbl_product_subcategory_id__c', 'g_global_product_id__c', 'g_multioperation_ind_type__c',
        'g_expert_criteria_risk_type__c', 'g_amortization_type__c', 'gf_payment_frequency__c', 'gf_group_priority_line_id__c',
        'gf_inscol_months_grace_number__c'
    };
    // term fields that must hold a value of their picklist of days (checkTermDays)
    private static final List<Schema.SObjectField> TERM_DAY_FIELDS = new List<Schema.SObjectField>{
        DMT_Risk_Line_Term__c.DMT_Init_Term__c, DMT_Risk_Line_Term__c.DMT_End_Term__c
    };
    private static final Map<String, Set<String>> TERM_DAY_VALUES = new Map<String, Set<String>>();
    private static final List<String> LPI_FILE_FIELDS = new List<String>{
        'Product_Code_Value__c', 'Max_Tenor_WC__c', 'Max_Tenor_WOC__c', 'DMT_DerivativeRestriction__c', 'DMT_FDRestriction__c',
        'DMT_DVPRestriction__c', 'g_global_product_family_id__c', 'g_global_product_subfamily_id__c',
        'g_global_product_category_id__c', 'g_gbl_product_subcategory_id__c', 'g_global_product_id__c'
    };

    // DMT_Line__c fields a Lines file column can write, typed from the field describe. A column that is
    // in the file is written (a blank cell clears the field); a column that is not in the file leaves the field as it is.
    // Not listed on purpose: Status__c (new lines are created in Draft, existing lines keep theirs), DMT_Origin__c (always
    // BulkImport: the Update Line Status logic in DMT_BatchSanctionAMIWEB only takes BulkImport lines), RecordTypeId
    // (from the record type picked in the LWC), Client__c (resolved from Client_Code__c), OwnerId (from DMT_ID_User__c).
    private static final List<String> LINE_FILE_FIELDS = new List<String>{
        'Name', 'Booking_Geography__c', 'DMT_Client_Entific__c', 'CurrencyIsoCode', 'Start_Date__c', 'End_Date__c',
        'Client_Code__c', 'Golden_Code__c', 'FD_Amount__c', 'DvP_Amount__c', 'Breakclause_Frequency__c',
        'First_Breakclause__c', 'Waiver__c', 'DMT_Mitigant_Agreement_comments__c', 'DMT_Comments__c',
        'DMT_Additional_Restrictions__c', 'DMT_Client_Use__c', 'DMT_LastLevelId__c', 'g_line_status_type__c'
    };
    // columns whose blank cell keeps the value in Salesforce (business request: later loads of the
    // same lines may come without the break clause values).
    private static final Set<String> KEEP_WHEN_BLANK_FIELDS = new Set<String>{ 'First_Breakclause__c', 'Breakclause_Frequency__c' };
    // owner column: TL files use DMT_ID_User__c, the earlier Other Products files 'owner User id_user__c'.
    private static final List<String> OWNER_COLUMNS = new List<String>{ 'DMT_ID_User__c', 'owner User id_user__c' };
    private static final String CLIENT_CODE_COLUMN = 'Client_Code__c';

    private List<Object> rows;
    private String jobId;
    private String importType;
    private String recordTypeName;
    private Integer totalRows;
    private Integer processedCount  = 0;
    private Integer successCount    = 0;
    private Integer errorCount      = 0;
    // Line_Id__c -> status the line moves to after the load (planStatus), sent in finish to
    // DMT_BatchSanctionAMIWEB (Bulk Import load mode)
    private Map<String, String> statusTargets = new Map<String, String>();
    // the targets of the last finished load, read by the tests
    @TestVisible private static Map<String, String> lastStatusTargets;
    // Phase__c of the background jobs that report to the screen (publishEvent)
    public static final String PHASE_STATUS = 'STATUS';
    public static final String EVENT_IN_PROGRESS = 'IN_PROGRESS';
    public static final String EVENT_COMPLETED   = 'COMPLETED';
    public static final String EVENT_FAILED      = 'FAILED';
    // the events published in this transaction, read by the tests
    @TestVisible private static List<DMT_BulkImportProgress__e> publishedEvents = new List<DMT_BulkImportProgress__e>();
    private List<Map<String, Object>> collectedErrors = new List<Map<String, Object>>();
    // CIBGLOBALD-5228 - the failed rows of the chunk being run (its IN_PROGRESS event) and the load as sent by the
    // screen (JSON), read in start
    private List<Map<String, Object>> chunkErrors = new List<Map<String, Object>>();
    private String unitsJson;

    /**
     * @description Process of a Bulk Import load: units = one per line (see UNIT_* keys), recordTypeName
     * = DeveloperName of the DMT_Line__c record type picked in the LWC. Run with UNITS_PER_CHUNK.
     */
    public DMT_BulkImportBatch(List<Map<String, Object>> units, String jobId, String recordTypeName) {
        this.rows = new List<Object>();
        for (Map<String, Object> unit : units) {
            this.rows.add(unit);
        }
        this.jobId           = jobId;
        this.importType      = IMPORT_TYPE_PROCESS;
        this.recordTypeName  = recordTypeName;
        this.totalRows       = units.size();
    }

    /**
     * @description CIBGLOBALD-5228 - Process of a Bulk Import load sent as JSON (DMT_BulkImportController.processImport):
     * the units are read in start, in the asynchronous transaction, so the click on Process does not hold the whole load
     * in its heap twice (text and maps).
     */
    public DMT_BulkImportBatch(String unitsJson, String jobId, String recordTypeName) {
        this.unitsJson       = unitsJson;
        this.jobId           = jobId;
        this.importType      = IMPORT_TYPE_PROCESS;
        this.recordTypeName  = recordTypeName;
    }

    public Iterable<Object> start(Database.BatchableContext bc) {
        // CIBGLOBALD-5228 - the load is read here and dropped from the job state: a stateful batch saves its fields
        // after every transaction, and the platform keeps the returned rows itself
        List<Object> units = rows;
        if (units == null) {
            units = unitsJson == null ? new List<Object>() : (List<Object>) JSON.deserializeUntyped(unitsJson);
        }
        totalRows = units.size();
        rows      = null;
        unitsJson = null;
        publishProgress('IN_PROGRESS');
        return units;
    }

    public void execute(Database.BatchableContext bc, List<Object> scope) {
        chunkErrors = new List<Map<String, Object>>(); // CIBGLOBALD-5228
        List<Map<String, Object>> chunk = new List<Map<String, Object>>();
        for (Object o : scope) {
            chunk.add((Map<String, Object>) o);
        }
        processUnits(chunk);
        processedCount += chunk.size();
        // CIBGLOBALD-5228 - the event of a chunk carries the failed rows of that chunk only
        publishEvent(jobId, importType, EVENT_IN_PROGRESS, totalRows, processedCount, successCount, errorCount, chunkErrors);
    }

    public void finish(Database.BatchableContext bc) {
        publishProgress('COMPLETED');
        // automatic status change (Update Line Status logic), one line per transaction: a status
        // change that restarts approval tasks costs about 76 SOQL (measured in DMT_TCM_DEV, 2026-11-16). A test can run
        // only one batch: the load mode has its own test (DMT_BatchSanctionAMIWEB_Test).
        lastStatusTargets = statusTargets;
        // the screen always gets a STATUS result: COMPLETED at once when no line moves, FAILED when
        // the job cannot start; otherwise DMT_BatchSanctionAMIWEB reports progress and the end with this jobId
        if (statusTargets.isEmpty()) {
            publishEvent(jobId, PHASE_STATUS, EVENT_COMPLETED, 0, 0, 0, 0, null);
            return;
        }
        try {
            if (!Test.isRunningTest()) {
                Database.executeBatch(new DMT_BatchSanctionAMIWEB(statusTargets, jobId), 1);
            }
            publishEvent(jobId, PHASE_STATUS, EVENT_IN_PROGRESS, statusTargets.size(), 0, 0, 0, null);
        } catch (Exception e) {
            publishEvent(jobId, PHASE_STATUS, EVENT_FAILED, statusTargets.size(), 0, 0, statusTargets.size(),
                         new List<Map<String, Object>>{ new Map<String, Object>{ 'message' => e.getMessage() } });
        }
    }

    // ─── Process: lines and their products, per line all or nothing ───

    /**
     * @description Builds every unit of the chunk (line, Risk Line Terms, Line Product Items); a unit
     * that cannot be built is reported and not saved. The rest is saved with one delete (old products of the replaced
     * objects), one insert (new lines, then the products, each pointing to its line by Line_Id__c) and one update
     * (existing lines). If that fails, the chunk is rolled back and saved again line by line.
     */
    private void processUnits(List<Map<String, Object>> chunk) {
        List<Map<String, Object>> fileRows = new List<Map<String, Object>>();
        Set<String> chunkLineIds = new Set<String>();
        for (Map<String, Object> unit : chunk) {
            Map<String, Object> lineRow = lineRow(unit);
            fileRows.add(lineRow);
            fileRows.addAll(childRows(unit, UNIT_RLT));
            String lineId = str(lineRow, 'Line_Id__c');
            if (lineId != null) {
                chunkLineIds.add(lineId);
            }
        }

        Set<String> userExtIds = new Set<String>();
        for (Map<String, Object> row : fileRows) {
            String uid = ownerExtId(row);
            if (uid != null) userExtIds.add(uid);
        }
        Map<String, Id> userIdMap = activeUsersByExtId(userExtIds); // CIBGLOBALD-5228

        // Existing lines: status kept on update, Id for the update
        // query adds g_line_status_type__c, the fields blocked outside Draft (BLOCKED_OUTSIDE_DRAFT) and
        // the fields of the rule ApprovalProcessDataEdit with Closed__c and DMT_Allow_Approval_Edit__c (approvalDataLocked),
        // compared by planStatus
        // CIBGLOBALD-5228 - query adds End_Date__c and the entific of the Booking Unit Risk Analyst (lineRuleError)
        Map<String, String> existingStatusMap = new Map<String, String>();
        Map<String, DMT_Line__c> existingLines = new Map<String, DMT_Line__c>();
        Set<String> ambiguousLineIds = new Set<String>(); // CIBGLOBALD-5228
        for (DMT_Line__c existing : [SELECT Id, Line_Id__c, Status__c, g_line_status_type__c, Name, Booking_Geography__c,
                                            CurrencyIsoCode, Start_Date__c, End_Date__c, DvP_Amount__c, FD_Amount__c, Repos_Limit__c,
                                            Repos_Limit_6M__c, First_Breakclause__c, Breakclause_Frequency__c, Waiver__c,
                                            Client__c, Amount__c, DMT_LastLevelId__c,
                                            Closed__c, DMT_Allow_Approval_Edit__c, DMT_Operation__c, DMT_Nominal__c,
                                            DMT_RAROEC_RORC_Proposal__c, DMT_Franchise_L12M__c, DMT_Comments__c,
                                            DMT_Additional_Restrictions__c, DMT_Client_Use__c, DMT_ApproverGlobalBanker__c,
                                            DMT_Booking_Unit_Risk_Analyst__c, DMT_Booking_Unit_Risk_Analyst__r.DMT_Entific__c,
                                            DMT_Approver__c
                                     FROM DMT_Line__c WHERE Line_Id__c IN :chunkLineIds WITH SYSTEM_MODE]) { // CIBGLOBALD-5228
            // CIBGLOBALD-5228 - by Line ID in upper case (Line_Id__c is not case sensitive), counting the lines of each ID
            String key = existing.Line_Id__c.toUpperCase();
            if (existingLines.containsKey(key)) {
                ambiguousLineIds.add(key);
            }
            existingStatusMap.put(key, existing.Status__c);
            existingLines.put(key, existing);
        }

        List<Map<String, Object>> updatedLineRows = new List<Map<String, Object>>();
        for (Map<String, Object> unit : chunk) {
            if (unit.get(UNIT_UPDATE_LINE) != false) {
                updatedLineRows.add(lineRow(unit));
            }
        }
        Map<String, Id> accountIdByClientCode = resolveClientCodes(updatedLineRows);
        Id lineRecordTypeId = Schema.SObjectType.DMT_Line__c.getRecordTypeInfosByDeveloperName().get(recordTypeName).getRecordTypeId();

        List<UnitWork> works = new List<UnitWork>();
        for (Map<String, Object> unit : chunk) {
            UnitWork work = new UnitWork(unit);
            String error = work.lineId != null && ambiguousLineIds.contains(work.lineId.toUpperCase()) // CIBGLOBALD-5228
                ? 'Line_Id__c ' + work.lineId + ' is used by more than one line in Salesforce: fix the duplicate lines in Salesforce first.'
                : buildUnit(work, unit, userIdMap, lineRecordTypeId, existingStatusMap, existingLines, accountIdByClientCode);
            if (error != null) {
                addRowError(work.rowNumber, work.lineRow, 'Line_Id__c', 'Name', error);
            } else {
                works.add(work);
            }
        }
        if (works.isEmpty()) {
            return;
        }
        loadOldChildren(works);
        works = withoutBrokenTermContinuity(works); // CIBGLOBALD-5228
        if (works.isEmpty()) {
            return;
        }
        saveWorks(works);
    }

    /**
     * @description CIBGLOBALD-5228 - Ids of the active users by their ID_User__c as stored (the keys are case sensitive):
     * the owner of the loaded lines (buildLine) and the owner check of the LWC preview
     * (DMT_BulkImportController.getActiveUserIds). A user not found or inactive is not in the map: the line keeps its
     * owner, or a new line gets the user running the load.
     */
    public static Map<String, Id> activeUsersByExtId(Set<String> extIds) {
        Map<String, Id> userIdMap = new Map<String, Id>();
        if (extIds == null || extIds.isEmpty()) {
            return userIdMap;
        }
        for (User u : [SELECT Id, ID_User__c FROM User WHERE ID_User__c IN :extIds AND IsActive = true WITH SYSTEM_MODE]) {
            userIdMap.put(u.ID_User__c, u.Id);
        }
        return userIdMap;
    }

    /**
     * @description CIBGLOBALD-5228 - Rejects before the save the lines whose save changes their status (sent to Draft by
     * planStatus) when the Risk Line Terms they will have break the check of the trigger (DMT_Line_TriggerHandler.beforeUpdate
     * > DMT_Line_Helper.validateRiskLineTermContinuity, on every status change): one such line would fail the save of the
     * whole group. Terms once saved: the file rows when the load replaces them, else the Salesforce records not removed.
     * One query, only when such lines keep their Salesforce terms. Returns the works to save.
     */
    private List<UnitWork> withoutBrokenTermContinuity(List<UnitWork> works) {
        Set<Id> keptTermLineIds = new Set<Id>();
        for (UnitWork work : works) {
            if (work.statusChangesOnSave && !work.replaceRlt) {
                keptTermLineIds.add(work.existingLineId);
            }
        }
        Map<Id, List<DMT_Risk_Line_Term__c>> keptTermsByLine = new Map<Id, List<DMT_Risk_Line_Term__c>>();
        if (!keptTermLineIds.isEmpty()) {
            for (DMT_Risk_Line_Term__c term : [SELECT Id, DMT_Line__c, DMT_Risk_Type__c, DMT_Init_Term__c, DMT_End_Term__c
                                               FROM DMT_Risk_Line_Term__c WHERE DMT_Line__c IN :keptTermLineIds WITH SYSTEM_MODE]) {
                if (!keptTermsByLine.containsKey(term.DMT_Line__c)) {
                    keptTermsByLine.put(term.DMT_Line__c, new List<DMT_Risk_Line_Term__c>());
                }
                keptTermsByLine.get(term.DMT_Line__c).add(term);
            }
        }
        List<UnitWork> valid = new List<UnitWork>();
        for (UnitWork work : works) {
            String error = null;
            if (work.statusChangesOnSave) {
                List<DMT_Risk_Line_Term__c> terms = new List<DMT_Risk_Line_Term__c>();
                if (work.replaceRlt) {
                    terms.addAll(work.terms);
                } else if (keptTermsByLine.containsKey(work.existingLineId)) {
                    Set<Id> removed = new Set<Id>(work.oldChildIds);
                    for (DMT_Risk_Line_Term__c term : keptTermsByLine.get(work.existingLineId)) {
                        if (!removed.contains(term.Id)) {
                            terms.add(term);
                        }
                    }
                }
                error = termContinuityError(terms, work.geography);
            }
            if (error != null) {
                addRowError(work.rowNumber, work.lineRow, 'Line_Id__c', 'Name', error + ' (checked when the load sends the line to Draft)');
            } else {
                valid.add(work);
            }
        }
        return valid;
    }

    /**
     * @description CIBGLOBALD-5228 - The error DMT_Line_Helper.validateRiskLineTermContinuity gives a line with these terms
     * (each risk type alone, blank type skipped, Singular skipped on CO and PE lines, DMT_Line_Helper.validateTermGroup),
     * or null.
     */
    @TestVisible
    private static String termContinuityError(List<DMT_Risk_Line_Term__c> terms, String geography) {
        Map<String, List<DMT_Risk_Line_Term__c>> termsByRiskType = new Map<String, List<DMT_Risk_Line_Term__c>>();
        for (DMT_Risk_Line_Term__c term : terms) {
            if (String.isBlank(term.DMT_Risk_Type__c)) {
                continue;
            }
            if (!termsByRiskType.containsKey(term.DMT_Risk_Type__c)) {
                termsByRiskType.put(term.DMT_Risk_Type__c, new List<DMT_Risk_Line_Term__c>());
            }
            termsByRiskType.get(term.DMT_Risk_Type__c).add(term);
        }
        String lineGeography = geography == null ? '' : geography.trim().toUpperCase();
        DMT_Line_Helper helper = new DMT_Line_Helper();
        for (String riskType : termsByRiskType.keySet()) {
            if (riskType == DMT_Constants.RSK_SINGULAR && SINGULAR_UNCHECKED_GEOGRAPHIES.contains(lineGeography)) {
                continue;
            }
            String error = helper.validateTermGroup(termsByRiskType.get(riskType), riskType);
            if (error != null) {
                return error;
            }
        }
        return null;
    }

    /**
     * @description Fills the unit's line and products from the file rows; returns the reason the unit is
     * rejected, or null.
     */
    private String buildUnit(UnitWork work, Map<String, Object> unit, Map<String, Id> userIdMap, Id lineRecordTypeId,
                             Map<String, String> existingStatusMap, Map<String, DMT_Line__c> existingLines,
                             Map<String, Id> accountIdByClientCode) {
        if (work.lineId == null) {
            return 'Line_Id__c is required.';
        }
        DMT_Line__c existing = existingLines.get(work.lineId.toUpperCase()); // CIBGLOBALD-5228
        work.existingLineId = existing == null ? null : existing.Id;
        // CIBGLOBALD-5228 - an existing line is named as Salesforce has it (products, result maps)
        if (existing != null) {
            work.lineId = existing.Line_Id__c;
        }
        if (unit.get(UNIT_UPDATE_LINE) != false) {
            DMT_Line__c line = new DMT_Line__c();
            String error = buildLine(line, work.lineRow, userIdMap, lineRecordTypeId, existingStatusMap, accountIdByClientCode);
            if (error != null) {
                return error;
            }
            line.Id = work.existingLineId;
            // CIBGLOBALD-5228 - an existing line keeps its Line ID as Salesforce has it (the file may differ in case)
            if (existing != null) {
                line.Line_Id__c = existing.Line_Id__c;
            }
            work.line = line;
            planStatus(work, existing, recordTypeName);
            // CIBGLOBALD-5228 - the org rules the saved line must pass, checked before the save: a line that breaks one
            // is rejected alone instead of failing the save of its group
            String ruleError = lineRuleError(line, existing);
            if (ruleError != null) {
                return ruleError;
            }
            work.statusChangesOnSave = existing != null && line.Status__c != existing.Status__c; // CIBGLOBALD-5228
            work.geography = (String) savedValue(line.getPopulatedFieldsAsMap(), existing, 'Booking_Geography__c'); // CIBGLOBALD-5228
        } else if (work.existingLineId == null) {
            return 'The line does not exist in Salesforce and has no line data to create it.';
        }

        Map<String, Schema.SObjectField> rltFields = Schema.SObjectType.DMT_Risk_Line_Term__c.fields.getMap();
        Map<String, Schema.SObjectField> lpiFields = Schema.SObjectType.DMT_Line_Product_Item__c.fields.getMap();
        work.replaceRlt = unit.get(UNIT_RLT) != null;
        work.replaceLpi = unit.get(UNIT_LPI) != null;
        for (Map<String, Object> row : childRows(unit, UNIT_RLT)) {
            DMT_Risk_Line_Term__c term = new DMT_Risk_Line_Term__c(DMT_Line__r = new DMT_Line__c(Line_Id__c = work.lineId));
            String error = putFileFields(term, row, RLT_FILE_FIELDS, rltFields);
            if (error == null) {
                error = checkTermDays(term);
            }
            if (error == null) {
                error = termRuleError(term); // CIBGLOBALD-5228
            }
            if (error != null) {
                return 'Risk Line Term: ' + error;
            }
            String userExtId = ownerExtId(row);
            if (userExtId != null && userIdMap.containsKey(userExtId)) {
                term.DMT_ID_User__c = userExtId;
            }
            work.terms.add(term);
        }
        for (Map<String, Object> row : childRows(unit, UNIT_LPI)) {
            DMT_Line_Product_Item__c item = new DMT_Line_Product_Item__c(Line__r = new DMT_Line__c(Line_Id__c = work.lineId));
            String error = putFileFields(item, row, LPI_FILE_FIELDS, lpiFields);
            if (error != null) {
                return 'Line Product Item: ' + error;
            }
            work.items.add(item);
        }
        // products only on a Ready to close line: the line is not updated, so runDml adds a no-change
        // update that runs the Ready to close checkpoint (as DMT_ApprovalChangeStep_Helper.recheckReadyToCloseLine)
        work.recheckReadyToClose = work.line == null && existing != null && existing.Status__c == STATUS_READY_TO_CLOSE
                                   && (work.replaceRlt || work.replaceLpi || !work.deleteRltIds.isEmpty()
                                       || !work.deleteLpiIds.isEmpty());
        // CIBGLOBALD-5228 - that no-change update also runs the flow DMT_BeforeCreateLine
        if (work.recheckReadyToClose) {
            return bookingAnalystError(existing.Booking_Geography__c, existing);
        }
        return null;
    }

    /**
     * @description CIBGLOBALD-5228 - Copies of the validation rules of DMT_Line__c a load can break (Setup > Object Manager
     * > DMT Line > Validation Rules), on the values the line has once saved (file column if present, else Salesforce):
     * Dates_In_Line, Name_Line_Test, DMT_Amount_Positive, LastLevelIdBlankWhenAmountFilled and, on an update,
     * Incorrect_Booking_unit_risk_analyst. Same checks in the LWC preview (bulkImportRules.lineRuleError). Returns the
     * reason the line is rejected, or null.
     */
    private String lineRuleError(DMT_Line__c line, DMT_Line__c existing) {
        Map<String, Object> populated = line.getPopulatedFieldsAsMap();
        Date startDate = (Date) savedValue(populated, existing, 'Start_Date__c');
        Date endDate = (Date) savedValue(populated, existing, 'End_Date__c');
        if (startDate != null && endDate != null && endDate < startDate) {
            return 'End_Date__c ' + String.valueOf(endDate) + ' is before Start_Date__c ' + String.valueOf(startDate)
                   + ' (validation rule Dates_In_Line: the end date must be the same as or later than the start date).';
        }
        if ('Line'.equals((String) savedValue(populated, existing, 'Name'))) {
            return 'Name cannot be Line (validation rule Name_Line_Test).';
        }
        Decimal amount = (Decimal) savedValue(populated, existing, 'Amount__c');
        if (amount != null && amount < 0) {
            return 'the line amount ' + amount + ' is negative (validation rule DMT_Amount_Positive).';
        }
        if (amount != null && recordTypeName != RECORD_TYPE_TREASURY
            && String.isBlank((String) savedValue(populated, existing, 'DMT_LastLevelId__c'))) {
            return 'DMT_LastLevelId__c is required when the line has an amount (validation rule LastLevelIdBlankWhenAmountFilled: '
                   + 'Typology risks can not be empty).';
        }
        return existing == null ? null : bookingAnalystError((String) savedValue(populated, existing, 'Booking_Geography__c'), existing);
    }

    /**
     * @description CIBGLOBALD-5228 - Copy of the flow DMT_BeforeCreateLine (before save, on update only, decision
     * Booking_Unit_Risk_Analyst_Correct_Entific) and the validation rule Incorrect_Booking_unit_risk_analyst: the update of
     * a line with a Booking Unit Risk Analyst is rejected when its Booking_Geography__c differs from the analyst's
     * DMT_Entific__c (compared as the flow does, case sensitive). Returns the reason, or null.
     */
    private static String bookingAnalystError(String geography, DMT_Line__c existing) {
        if (existing.DMT_Booking_Unit_Risk_Analyst__c == null) {
            return null;
        }
        String entific = existing.DMT_Booking_Unit_Risk_Analyst__r == null ? null : existing.DMT_Booking_Unit_Risk_Analyst__r.DMT_Entific__c;
        String lineGeography = String.isBlank(geography) ? '' : geography;
        if (lineGeography.equals(String.isBlank(entific) ? '' : entific)) {
            return null;
        }
        return 'Booking_Geography__c ' + lineGeography + ' differs from the entific ' + entific + ' of the Booking Unit Risk '
               + 'Analyst of the line (flow DMT_BeforeCreateLine, validation rule Incorrect_Booking_unit_risk_analyst).';
    }

    /**
     * @description CIBGLOBALD-5228 - Copies of the validation rules of DMT_Risk_Line_Term__c a load can break:
     * ValidateCorrectTerms (End Term below Init Term, both numbers) and DMT_Amount_Not_Negative. Same checks in the LWC
     * preview (bulkImportRules.termRuleError). Returns the reason, or null.
     */
    private static String termRuleError(DMT_Risk_Line_Term__c term) {
        Decimal initDays = decimalOrNull(term.DMT_Init_Term__c);
        Decimal endDays = decimalOrNull(term.DMT_End_Term__c);
        if (initDays != null && endDays != null && endDays < initDays) {
            return 'DMT_End_Term__c ' + term.DMT_End_Term__c + ' is lower than DMT_Init_Term__c ' + term.DMT_Init_Term__c
                   + ' (validation rule ValidateCorrectTerms).';
        }
        if (term.DMT_Amount__c != null && term.DMT_Amount__c < 0) {
            return 'DMT_Amount__c ' + term.DMT_Amount__c + ' is negative (validation rule DMT_Amount_Not_Negative).';
        }
        return null;
    }

    // CIBGLOBALD-5228 - a picklist text as a number (ISNUMBER of the validation rules), or null
    private static Decimal decimalOrNull(String value) {
        if (String.isBlank(value)) {
            return null;
        }
        try {
            return Decimal.valueOf(value.trim());
        } catch (TypeException e) {
            return null;
        }
    }

    // CIBGLOBALD-5228 - a field of the line once saved: the value the file wrote, else the line in Salesforce (null for a new line)
    private static Object savedValue(Map<String, Object> populated, DMT_Line__c existing, String fieldName) {
        if (populated.containsKey(fieldName)) {
            return populated.get(fieldName);
        }
        return existing == null ? null : existing.get(fieldName);
    }

    /**
     * @description Status rules of the load (approved by Diego, 2026-11-16). New line: created in Draft;
     * a code other than DR in g_line_status_type__c moves it to that status after the load. Existing line not in Draft:
     * when the file changes a field blocked outside Draft (BLOCKED_OUTSIDE_DRAFT), a field the rule ApprovalProcessDataEdit
     * blocks in its status (approvalDataLocked), or its code points to another status,
     * it is saved in Draft and moved back to the status of g_line_status_type__c after the load (file value, or the
     * stored one when the column is absent), or to its previous status when there is no code. A Closed line without a
     * code stays in Draft. Existing Draft lines keep the Update Line Status button (ticket requirement 3). The move is
     * one update straight to the target (DMT_BatchSanctionAMIWEB, Bulk Import load mode).
     */
    private static void planStatus(UnitWork work, DMT_Line__c existing, String recordTypeName) {
        DMT_Line__c line = work.line;
        Map<String, Object> populated = line.getPopulatedFieldsAsMap();
        String code = populated.containsKey('g_line_status_type__c') ? line.g_line_status_type__c
                    : (existing == null ? null : existing.g_line_status_type__c);
        code = code == null ? null : code.toUpperCase();
        String codeStatus = code == null ? null : STATUS_BY_CODE.get(code);
        if (existing == null) {
            if (codeStatus != null && codeStatus != STATUS_DRAFT) {
                work.walkToStatus = codeStatus;
            }
            return;
        }
        if (existing.Status__c == STATUS_DRAFT) {
            return;
        }
        Boolean blockedChange = false;
        for (String fieldName : BLOCKED_OUTSIDE_DRAFT) {
            if (populated.containsKey(fieldName) && populated.get(fieldName) != existing.get(fieldName)) {
                blockedChange = true;
                break;
            }
        }
        // a change the rule ApprovalProcessDataEdit rejects in the current status also goes through Draft
        if (!blockedChange && approvalDataLocked(populated, existing, recordTypeName)) {
            blockedChange = true;
        }
        Boolean codeMoves = codeStatus != null && codeStatus != existing.Status__c;
        if (!blockedChange && !codeMoves) {
            return;
        }
        line.Status__c = STATUS_DRAFT;
        String target = codeStatus != null ? codeStatus : existing.Status__c;
        if (codeStatus == null && existing.Status__c == STATUS_CLOSED) {
            target = null;
        }
        if (target != null && target != STATUS_DRAFT) {
            work.walkToStatus = target;
        }
    }

    /**
     * @description Copy of the validation rule DMT_Line__c.ApprovalProcessDataEdit for the line as it is
     * now: the file changes one of its fields and the save would be rejected in the current status. Treasury lines: in
     * Approval, Ready to close or Closed unless DMT_Allow_Approval_Edit__c. Sanction / Other Products lines: in those
     * statuses when Closed Lost, or without DMT_Line_God and DMT_Allow_Approval_Edit__c.
     */
    private static Boolean approvalDataLocked(Map<String, Object> populated, DMT_Line__c existing, String recordTypeName) {
        if (!APPROVAL_DATA_STATUSES.contains(existing.Status__c)) {
            return false;
        }
        Boolean changed = false;
        for (String fieldName : APPROVAL_DATA_FIELDS) {
            if (populated.containsKey(fieldName) && populated.get(fieldName) != existing.get(fieldName)) {
                changed = true;
                break;
            }
        }
        if (!changed) {
            return false;
        }
        if (recordTypeName == 'Sanction' || recordTypeName == 'OtherProducts') {
            return (existing.Status__c == STATUS_CLOSED && existing.Closed__c == 'Lost')
                || (!FeatureManagement.checkPermission('DMT_Line_God') && !existing.DMT_Allow_Approval_Edit__c);
        }
        return !existing.DMT_Allow_Approval_Edit__c;
    }

    /**
     * @description For the LWC preview (dmt_bulk_import, bulkImportRules.rowSaveError): the file columns
     * that putValue types, by table (line, rlt, lpi) and field, as 'date', 'number' or 'boolean' (other columns are saved
     * as text), and the active values of the term picklists (checkTermDays), so the screen can show before Process the
     * errors buildUnit returns.
     */
    public static Map<String, Object> fileValueRules() {
        Map<String, Object> fieldTypes = new Map<String, Object>{
            UNIT_LINE => typedFields(LINE_FILE_FIELDS, Schema.SObjectType.DMT_Line__c.fields.getMap()),
            UNIT_RLT  => typedFields(RLT_FILE_FIELDS, Schema.SObjectType.DMT_Risk_Line_Term__c.fields.getMap()),
            UNIT_LPI  => typedFields(LPI_FILE_FIELDS, Schema.SObjectType.DMT_Line_Product_Item__c.fields.getMap())
        };
        Map<String, List<String>> termDayValuesByField = new Map<String, List<String>>();
        for (Schema.SObjectField field : TERM_DAY_FIELDS) {
            termDayValuesByField.put(field.getDescribe().getName(), new List<String>(termDayValues(field)));
        }
        // CIBGLOBALD-5228 - the text limits putValue checks: maxLengths (text and picklist columns) and picklistValues
        // (restricted picklist columns, their active values)
        Map<String, Object> maxLengths = new Map<String, Object>{
            UNIT_LINE => textLimits(LINE_FILE_FIELDS, Schema.SObjectType.DMT_Line__c.fields.getMap(), false),
            UNIT_RLT  => textLimits(RLT_FILE_FIELDS, Schema.SObjectType.DMT_Risk_Line_Term__c.fields.getMap(), false),
            UNIT_LPI  => textLimits(LPI_FILE_FIELDS, Schema.SObjectType.DMT_Line_Product_Item__c.fields.getMap(), false)
        };
        Map<String, Object> picklistValues = new Map<String, Object>{
            UNIT_LINE => textLimits(LINE_FILE_FIELDS, Schema.SObjectType.DMT_Line__c.fields.getMap(), true),
            UNIT_RLT  => textLimits(RLT_FILE_FIELDS, Schema.SObjectType.DMT_Risk_Line_Term__c.fields.getMap(), true),
            UNIT_LPI  => textLimits(LPI_FILE_FIELDS, Schema.SObjectType.DMT_Line_Product_Item__c.fields.getMap(), true)
        };
        return new Map<String, Object>{ 'fieldTypes' => fieldTypes, 'termDays' => termDayValuesByField,
                                        'maxLengths' => maxLengths, 'picklistValues' => picklistValues }; // CIBGLOBALD-5228
    }

    // CIBGLOBALD-5228 - by field of the list: its active restricted picklist values (picklists = true), else the most
    // characters it saves (restricted picklists left out: their values are checked instead)
    private static Map<String, Object> textLimits(List<String> fieldNames, Map<String, Schema.SObjectField> fields, Boolean picklists) {
        Map<String, Object> limitByField = new Map<String, Object>();
        for (String fieldName : fieldNames) {
            Schema.SObjectField field = fields.get(fieldName);
            if (field == null) {
                continue;
            }
            Map<String, String> values = restrictedValues(field);
            if (picklists && values != null) {
                limitByField.put(fieldName, values.values());
            } else if (!picklists && values == null && maxTextLength(field) != null) {
                limitByField.put(fieldName, maxTextLength(field));
            }
        }
        return limitByField;
    }

    // the type putValue checks for each listed field: date, number or boolean (text fields left out)
    private static Map<String, String> typedFields(List<String> fieldNames, Map<String, Schema.SObjectField> fields) {
        Map<String, String> typeByField = new Map<String, String>();
        for (String fieldName : fieldNames) {
            Schema.SObjectField field = fields.get(fieldName);
            if (field == null) {
                continue;
            }
            Schema.DisplayType fieldType = field.getDescribe().getType();
            if (fieldType == Schema.DisplayType.DATE) {
                typeByField.put(fieldName, 'date');
            } else if (fieldType == Schema.DisplayType.CURRENCY || fieldType == Schema.DisplayType.DOUBLE
                       || fieldType == Schema.DisplayType.PERCENT || fieldType == Schema.DisplayType.INTEGER) {
                typeByField.put(fieldName, 'number');
            } else if (fieldType == Schema.DisplayType.BOOLEAN) {
                typeByField.put(fieldName, 'boolean');
            }
        }
        return typeByField;
    }

    /**
     * @description DMT_Init_Term__c / DMT_End_Term__c are picklists of days (0, 30, 365...) that do not
     * restrict their values: a date or any other text saves, and the line fails later when it reaches Approval
     * (DMT_Line_Helper.createConsolidatedLine reads them as numbers). A whole number written as 365.0 or 365,0 is saved
     * as 365; any value that is not one of the picklist values rejects the line. Returns the error or null.
     */
    private static String checkTermDays(DMT_Risk_Line_Term__c term) {
        for (Schema.SObjectField field : TERM_DAY_FIELDS) {
            String value = (String) term.get(field);
            if (String.isBlank(value)) {
                continue;
            }
            String days = value.trim();
            try {
                Decimal numericDays = Decimal.valueOf(days.replace(',', '.'));
                if (numericDays == numericDays.round(System.RoundingMode.DOWN)) {
                    days = String.valueOf(numericDays.intValue());
                }
            } catch (TypeException e) {
                days = value.trim();
            }
            if (!termDayValues(field).contains(days)) {
                return field.getDescribe().getName() + ': invalid value ' + value
                       + ' (expected a number of days of the picklist, for example 0, 30, 365).';
            }
            term.put(field, days);
        }
        return null;
    }

    // active picklist values of a term field (describe, cached per transaction)
    private static Set<String> termDayValues(Schema.SObjectField field) {
        String name = field.getDescribe().getName();
        if (!TERM_DAY_VALUES.containsKey(name)) {
            Set<String> values = new Set<String>();
            for (Schema.PicklistEntry entry : field.getDescribe().getPicklistValues()) {
                if (entry.isActive()) {
                    values.add(entry.getValue());
                }
            }
            TERM_DAY_VALUES.put(name, values);
        }
        return TERM_DAY_VALUES.get(name);
    }

    // writes the listed fields present in the row (typed by putValue); returns the first invalid value
    private static String putFileFields(SObject record, Map<String, Object> row, List<String> fieldNames,
                                        Map<String, Schema.SObjectField> fields) {
        for (String fieldName : fieldNames) {
            if (!row.containsKey(fieldName)) {
                continue;
            }
            String error = putValue(record, fields.get(fieldName), str(row, fieldName));
            if (error != null) {
                return fieldName + ': ' + error;
            }
        }
        return null;
    }

    // Ids of the products that each unit replaces (only existing lines can have them), two queries per chunk
    private static void loadOldChildren(List<UnitWork> works) {
        Map<String, UnitWork> rltWorks = new Map<String, UnitWork>();
        Map<String, UnitWork> lpiWorks = new Map<String, UnitWork>();
        for (UnitWork work : works) {
            if (work.existingLineId == null) continue;
            if (work.replaceRlt) rltWorks.put(work.lineId, work);
            if (work.replaceLpi) lpiWorks.put(work.lineId, work);
        }
        if (!rltWorks.isEmpty()) {
            for (DMT_Risk_Line_Term__c term : [SELECT Id, DMT_Line__r.Line_Id__c FROM DMT_Risk_Line_Term__c
                                               WHERE DMT_Line__r.Line_Id__c IN :rltWorks.keySet() WITH SYSTEM_MODE]) { // CIBGLOBALD-5228
                rltWorks.get(term.DMT_Line__r.Line_Id__c).oldChildIds.add(term.Id);
            }
        }
        if (!lpiWorks.isEmpty()) {
            for (DMT_Line_Product_Item__c item : [SELECT Id, Line__r.Line_Id__c FROM DMT_Line_Product_Item__c
                                                  WHERE Line__r.Line_Id__c IN :lpiWorks.keySet() WITH SYSTEM_MODE]) { // CIBGLOBALD-5228
                lpiWorks.get(item.Line__r.Line_Id__c).oldChildIds.add(item.Id);
            }
        }
        loadSingleDeletes(works);
    }

    /**
     * @description Single records the user removed on the screen (UNIT_RLT_DELETE / UNIT_LPI_DELETE, that
     * table not loaded): added to the records to delete only when they belong to the unit's line. One query per object,
     * only when there are such records.
     */
    private static void loadSingleDeletes(List<UnitWork> works) {
        Map<Id, UnitWork> rltOwner = new Map<Id, UnitWork>();
        Map<Id, UnitWork> lpiOwner = new Map<Id, UnitWork>();
        for (UnitWork work : works) {
            if (work.existingLineId == null) continue;
            if (!work.replaceRlt) for (Id recordId : work.deleteRltIds) rltOwner.put(recordId, work);
            if (!work.replaceLpi) for (Id recordId : work.deleteLpiIds) lpiOwner.put(recordId, work);
        }
        if (!rltOwner.isEmpty()) {
            for (DMT_Risk_Line_Term__c term : [SELECT Id, DMT_Line__c FROM DMT_Risk_Line_Term__c WHERE Id IN :rltOwner.keySet() WITH SYSTEM_MODE]) { // CIBGLOBALD-5228
                UnitWork work = rltOwner.get(term.Id);
                if (term.DMT_Line__c == work.existingLineId) work.oldChildIds.add(term.Id);
            }
        }
        if (!lpiOwner.isEmpty()) {
            for (DMT_Line_Product_Item__c item : [SELECT Id, Line__c FROM DMT_Line_Product_Item__c WHERE Id IN :lpiOwner.keySet() WITH SYSTEM_MODE]) { // CIBGLOBALD-5228
                UnitWork work = lpiOwner.get(item.Id);
                if (item.Line__c == work.existingLineId) work.oldChildIds.add(item.Id);
            }
        }
    }

    /**
     * @description Saves the units together; on failure rolls back and saves them one by one, so a line
     * and its products are saved together or not at all (the old products stay when a line fails).
     */
    private void saveWorks(List<UnitWork> works) {
        // CIBGLOBALD-5228 - what the save of the whole chunk used: a single line costs about the same (the triggers are
        // bulkified), so it is the first estimate of the cost of each line saved alone
        TransactionUse chunkUse = new TransactionUse();
        Savepoint chunkSavepoint = Database.setSavepoint();
        try {
            runDml(works);
            successCount += works.size();
            for (UnitWork work : works) {
                addStatusFollowUp(work);
            }
            return;
        } catch (Exception e) {
            Database.rollback(chunkSavepoint);
            if (works.size() == 1) {
                addRowError(works[0].rowNumber, works[0].lineRow, 'Line_Id__c', 'Name', dmlMessage(e));
                return;
            }
        }
        TransactionUse perLine = chunkUse.used();
        for (UnitWork work : works) {
            // CIBGLOBALD-5228 - a line that could pass the SOQL / DML / CPU limits is not tried: a limit error cannot be
            // caught and would fail the whole chunk without a row result
            if (!perLine.fitsInTransaction()) {
                addRowError(work.rowNumber, work.lineRow, 'Line_Id__c', 'Name', NOT_TRIED_MESSAGE);
                continue;
            }
            TransactionUse lineUse = new TransactionUse();
            Savepoint lineSavepoint = Database.setSavepoint();
            try {
                runDml(new List<UnitWork>{ work });
                successCount++;
                addStatusFollowUp(work);
            } catch (Exception e) {
                Database.rollback(lineSavepoint);
                addRowError(work.rowNumber, work.lineRow, 'Line_Id__c', 'Name', dmlMessage(e));
            }
            perLine = perLine.atLeast(lineUse.used());
        }
    }

    /**
     * @description CIBGLOBALD-5228 - SOQL queries, DML statements and CPU time of the transaction from the moment it
     * is created (used), or an amount of them (the cost of a save, fitsInTransaction).
     */
    @TestVisible
    private class TransactionUse {
        Integer queries;
        Integer dmlStatements;
        Integer cpuTime;

        TransactionUse() {
            this(Limits.getQueries(), Limits.getDmlStatements(), Limits.getCpuTime());
        }

        @TestVisible
        TransactionUse(Integer queries, Integer dmlStatements, Integer cpuTime) {
            this.queries       = queries;
            this.dmlStatements = dmlStatements;
            this.cpuTime       = cpuTime;
        }

        // what the transaction used since this was created
        TransactionUse used() {
            return new TransactionUse(Limits.getQueries() - queries, Limits.getDmlStatements() - dmlStatements,
                                      Limits.getCpuTime() - cpuTime);
        }

        // the larger of the two costs, field by field
        TransactionUse atLeast(TransactionUse other) {
            return new TransactionUse(Math.max(queries, other.queries), Math.max(dmlStatements, other.dmlStatements),
                                      Math.max(cpuTime, other.cpuTime));
        }

        // true when one more save of this cost stays under the limits of the transaction
        @TestVisible
        Boolean fitsInTransaction() {
            return Limits.getQueries() + queries < Limits.getLimitQueries()
                && Limits.getDmlStatements() + dmlStatements < Limits.getLimitDmlStatements()
                && Limits.getCpuTime() + cpuTime < Limits.getLimitCpuTime();
        }
    }

    // delete old products, insert new lines + products (grouped by object, lines first), update existing
    // lines. Records are cloned so a retry after a rollback starts from records without Id.
    private static void runDml(List<UnitWork> works) {
        List<Id> toDelete = new List<Id>();
        List<SObject> newLines = new List<SObject>();
        List<SObject> newTerms = new List<SObject>();
        List<SObject> newItems = new List<SObject>();
        List<DMT_Line__c> toUpdate = new List<DMT_Line__c>();
        for (UnitWork work : works) {
            toDelete.addAll(work.oldChildIds);
            if (work.line != null && work.existingLineId == null) {
                newLines.add(work.line.clone(false, true));
            } else if (work.line != null) {
                toUpdate.add(work.line.clone(true, true));
            } else if (work.recheckReadyToClose) {
                toUpdate.add(new DMT_Line__c(Id = work.existingLineId)); // Ready to close checkpoint
            }
            for (DMT_Risk_Line_Term__c term : work.terms) {
                newTerms.add(term.clone(false, true));
            }
            for (DMT_Line_Product_Item__c item : work.items) {
                newItems.add(item.clone(false, true));
            }
        }
        List<SObject> toInsert = new List<SObject>();
        toInsert.addAll(newLines);
        toInsert.addAll(newTerms);
        toInsert.addAll(newItems);
        if (!toDelete.isEmpty()) {
            Database.delete(toDelete, true);
        }
        if (!toInsert.isEmpty()) {
            insert as system toInsert; // CIBGLOBALD-5228
        }
        if (!toUpdate.isEmpty()) {
            update as system toUpdate; // CIBGLOBALD-5228
        }
    }

    // a saved line that moves to a status after the load (planStatus)
    private void addStatusFollowUp(UnitWork work) {
        if (work.walkToStatus != null && !work.stayDraft) {
            statusTargets.put(work.lineId, work.walkToStatus);
        }
    }

    private static String dmlMessage(Exception e) {
        return e instanceof DmlException ? ((DmlException) e).getDmlMessage(0) : e.getMessage();
    }

    private static Map<String, Object> lineRow(Map<String, Object> unit) {
        Object line = unit.get(UNIT_LINE);
        return line == null ? new Map<String, Object>() : (Map<String, Object>) line;
    }

    // a list of record Ids sent by the LWC (invalid values are skipped)
    private static List<Id> idList(Object value) {
        List<Id> ids = new List<Id>();
        if (value == null) {
            return ids;
        }
        for (Object item : (List<Object>) value) {
            try {
                ids.add(Id.valueOf(String.valueOf(item)));
            } catch (Exception e) {
                continue;
            }
        }
        return ids;
    }

    private static List<Map<String, Object>> childRows(Map<String, Object> unit, String key) {
        List<Map<String, Object>> result = new List<Map<String, Object>>();
        Object value = unit.get(key);
        if (value != null) {
            for (Object row : (List<Object>) value) {
                result.add((Map<String, Object>) row);
            }
        }
        return result;
    }

    // one line of the load and what Process saves for it
    private class UnitWork {
        Map<String, Object> lineRow;
        String lineId;
        Integer rowNumber;
        Id existingLineId;
        DMT_Line__c line;
        Boolean replaceRlt = false;
        Boolean replaceLpi = false;
        List<DMT_Risk_Line_Term__c> terms = new List<DMT_Risk_Line_Term__c>();
        List<DMT_Line_Product_Item__c> items = new List<DMT_Line_Product_Item__c>();
        List<Id> oldChildIds = new List<Id>();
        String walkToStatus; // status the line moves to after the load (planStatus)
        Boolean recheckReadyToClose = false; // products only on a Ready to close line
        Boolean stayDraft = false; // UNIT_STAY_DRAFT: no move after the load
        List<Id> deleteRltIds = new List<Id>(); // UNIT_RLT_DELETE
        List<Id> deleteLpiIds = new List<Id>(); // UNIT_LPI_DELETE
        // CIBGLOBALD-5228 - the save changes the status of the existing line (planStatus: sent to Draft), and the line's
        // Booking_Geography__c once saved (withoutBrokenTermContinuity)
        Boolean statusChangesOnSave = false;
        String geography;

        UnitWork(Map<String, Object> unit) {
            stayDraft = unit.get(UNIT_STAY_DRAFT) == true;
            deleteRltIds = DMT_BulkImportBatch.idList(unit.get(UNIT_RLT_DELETE));
            deleteLpiIds = DMT_BulkImportBatch.idList(unit.get(UNIT_LPI_DELETE));
            lineRow   = DMT_BulkImportBatch.lineRow(unit);
            lineId    = DMT_BulkImportBatch.str(lineRow, 'Line_Id__c');
            Object rowNumberValue = unit.get(UNIT_ROW_NUMBER);
            rowNumber = rowNumberValue == null ? null : Integer.valueOf(rowNumberValue);
        }
    }

    /**
     * @description Fills the Line from the row and returns the reason the row is rejected, or null.
     * Only the columns present in the row are written (LINE_FILE_FIELDS); a blank cell clears the field, except in
     * KEEP_WHEN_BLANK_FIELDS (the break clause fields keep their value). The client
     * comes from Client_Code__c (customer or group code, resolveClientCodes); a new line needs it, and a code that is
     * not found rejects the row. New lines are created in Draft; existing lines keep their Status__c.
     */
    private String buildLine(DMT_Line__c line, Map<String, Object> row, Map<String, Id> userIdMap, Id recordTypeId,
                             Map<String, String> existingStatusMap, Map<String, Id> accountIdByClientCode) {
        line.RecordTypeId = recordTypeId;
        line.Line_Id__c   = str(row, 'Line_Id__c');
        if (line.Line_Id__c == null) {
            return 'Line_Id__c is required.';
        }
        Boolean isNewLine = !existingStatusMap.containsKey(line.Line_Id__c.toUpperCase()); // CIBGLOBALD-5228

        Map<String, Schema.SObjectField> lineFields = Schema.SObjectType.DMT_Line__c.fields.getMap();
        for (String fieldName : LINE_FILE_FIELDS) {
            if (!row.containsKey(fieldName)) {
                continue;
            }
            if (KEEP_WHEN_BLANK_FIELDS.contains(fieldName) && String.isBlank(str(row, fieldName))) {
                continue;
            }
            String error = putValue(line, lineFields.get(fieldName), str(row, fieldName));
            if (error != null) {
                return fieldName + ': ' + error;
            }
        }

        // the code in upper case: DMT_BatchSanctionAMIWEB sets Closed__c Won / Lost only for 'CW' / 'CL', and
        // a Closed line without Closed__c is rejected (validation rule Set_Closed_Won_Lost)
        if (line.g_line_status_type__c != null) {
            line.g_line_status_type__c = line.g_line_status_type__c.toUpperCase();
        }

        // Status__c from the file is ignored: new lines start in Draft, existing ones keep their status.
        line.Status__c     = isNewLine ? 'Draft' : existingStatusMap.get(line.Line_Id__c.toUpperCase()); // CIBGLOBALD-5228
        line.DMT_Origin__c = 'BulkImport';

        // Amount from embedded term column in the lines file → line total amount
        String amtStr = str(row, 'DMT_Risk_Line_Term__c DMT_Amount__c');
        if (String.isNotBlank(amtStr)) {
            line.Amount__c = parseDecimal(amtStr);
        }

        // client: customer or group code, found before the upsert (resolveClientCodes).
        String clientCode = str(row, CLIENT_CODE_COLUMN);
        if (row.containsKey(CLIENT_CODE_COLUMN) || isNewLine) {
            if (clientCode == null) {
                return 'Client_Code__c is required: the line must be related to its client.';
            }
            Id accountId = accountIdByClientCode.get(clientCode.toUpperCase());
            if (accountId == null) {
                return 'Client_Code__c ' + clientCode + ' was not found as a customer code or a group code.';
            }
            line.Client__c = accountId;
        }

        // Owner resolved via pre-fetched user map
        String userExtId = ownerExtId(row);
        if (String.isNotBlank(userExtId) && userIdMap.containsKey(userExtId)) {
            line.OwnerId       = userIdMap.get(userExtId);
            line.DMT_ID_User__c = userExtId;
        }

        return null;
    }

    /**
     * @description Accounts of the chunk's Client_Code__c values, by code in upper case. A code is a
     * customer code (Account.g_customer_id__c, subsidiaries) or a group code (Account.DES_Group_Code__c, groups); no value
     * is both in the org, so the customer match wins only as a safeguard. One query per chunk.
     */
    private static Map<String, Id> resolveClientCodes(List<Map<String, Object>> chunk) {
        Set<String> codes = new Set<String>();
        for (Map<String, Object> row : chunk) {
            String code = str(row, CLIENT_CODE_COLUMN);
            if (code != null) {
                codes.add(code.toUpperCase());
            }
        }
        // the query is shared with the LWC preview (DMT_BulkImportController.getStatusContext)
        Map<String, Id> accountIdByCode = new Map<String, Id>();
        Map<String, Account> accountByCode = accountsByClientCode(codes);
        for (String code : accountByCode.keySet()) {
            accountIdByCode.put(code, accountByCode.get(code).Id);
        }
        return accountIdByCode;
    }

    /**
     * @description Accounts by client code in upper case (codes already in upper case): customer code
     * (g_customer_id__c) or group code (DES_Group_Code__c), the customer match wins. One query; none when codes is empty.
     */
    public static Map<String, Account> accountsByClientCode(Set<String> codes) {
        Map<String, Account> accountByCode = new Map<String, Account>();
        if (codes == null || codes.isEmpty()) {
            return accountByCode;
        }
        for (Account account : [SELECT Id, g_customer_id__c, DES_Group_Code__c, DES_Client_Type__c, RecordType.Name,
                                       RecordType.DeveloperName
                                FROM Account WHERE g_customer_id__c IN :codes OR DES_Group_Code__c IN :codes WITH SYSTEM_MODE]) { // CIBGLOBALD-5228
            if (account.DES_Group_Code__c != null && codes.contains(account.DES_Group_Code__c.toUpperCase())
                && !accountByCode.containsKey(account.DES_Group_Code__c.toUpperCase())) {
                accountByCode.put(account.DES_Group_Code__c.toUpperCase(), account);
            }
            if (account.g_customer_id__c != null && codes.contains(account.g_customer_id__c.toUpperCase())) {
                accountByCode.put(account.g_customer_id__c.toUpperCase(), account);
            }
        }
        return accountByCode;
    }

    /**
     * @description The DMT_Line__c.Client_Type__c a line gets with this client and without Golden_Code__c
     * or Custom_Association__c (same order as the formula): Country Customer, Customer (DES_Client_Type__c Subsidiary)
     * or Group.
     */
    public static String clientTypeOf(Account account) {
        if (account.RecordType != null && account.RecordType.Name == 'Country') {
            return 'Country Customer';
        }
        return account.DES_Client_Type__c == 'Subsidiary' ? 'Customer' : 'Group';
    }

    /**
     * @description Writes a file value to a field, typed from its describe. Blank clears the field
     * (false for a checkbox). Returns the reason the value is invalid, or null.
     */
    private static String putValue(SObject record, Schema.SObjectField field, String value) {
        Schema.DisplayType fieldType = field.getDescribe().getType();
        if (value == null) {
            record.put(field, fieldType == Schema.DisplayType.BOOLEAN ? (Object) false : null);
            return null;
        }
        if (fieldType == Schema.DisplayType.DATE) {
            Date dateValue = parseDateValue(value);
            if (dateValue == null) {
                return 'invalid date ' + value + ' (expected a date from 01/01/' + DATE_MIN_YEAR + ' to 31/12/' + DATE_MAX_YEAR + ', as yyyy-mm-dd or dd/mm/yyyy).'; // CIBGLOBALD-5228
            }
            record.put(field, dateValue);
        } else if (fieldType == Schema.DisplayType.CURRENCY || fieldType == Schema.DisplayType.DOUBLE
                   || fieldType == Schema.DisplayType.PERCENT || fieldType == Schema.DisplayType.INTEGER) {
            Decimal numberValue = parseDecimal(value);
            if (numberValue == null) {
                return 'invalid number ' + value + '.';
            }
            record.put(field, fieldType == Schema.DisplayType.INTEGER ? (Object) numberValue.intValue() : numberValue);
        } else if (fieldType == Schema.DisplayType.BOOLEAN) {
            String flag = value.toLowerCase();
            if (flag == 'true' || flag == '1' || flag == 'yes') {
                record.put(field, true);
            } else if (flag == 'false' || flag == '0' || flag == 'no') {
                record.put(field, false);
            } else {
                return 'invalid checkbox value ' + value + ' (expected TRUE or FALSE).';
            }
        } else if (restrictedValues(field) != null) {
            // CIBGLOBALD-5228 - a restricted picklist saves only one of its active values (written as Salesforce has it)
            String allowed = restrictedValues(field).get(value.toUpperCase());
            if (allowed == null) {
                return 'invalid value ' + value + ' (not a value of its picklist).';
            }
            record.put(field, allowed);
        } else {
            // CIBGLOBALD-5228 - text longer than the field fails the save (a line Name is cut to 50 by DMT_Line_Helper.fillFields)
            Integer maxLength = maxTextLength(field);
            if (maxLength != null && value.length() > maxLength) {
                return 'text of ' + value.length() + ' characters, longer than the ' + maxLength + ' the field holds.';
            }
            record.put(field, value);
        }
        return null;
    }

    /**
     * @description CIBGLOBALD-5228 - The active values of a restricted picklist by value in upper case (describe, cached per
     * transaction), or null when the field is not a restricted picklist. Also sent to the LWC preview (fileValueRules).
     */
    private static Map<String, String> restrictedValues(Schema.SObjectField field) {
        if (!RESTRICTED_VALUES.containsKey(field)) {
            Schema.DescribeFieldResult describe = field.getDescribe();
            Map<String, String> values = null;
            if (describe.getType() == Schema.DisplayType.PICKLIST && describe.isRestrictedPicklist()) {
                values = new Map<String, String>();
                for (Schema.PicklistEntry entry : describe.getPicklistValues()) {
                    if (entry.isActive()) {
                        values.put(entry.getValue().toUpperCase(), entry.getValue());
                    }
                }
            }
            RESTRICTED_VALUES.put(field, values);
        }
        return RESTRICTED_VALUES.get(field);
    }

    // CIBGLOBALD-5228 - the most characters a text or picklist field saves, null when not limited here (line Name: the trigger cuts it)
    private static Integer maxTextLength(Schema.SObjectField field) {
        Schema.DescribeFieldResult describe = field.getDescribe();
        Set<Schema.DisplayType> textTypes = new Set<Schema.DisplayType>{
            Schema.DisplayType.STRING, Schema.DisplayType.TEXTAREA, Schema.DisplayType.PICKLIST
        };
        if (!textTypes.contains(describe.getType()) || field == DMT_Line__c.Name || describe.getLength() <= 0) {
            return null;
        }
        return describe.getLength();
    }

    // the owner's user id from whichever owner column the file uses.
    private static String ownerExtId(Map<String, Object> row) {
        for (String column : OWNER_COLUMNS) {
            String value = str(row, column);
            if (value != null) {
                return value;
            }
        }
        return null;
    }

    // ─── Shared helpers ───────────────────────────────────────────────────────

    // one failed row in the progress event's error list (shared by DML failures and rows rejected before the DML).
    // CIBGLOBALD-5228 - every failed row is kept (no cap) and also goes to the event of its chunk
    private void addRowError(Integer rowNumber, Map<String, Object> row, String idField, String labelField, String message) {
        errorCount++;
        Map<String, Object> entry = new Map<String, Object>{
            'row'     => rowNumber,
            'id'      => str(row, idField),
            'label'   => str(row, labelField),
            'message' => message
        };
        collectedErrors.add(entry);
        chunkErrors.add(entry);
    }

    private void publishProgress(String status) {
        publishEvent(jobId, importType, status, totalRows, processedCount, successCount, errorCount, collectedErrors);
    }

    /**
     * @description One DMT_BulkImportProgress__e for the LWC dmt_bulk_import (filtered by Job_Id__c and
     * Phase__c): PROCESS (this batch) and PHASE_STATUS (status move after the load or Update Line Status,
     * DMT_BatchSanctionAMIWEB): progress and the row messages. The end of each job is also read by polling its
     * AsyncApexJob (DMT_BulkImportController.getJobState), so a lost event does not leave the screen waiting. errorList
     * entries: row, id, label, message.
     */
    public static void publishEvent(String jobId, String phase, String status, Integer total, Integer processed,
                                    Integer success, Integer errors, List<Map<String, Object>> errorList) {
        DMT_BulkImportProgress__e evt = new DMT_BulkImportProgress__e();
        evt.Job_Id__c       = jobId;
        evt.Phase__c        = phase;
        evt.Status__c       = status;
        evt.Total__c        = total;
        evt.Processed__c    = processed;
        evt.Success_Count__c = success;
        evt.Error_Count__c  = errors;

        evt.Errors_JSON__c = errorsJsonThatFits(errorList); // CIBGLOBALD-5228

        publishedEvents.add(evt);
        EventBus.publish(evt);
    }

    /**
     * @description CIBGLOBALD-5228 - the error list as JSON that fits Errors_JSON__c, with whole entries only. The list
     * used to be cut in the middle of an entry: the screen could not read it and showed the failed rows as saved. The
     * screen also gets the failed rows chunk by chunk and compares them with Error_Count__c.
     */
    @TestVisible
    private static String errorsJsonThatFits(List<Map<String, Object>> errorList) {
        List<Map<String, Object>> entries = errorList == null ? new List<Map<String, Object>>() : errorList;
        String errorsJson = JSON.serialize(entries);
        if (errorsJson.length() <= ERRORS_JSON_MAX) {
            return errorsJson;
        }
        List<Map<String, Object>> kept = new List<Map<String, Object>>();
        Integer size = 2; // [ ]
        for (Map<String, Object> entry : entries) {
            Integer entrySize = JSON.serialize(entry).length() + 1; // with its comma
            if (size + entrySize > ERRORS_JSON_MAX) {
                break;
            }
            kept.add(entry);
            size += entrySize;
        }
        return JSON.serialize(kept);
    }

    private static String str(Map<String, Object> row, String key) {
        Object val = row.get(key);
        if (val == null) return null;
        String s = String.valueOf(val).trim();
        return String.isEmpty(s) ? null : s;
    }

    /**
     * A file date: yyyy-mm-dd (CSV and XLSX cells as read by the LWC) or dd/mm/yyyy; null when invalid.
     * CIBGLOBALD-5228 - only a real calendar date Salesforce stores (DATE_MIN_YEAR to DATE_MAX_YEAR): 31/12/9999 failed
     * the save of its whole chunk (FIELD_INTEGRITY_EXCEPTION 'invalid date') and 31/02/2026 was saved as 03/03/2026.
     * Copy in bulkImportRules.js (isFileDate).
     */
    @TestVisible
    private static Date parseDateValue(String s) {
        try {
            List<String> parts = s.contains('/') ? s.split('/') : s.left(10).split('-');
            if (parts.size() != 3) {
                return null;
            }
            Boolean dayFirst = s.contains('/');
            Integer year = Integer.valueOf(parts[dayFirst ? 2 : 0]);
            Integer month = Integer.valueOf(parts[1]);
            Integer day = Integer.valueOf(parts[dayFirst ? 0 : 2]);
            if (year < DATE_MIN_YEAR || year > DATE_MAX_YEAR || month < 1 || month > 12
                || day < 1 || day > Date.daysInMonth(year, month)) {
                return null;
            }
            return Date.newInstance(year, month, day);
        } catch (Exception e) {
            return null;
        }
    }

    private static Decimal parseDecimal(String s) {
        if (String.isBlank(s)) return null;
        try {
            return Decimal.valueOf(s.replace(',', '.'));
        } catch (Exception e) {
            return null;
        }
    }
}