/*
 * Bulk Import screen (Configuration > Bulk Import, DMT_Line_God only). Reworked in CIBGLOBALD-4851: Treasury Lines
 * files, products tables replaced per line, preview of what Process will save and of each line's status move (with the
 * reason when a row will not be saved or a line stays in Draft, rules copied in bulkImportRules.js), Process and Update
 * Line Status in the background, Add OU.
 */
import { LightningElement, track } from 'lwc';
import { loadScript } from 'lightning/platformResourceLoader';
import { subscribe, unsubscribe, onError } from 'lightning/empApi';
import SHEETJS from '@salesforce/resourceUrl/DMT_SheetJS';
import LightningConfirm from 'lightning/confirm';
import processImportApex     from '@salesforce/apex/DMT_BulkImportController.processImport';
import getExistingLinesApex     from '@salesforce/apex/DMT_BulkImportController.getExistingLines';
import getExistingTermsForLinesApex from '@salesforce/apex/DMT_BulkImportController.getExistingTermsForLines';
import getExistingProductItemsForLinesApex from '@salesforce/apex/DMT_BulkImportController.getExistingProductItemsForLines';
import previewCompareUnsavedChangesApex from '@salesforce/apex/DMT_ApprovalChangeStep_Handler.previewCompareUnsavedChanges';
import addOuParticipantsApex from '@salesforce/apex/DMT_BulkImportController.addOuParticipants';
import getStatusContextApex from '@salesforce/apex/DMT_BulkImportController.getStatusContext';
import getActiveUserIdsApex from '@salesforce/apex/DMT_BulkImportController.getActiveUserIds'; // CIBGLOBALD-5228
import getCustomAssociationClientsApex from '@salesforce/apex/DMT_BulkImportController.getCustomAssociationClients';
import getJobStateApex from '@salesforce/apex/DMT_BulkImportController.getJobState';
import getStatusJobAfterLoadApex from '@salesforce/apex/DMT_BulkImportController.getStatusJobAfterLoad';
import countMissingOuParticipantsApex from '@salesforce/apex/DMT_BulkImportController.countMissingOuParticipants';
import searchOusApex            from '@salesforce/apex/DMT_BulkImportController.searchOus';
import queryCreatedLinesApex    from '@salesforce/apex/DMT_BulkImportController.queryCreatedLines';
import updateLineStatusApex     from '@salesforce/apex/DMT_BulkImportController.updateLineStatus';
import hasDMTLineGod    from '@salesforce/customPermission/DMT_Line_God';
// copies of the org rules a status move or a save must pass, and the value helpers they share; the
// 'keep in sync' list of every copied rule is at the top of bulkImportRules.js
import {
    valueText, normaliseValue, TERM_COLUMN_PREFIX, stepRuleReasons, termContinuityReasons, prospectReasons,
    otherProductsFlowReasons, productsTotalReasons, treasuryFlowReasons, approvalDataEditReasons, reasonText, reasonShortText,
    logRuleReasons, rowSaveError, productRowError, bookingAnalystReason // CIBGLOBALD-5228
} from './bulkImportRules';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';

// ─── Fixed column schemas ────────────────────────────────────────────────────

const LINES_HEADERS = [
    'Booking_Geography__c', 'Line_Id__c', 'Client_Code__c', 'Client__c',
    'g_group_id', 'End_Date__c', 'Start_Date__c', 'DMT_LastLevelId__c',
    'g_risk_level_clsfn_type__c', 'g_global_product_family_id__c',
    'g_global_product_subfamily_id__c', 'g_global_product_category_id__c',
    'g_gbl_product_subcategory_id__c', 'g_global_product_id__c',
    'DMT_Risk_Line_Term__c DMT_Init_Term__c', 'DMT_Risk_Line_Term__c DMT_End_Term__c',
    'DMT_Parent_Line__c', 'DMT_Risk_Line_Term__c DMT_Amount__c',
    'CurrencyIsoCode', 'owner User id_user__c', 'DMT_Comments__c',
    'Createbydate', 'Breakclause_Frequency__c', 'DMT_RiskLineTermId__c',
    'gf_priority_line_id__c', 'Name', 'gf_cutoff_date',
    'gf_group_priority_line_id__c', 'g_multioperation_ind_type__c',
    'g_line_status_type__c', 'Status__c', 'g_expert_criteria_risk_type__c'
];

const LINES_REQUIRED    = ['Line_Id__c']; // only the org-required column; the client is checked in Apex (DMT_BulkImportBatch)

// DMT_Line__c columns compared with Salesforce (New / Will Update / No Changes), by type. Only the
// columns present in the file are compared and saved (DMT_BulkImportBatch.LINE_FILE_FIELDS); a blank cell clears the field.
const LINE_COMPARE_FIELDS = {
    Name: 'text', Booking_Geography__c: 'text', DMT_Client_Entific__c: 'text', CurrencyIsoCode: 'text',
    Start_Date__c: 'date', End_Date__c: 'date', Client_Code__c: 'text', Golden_Code__c: 'text',
    FD_Amount__c: 'number', DvP_Amount__c: 'number', Breakclause_Frequency__c: 'text', First_Breakclause__c: 'text',
    Waiver__c: 'boolean', DMT_Mitigant_Agreement_comments__c: 'text', DMT_Comments__c: 'text',
    DMT_Additional_Restrictions__c: 'text', DMT_Client_Use__c: 'text', DMT_LastLevelId__c: 'text',
    g_line_status_type__c: 'text', DMT_ID_User__c: 'text'
};
// a blank cell in these columns keeps the Salesforce value (DMT_BulkImportBatch.KEEP_WHEN_BLANK_FIELDS)
const KEEP_WHEN_BLANK_FIELDS = ['First_Breakclause__c', 'Breakclause_Frequency__c'];
// order of the line columns in the preview (the status code before the currency)
const LINE_COLUMN_ORDER = ['Name', 'Booking_Geography__c', 'DMT_Client_Entific__c', 'g_line_status_type__c', 'CurrencyIsoCode',
    ...Object.keys(LINE_COMPARE_FIELDS).filter(f => !['Name', 'Booking_Geography__c', 'DMT_Client_Entific__c', 'g_line_status_type__c',
                                                     'CurrencyIsoCode'].includes(f))];
// child tables of the loaded lines. When a child file has rows for a line, every record of that object
// on that line is deleted and the file rows are inserted (Process); a line without rows in the file keeps its records.
// lineIdColumns: accepted names of the column that holds the parent Line_Id__c. fingerprint: columns that identify the
// file type (wrong drop zone check). displayFields: columns always shown, filled from the Salesforce records.
const CHILD_ZONES = {
    rlt: {
        label: 'Risk Line Terms',
        objectApiName: 'DMT_Risk_Line_Term__c',
        sfRelationship: 'DMT_Line__r',
        lineIdColumns: ['DMT_Line__r.Line_Id__c', 'Line_Id__c'],
        // The old 'DMT_Risk_Line_Term__c <field>' columns are not in it: a Lines file can carry the line amount in
        // 'DMT_Risk_Line_Term__c DMT_Amount__c'; the old Products file is recognised by DMT_RiskLineTermId__c.
        fingerprint: ['DMT_Line__r.Line_Id__c', 'DMT_Risk_Type__c', 'DMT_RiskLineTermId__c', 'DMT_Init_Term__c', 'DMT_End_Term__c',
                      'g_amortization_type__c'],
        displayFields: ['DMT_Risk_Type__c', 'DMT_RiskLineTermId__c', 'DMT_Amount__c', 'CurrencyIsoCode', 'DMT_Init_Term__c',
                        'DMT_End_Term__c', 'g_global_product_family_id__c', 'g_global_product_subfamily_id__c',
                        'g_global_product_category_id__c']
    },
    lpi: {
        label: 'Line Product Items',
        objectApiName: 'DMT_Line_Product_Item__c',
        sfRelationship: 'Line__r',
        lineIdColumns: ['Line__r.Line_Id__c', 'Line_Id__c'],
        fingerprint: ['Line__r.Line_Id__c', 'Product_Code_Value__c', 'Max_Tenor_WC__c', 'DMT_DerivativeRestriction__c',
                      'DMT_FDRestriction__c', 'DMT_DVPRestriction__c'],
        displayFields: ['Product_Code_Value__c', 'Max_Tenor_WC__c', 'DMT_DerivativeRestriction__c', 'DMT_FDRestriction__c',
                        'DMT_DVPRestriction__c']
    }
};
const CHILD_STATUS_NEW    = 'New';
const CHILD_STATUS_DELETE = 'Will Be Deleted';
const CHILD_STATUS_KEPT   = 'Kept';
const CHILD_STATUS_CREATED = 'Created'; // after Process: the records the load inserted
// CIBGLOBALD-5228 - a file row not loaded (no line, or its line is not in the Lines table), and after Process a record the
// load deleted (copied at Process)
const CHILD_STATUS_REFUSED = 'Refused';
const CHILD_STATUS_DELETED = 'Deleted';
// CIBGLOBALD-5228 - the words the Status columns and the filter pills show, in pill order. Lines and products keep their
// internal status; a row Process will not save (or did not save) shows Will Not Be Created / Not Created, or Updated
// when the line exists. Products are never updated: Process replaces them.
const LINE_LABELS_BEFORE    = ['New', 'Will Update', 'No Changes', 'Will Not Be Created', 'Will Not Be Updated'];
const LINE_LABELS_AFTER     = ['Created', 'Updated', 'No Changes', 'Not Created', 'Not Updated'];
const PRODUCT_LABELS_BEFORE = ['New', 'Will Not Be Created', 'Will Be Deleted', 'Kept'];
const PRODUCT_LABELS_AFTER  = ['Created', 'Not Created', 'Deleted', 'Kept'];
// Saved / Not Saved: after Process when Salesforce could not be read at load (Status Unknown), so new or existing is not known
const NOT_SAVED_LABELS = new Set(['Will Not Be Created', 'Will Not Be Updated', 'Not Created', 'Not Updated', 'Not Saved']);
const LABEL_PILL_CLASS = {
    New: 'status-badge-new', Created: 'status-badge-new', Saved: 'status-badge-new', 'Will Update': 'status-badge-update', Updated: 'status-badge-update',
    'No Changes': 'status-badge-nochange', Kept: 'status-badge-nochange', Unknown: 'status-badge-nochange'
};
const LABEL_TEXT_CLASS = {
    New: 'slds-text-color_success', Created: 'slds-text-color_success', Saved: 'slds-text-color_success', 'No Changes': 'slds-text-color_weak',
    Kept: 'slds-text-color_weak', Unknown: 'slds-text-color_weak', 'Will Update': '', Updated: ''
};
const SEARCH_DELAY_MS = 300; // CIBGLOBALD-5228 - tables filter after the user stops typing in their search box
const NAME_MAX_LENGTH = 50; // CIBGLOBALD-5228 - DMT_Line_Helper.fillFields keeps the first 50 characters of a line Name
// CIBGLOBALD-5228 - a row saved with something to know (owner, Name cut, status not moved): orange cell (the only SLDS
// class that colours a datatable cell orange) and the With warnings pill of the Lines table
const WARNING_CELL_CLASS = 'slds-theme_warning';
const WARNING_PILL = 'With warnings';
// CIBGLOBALD-5228 - owner columns, the first filled one is the owner (DMT_BulkImportBatch.ownerExtId)
const OWNER_COLUMNS = ['DMT_ID_User__c', 'owner User id_user__c'];
const ownerOf = row => OWNER_COLUMNS.map(column => valueText(row[column])).find(value => value !== '') || '';
const recordUrl = id => `${window.location.origin}/lightning/r/${id}/view`; // CIBGLOBALD-5228 - Lightning record page
const ROW_COLUMN = { label: 'Row', fieldName: '__row', type: 'text', initialWidth: 70 }; // CIBGLOBALD-5228 - row of the file
// CIBGLOBALD-5228 - the columns a table searches and sorts by: every column with a value (not the Open link nor the row menu)
const isValueColumn = column => !!column.fieldName && column.type !== 'url' && column.type !== 'action';
const sortableColumns = columns => columns.map(column => (isValueColumn(column) ? { ...column, sortable: true } : column));
// CIBGLOBALD-5228 - a cell as a column sort compares it: a number, a date dd/mm/yyyy as yyyy-mm-dd, otherwise the text
// (digits inside a text compared as numbers, case ignored); null for an empty cell, always shown last
const SORT_COLLATOR = new Intl.Collator(undefined, { numeric: true, sensitivity: 'base' });
const sortValue = value => {
    const text = valueText(value);
    if (text === '') return null;
    if (/^-?\d+(\.\d+)?$/.test(text)) return Number(text);
    const date = /^(\d{1,2})\/(\d{1,2})\/(\d{4})$/.exec(text);
    return date ? `${date[3]}-${date[2].padStart(2, '0')}-${date[1].padStart(2, '0')}` : text;
};
const compareSortValues = (a, b) => {
    if (typeof a === 'number' && typeof b === 'number') return a - b;
    if (typeof a === 'number' || typeof b === 'number') return typeof a === 'number' ? -1 : 1;
    return SORT_COLLATOR.compare(a, b);
};
// CIBGLOBALD-5228 - Line ID as text on every row and an Open link to the line when it is in Salesforce (a url cell without a
// link shows nothing)
const lineIdColumns = labelField => [
    { label: 'Line_Id__c', fieldName: labelField, type: 'text', initialWidth: 190 },
    { label: '', fieldName: '__lineUrl', type: 'url', initialWidth: 70,
      typeAttributes: { label: { fieldName: '__openLabel' }, target: '_blank', tooltip: 'Open the line' } }
];
// Old Other Products files name the term columns 'DMT_Risk_Line_Term__c <field>'; the tables show them as <field>

// status rules of the load (DMT_BulkImportBatch.planStatus, approved by Diego 2026-11-16)
const STATUS_BY_CODE = { DR: 'Draft', PR: 'Proposal', AP: 'Approval', RC: 'Ready to close', CL: 'Closed', CW: 'Closed' };
// File columns of the fields the validation rule AvoidEditNotDraft blocks outside Draft (DMT_BulkImportBatch.BLOCKED_OUTSIDE_DRAFT);
// Client_Code__c stands for Client__c; Amount__c comes from the old amount column (_changedLineFields)
const BLOCKED_FILE_COLUMNS = ['Name', 'Booking_Geography__c', 'CurrencyIsoCode', 'Start_Date__c', 'DvP_Amount__c', 'FD_Amount__c',
                              'First_Breakclause__c', 'Breakclause_Frequency__c', 'Waiver__c', 'DMT_LastLevelId__c', 'Client_Code__c',
                              'Amount__c'];
const LEGACY_AMOUNT_COLUMN = 'DMT_Risk_Line_Term__c DMT_Amount__c';
// background jobs of the screen. Events (DMT_BulkImportProgress__e, Phase__c set by
// DMT_BulkImportBatch.publishEvent) bring the progress and the row messages; the end of each job is read by polling its
// AsyncApexJob every POLL_MS (DMT_BulkImportController.getJobState), so a lost event never leaves the screen waiting.
const PHASE_PROCESS = 'PROCESS'; // DMT_BulkImportBatch.IMPORT_TYPE_PROCESS
const PHASE_STATUS = 'STATUS';
const POLL_MS = 4000;
const OU_SEARCH_MIN_CHARS = 2; // OU search from this many characters (DMT_BulkImportController.searchOus)
const OU_SEARCH_DELAY_MS = 300; // search after the user stops typing
const EVENT_GRACE_MS = 5000;        // after the job ends, time for its last event to bring the row messages
const POLL_MAX_FAILURES = 5;        // consecutive failed polls before the screen gives up and says so
// CIBGLOBALD-5228 - a job whose state and progress do not change for this long: the screen reads the org and stops
// waiting (a fixed 10 minutes from the start cut loads of hundreds of lines that were still running)
const POLL_STALL_MS = 600000;
const STATUS_JOB_FIND_MS = 60000;   // time for the status job started by a load to appear
const JOB_END_STATES = ['Completed', 'Failed', 'Aborted'];
// marked: Ids of Salesforce records the user removed one by one (that table not loaded)
// lineIds: the lines a loaded table applies to (null = every line of the load)
const emptyChildState = () => ({ fileName: '', fileRows: [], refusedRows: [], sfRows: [], errors: [], marked: [], lineIds: null }); // CIBGLOBALD-5228 - refusedRows

// Fields that belong to DMT_Risk_Line_Term__c (confirmed by deploy errors + prefix convention)
const TERM_COLS = new Set([
    'DMT_RiskLineTermId__c',
    'g_risk_level_clsfn_type__c',
    'g_global_product_family_id__c', 'g_global_product_subfamily_id__c',
    'g_global_product_category_id__c', 'g_gbl_product_subcategory_id__c',
    'g_global_product_id__c',
    'gf_priority_line_id__c', 'gf_group_priority_line_id__c',
    'g_multioperation_ind_type__c', 'g_expert_criteria_risk_type__c',
    'g_amortization_type__c', 'gf_inscol_months_grace_number__c', 'gf_payment_frequency__c'
]);

const EVENT_CHANNEL     = '/event/DMT_BulkImportProgress__e';
// CIBGLOBALD-5228 - 4811 reopen checks run before Process, this many lines at a time (one Apex call per checkpoint)
const REOPEN_CHECK_PARALLEL = 5;
const REOPEN_TOAST_LINES = 10; // lines named in the 'Features that will reopen' toast, then '+N more'
// CIBGLOBALD-5228 - largest load the screen accepts (measured in DMT_TCM_DEV with Diego's PREPRO load, see the ticket
// note): lines in the Lines table, rows per products file, and characters of the Process request (Lightning refuses
// larger requests)
const MAX_LOAD_LINES = 2000;
const MAX_PRODUCT_ROWS = 10000;
const MAX_PROCESS_JSON_CHARS = 3500000;
const MESSAGE_LIST_MAX = 20; // row numbers / line ids listed in a message, then '+N more'
// CIBGLOBALD-5228 - rows a table (Lines, products) draws at first and adds each time it is scrolled to the bottom
// (lightning-datatable draws every row it gets)
const TABLE_PAGE_ROWS = 100;
// CIBGLOBALD-5228 - a new line of the load not in Salesforce after Process whose failed row did not reach the screen
const RESULT_NOT_RECEIVED = 'the line is not in Salesforce and its error message did not reach the screen.';

// CIBGLOBALD-5228 - derived data of the load (products by line, status plans, units, products tables), kept per
// component until the data it was computed from changes (_memo), so a render does not compute it again for every line.
const MEMO = new WeakMap();
// CIBGLOBALD-5228 - the first items of a list for a message, then '+N more'
const listText = (items, max, separator) =>
    items.slice(0, max).join(separator) + (items.length > max ? `${separator}+${items.length - max} more` : '');
// CIBGLOBALD-5228 - DMT_Line__c.Line_Id__c is not case sensitive in Salesforce (abc and ABC are the same line): lines are
// compared by this key
const lineKey = id => String(id || '').trim().toUpperCase();

export default class DmtBulkImport extends LightningElement {

    // SheetJS
    sheetJsLoaded = false;

    // ── Section 1 state ──────────────────────────────────────────────────────
    @track linesState = 'idle'; // idle | ready | error | submitting | processing | done
    linesFileName     = '';
    linesRowCount     = 0;
    @track linesValidationErrors  = [];
    @track linesPreviewColumns    = [];
    linesPreviewRows              = []; // CIBGLOBALD-5228 - every line, replaced on each change (no @track: a deep proxy over hundreds of rows)
    linesRows         = [];
    linesJobId        = '';
    linesTotal        = 0;
    linesProcessed    = 0;
    linesSuccessCount = 0;
    linesErrorCount   = 0;
    @track linesResultErrors      = [];
    linesSubscription = null;
    linesFailedIds    = new Set();
    // CIBGLOBALD-5228 - Lines file rows not loaded because their Line ID is in the file more than once (shown in the table
    // as not saved); the batch message of each failed line after Process (Validation / Status Change cell)
    refusedLineRows   = [];
    _lineErrorById    = new Map();
    // CIBGLOBALD-5228 - per table (lines, rlt, lpi): the status pill that filters it, the text of its search box and the
    // column it is sorted by ({ fieldName, sortDirection }; none = saved rows first, then file order)
    tableFilter = {};
    tableSearch = {};
    tableSort = {};

    // Queried after lines batch completes — shown as a result table with navigation links
    @track linesCreatedRecords = null;

    // Summary shown after enrichment: { newCount, updateCount, noChangeCount }
    @track linesEnrichedStats = null;

    // ── Section 2 state ──────────────────────────────────────────────────────
    pendingTermsFromLines  = [];
    // child tables: per zone (rlt, lpi) the file rows (New) and the Salesforce records of the loaded
    // lines (Will Be Deleted / Kept, computed in _childRowsFor)
    // CIBGLOBALD-5228 - no @track: the state is always replaced (_setChildState), never edited in place, and a deep
    // tracked object made every read of thousands of product rows go through the reactive proxy
    childState = { rlt: emptyChildState(), lpi: emptyChildState() };
    childDragZone = '';

    // ── Line type selection (record type for DMT_Line__c) ────────────────────
    selectedRecordType = 'TreasurySettlement';

    get lineTypeOptions() {
        return [
            { label: 'Line Treasury',          value: 'TreasurySettlement' },
            { label: 'Line (Other Products)',   value: 'OtherProducts'      }
        ];
    }

    // one record type per load: locked once a file or paste is loaded, until Start Over
    get lineTypeLocked() {
        return this.isBusy || !this.linesIsIdle || Object.values(this.childState).some(state => !!state.fileName);
    }

    get lineTypeHelp() {
        return this.lineTypeLocked && !this.isBusy ? 'Click Start Over to change the Line Type.' : null;
    }

    handleLineTypeChange(event) {
        if (this._waitForJob() || this.lineTypeLocked) return;
        this.selectedRecordType = event.detail.value;
    }

    // ── Drag state ───────────────────────────────────────────────────────────
    linesDragging    = false;

    // ── Constant exposed to template ─────────────────────────────────────────
    get hasAccess()       { return hasDMTLineGod; }

    // CIBGLOBALD-5228 - the Lines table shows every line of the load (filtered by its pill and search box), a page at a
    // time (_shownTable)
    get linesTable() {
        const view = this._linesView();
        return { ...this._shownTable('lines', view.rows, view.total), pills: view.pills, ...this._sortState('lines') };
    }

    // CIBGLOBALD-5228 - the Lines table columns, each value column sortable by a click on its header
    get linesTableColumns() {
        return this._memo('lines-columns', [this.linesPreviewColumns], () => sortableColumns(this.linesPreviewColumns));
    }

    /**
     * CIBGLOBALD-5228 - the Lines table as the screen shows it: every line of the load plus the Lines file rows not loaded
     * (refusedLineRows), each with its Status word (_lineLabel) and file row number, filtered by the selected pill and the
     * search box (any column) and in the order of _tableView. pills = one per Status word with its count.
     */
    _linesView() {
        return this._memo('lines-view',
            [this.linesPreviewRows, this.refusedLineRows, this.linesState, this.linesPreviewColumns,
             this.tableFilter.lines, this.tableSearch.lines, this.tableSort.lines],
            () => {
                const done = this.linesIsDone;
                const rows = [...this.linesPreviewRows, ...this._refusedLineFlatRows()].map(row => {
                    const label = this._lineLabel(row, done);
                    return { ...row, __statusLabel: label, __statusClass: label in LABEL_TEXT_CLASS ? LABEL_TEXT_CLASS[label] : 'slds-text-color_error',
                             __openLabel: row.__lineUrl ? 'Open' : '' };
                });
                return this._tableView('lines', rows, done ? LINE_LABELS_AFTER : LINE_LABELS_BEFORE, this.linesPreviewColumns);
            });
    }

    // CIBGLOBALD-5228 - the Status word of a Lines table row (internal status: New, Will Update, No Changes, Created,
    // Updated, Failed, Refused). __existed = the line was in Salesforce before the load.
    _lineLabel(row, done) {
        if (row.__status === 'Refused' || row.__status === 'Failed' || (!done && row.__notSaved)) {
            if (done && row.__existed === undefined) return 'Not Saved'; // Salesforce could not be read: new or existing unknown
            if (done) return row.__existed ? 'Not Updated' : 'Not Created';
            return row.__existed ? 'Will Not Be Updated' : 'Will Not Be Created';
        }
        return row.__status || '';
    }

    /**
     * CIBGLOBALD-5228 - one table as shown (Lines, Risk Line Terms, Line Product Items): the pills of labels (each with its
     * count, selected = filtering), the rows of the selected pill with the search box text in any value column of columns
     * (Status and Reason included). Order: by the column the user sorted by (tableSort, empty cells last, ties in the
     * default order); by default the saved rows first, then by line and file row as they come. total = every row.
     */
    _tableView(key, rows, labels, columns) {
        const counts = {};
        rows.forEach(r => { counts[r.__statusLabel] = (counts[r.__statusLabel] || 0) + 1; });
        // CIBGLOBALD-5228 - the Lines table also has the With warnings pill: the rows saved with a warning (__warning)
        const withWarnings = key === 'lines';
        const warningCount = withWarnings ? rows.filter(r => r.__warning).length : 0;
        const filter = this.tableFilter[key];
        // a pill of the words before Process does not filter after it (the words change at Process)
        const selected = (withWarnings && filter === WARNING_PILL) || labels.includes(filter) || counts[filter] ? filter : ''; // CIBGLOBALD-5228
        const search = (this.tableSearch[key] || '').trim().toUpperCase();
        const searchFields = columns.filter(isValueColumn).map(column => column.fieldName); // CIBGLOBALD-5228
        let shown = rows
            .map((row, idx) => ({ row, idx, notSaved: NOT_SAVED_LABELS.has(row.__statusLabel) ? 1 : 0 }))
            .sort((a, b) => a.notSaved - b.notSaved || a.idx - b.idx)
            .map(x => x.row)
            .filter(row => !selected || (selected === WARNING_PILL ? row.__warning : row.__statusLabel === selected)) // CIBGLOBALD-5228
            .filter(row => !search || searchFields.some(field => valueText(row[field]).toUpperCase().includes(search))); // CIBGLOBALD-5228
        // CIBGLOBALD-5228 - the column the user sorted by: each cell read once, empty cells last in both directions
        const sort = this.tableSort[key];
        if (sort && sort.fieldName) {
            const direction = sort.sortDirection === 'desc' ? -1 : 1;
            shown = shown
                .map((row, pos) => ({ row, pos, value: sortValue(row[sort.fieldName]) }))
                .sort((a, b) => {
                    if (a.value === null || b.value === null) return (a.value === null) - (b.value === null) || a.pos - b.pos;
                    return direction * compareSortValues(a.value, b.value) || a.pos - b.pos;
                })
                .map(x => x.row);
        }
        const allLabels = [...labels, ...Object.keys(counts).filter(label => label && !labels.includes(label))];
        const pillClass = (label, count, colour) => `status-pill ${colour}`
            + (label === selected ? ' status-pill_selected' : '') + (count ? '' : ' status-pill_empty'); // CIBGLOBALD-5228
        const pills = allLabels.map(label => ({
            label,
            count: counts[label] || 0,
            className: pillClass(label, counts[label] || 0, LABEL_PILL_CLASS[label] || 'status-badge-delete') // CIBGLOBALD-5228
        }));
        if (withWarnings) pills.push({ label: WARNING_PILL, count: warningCount, className: pillClass(WARNING_PILL, warningCount, 'status-badge-warning') }); // CIBGLOBALD-5228
        return { rows: shown, total: rows.length, pills };
    }

    // CIBGLOBALD-5228 - a status pill: filters its table by that status, a second click shows every row again
    handlePillClick(event) {
        const { zone, label } = event.currentTarget.dataset;
        this.tableFilter = { ...this.tableFilter, [zone]: this.tableFilter[zone] === label ? '' : label };
        this._tableShownRows = { ...this._tableShownRows, [zone]: TABLE_PAGE_ROWS };
    }

    // CIBGLOBALD-5228 - a column header clicked (data-zone lines, rlt or lpi): the whole table sorted by that column, a
    // second click on it reverses the order (lightning-datatable sends the new direction); the first page shown again
    handleTableSort(event) {
        const zone = event.target.dataset.zone;
        const { fieldName, sortDirection } = event.detail;
        this.tableSort = { ...this.tableSort, [zone]: { fieldName, sortDirection } };
        this._tableShownRows = { ...this._tableShownRows, [zone]: TABLE_PAGE_ROWS };
    }

    // CIBGLOBALD-5228 - the sorted-by column and direction a datatable shows in its header
    _sortState(zone) {
        const sort = this.tableSort[zone] || {};
        return { sortedBy: sort.fieldName || '', sortedDirection: sort.sortDirection || 'asc' };
    }

    // CIBGLOBALD-5228 - the search box of a table (any column), applied after the user stops typing
    handleTableSearch(event) {
        const zone = event.target.dataset.zone;
        const text = event.target.value || '';
        this._searchTimers = this._searchTimers || {};
        clearTimeout(this._searchTimers[zone]);
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        this._searchTimers[zone] = setTimeout(() => {
            this.tableSearch = { ...this.tableSearch, [zone]: text };
            this._tableShownRows = { ...this._tableShownRows, [zone]: TABLE_PAGE_ROWS };
        }, SEARCH_DELAY_MS);
    }

    // CIBGLOBALD-5228 - the Lines file rows not loaded (duplicate Line ID) as Lines table rows, with their file values
    _refusedLineFlatRows() {
        return this.refusedLineRows.map((row, index) => {
            const key = lineKey(row['Line_Id__c']);
            const sfId = this._sfIdByKey ? this._sfIdByKey.get(key) : null;
            const flat = { __previewKey: `refused-${index}`, __row: row.__rowIndex, __status: 'Refused',
                           __existed: !!(this._sfLineCountByKey && this._sfLineCountByKey.get(key)),
                           __lineUrl: sfId ? recordUrl(sfId) : null,
                           __statusPlan: row.__reason, __statusPlanIcon: 'utility:error', __statusPlanClass: 'slds-text-color_error' };
            Object.keys(row).forEach(k => { if (!k.startsWith('__')) flat[this._safeKey(k)] = row[k] || ''; });
            return flat;
        });
    }

    get linesPreviewLabel() {
        return this.linesTable.rowsLabel; // CIBGLOBALD-5228
    }

    // ── Created-records result table columns ─────────────────────────────────

    get linesCreatedColumns() {
        return [
            { label: 'Line ID', fieldName: 'lineUrl', type: 'url',
              typeAttributes: { label: { fieldName: 'Line_Id__c' }, target: '_blank' }, initialWidth: 180 },
            { label: 'Name', fieldName: 'Name', type: 'text', initialWidth: 220 },
            { label: 'Status', fieldName: 'Status__c', type: 'text', initialWidth: 100 },
            { label: 'Currency', fieldName: 'CurrencyIsoCode', type: 'text', initialWidth: 90 },
            { label: 'Geography', fieldName: 'Booking_Geography__c', type: 'text', initialWidth: 100 }
        ];
    }

    // ── Lifecycle ─────────────────────────────────────────────────────────────

    connectedCallback() {
        loadScript(this, SHEETJS)
            .then(() => { this.sheetJsLoaded = true; })
            .catch(e => console.error('SheetJS failed to load', e));

        onError(err => console.error('EmpApi error', err));

        this._pasteHandler = (event) => {
            const active = document.activeElement;
            if (active && (active.tagName === 'INPUT' || active.tagName === 'TEXTAREA' || active.isContentEditable)) return;
            // nothing new is loaded while a job runs on the lines
            if (this._waitForJob() || this._loadClosed()) return; // CIBGLOBALD-5228
            const text = event.clipboardData && event.clipboardData.getData('text');
            if (text) this._processPastedText(text);
        };
        document.addEventListener('paste', this._pasteHandler);
    }

    disconnectedCallback() {
        this._unsubscribe(this.linesSubscription);
        this._endAllWatches();
        document.removeEventListener('paste', this._pasteHandler);
    }

    // ── State getters ─────────────────────────────────────────────────────────

    get linesIsIdle()               { return this.linesState === 'idle'; }
    // Include processing states so the table stays visible during and after batch
    get linesHasFile()              { return ['ready', 'error', 'submitting', 'processing', 'done'].includes(this.linesState); }
    get linesHasValidationErrors()  { return this.linesState === 'error' && this.linesValidationErrors.length > 0; }
    get linesShowPreview()          { return ['ready', 'submitting', 'processing', 'done'].includes(this.linesState); }
    get linesIsProcessing()         { return ['submitting', 'processing'].includes(this.linesState); }
    get linesShowSubmit()           { return ['ready', 'error', 'done'].includes(this.linesState); }
    get linesIsDone()               { return this.linesState === 'done'; }
    // Disabled when not ready OR when every row is already "No Changes"
    get linesProgress()             { return this.linesTotal > 0 ? Math.round(this.linesProcessed / this.linesTotal * 100) : 0; }
    // CIBGLOBALD-5228 - nothing is loaded while a job runs, nor after Process (Start Over starts a new load)
    get loadDisabled()              { return this.isBusy || this.linesIsDone; }
    get linesDropZoneClass()  {
        return 'drop-zone' +
            (this.linesDragging  ? ' drop-zone_active'  : '') +
            (this.linesRows.length > 0 ? ' drop-zone_compact' : '') +
            (this.loadDisabled ? ' drop-zone_disabled' : ''); // CIBGLOBALD-5228
    }
    get linesDropZoneText()   {
        if (this.linesIsDone) return `${this.linesRowCount} lines processed. Click Start Over to load new files.`; // CIBGLOBALD-5228
        return this.linesRows.length > 0
            ? `${this.linesRowCount} rows loaded. Drop a file on this section or paste (Ctrl+V) to add / update lines`
            : 'Drop Lines XLSX or CSV here, or paste with Ctrl+V';
    }

    // CIBGLOBALD-5228 - true (with a toast) when a file or paste comes after Process: only Start Over loads again
    _loadClosed() {
        if (!this.linesIsDone) return false;
        this._toast('The load is processed', 'Click Start Over to load new files.', 'info');
        return true;
    }
    get hasLinesCreatedRecords()    { return this.linesCreatedRecords && this.linesCreatedRecords.length > 0; }
    get hasLinesEnrichedStats()     { return this.linesEnrichedStats !== null; }

    // Update Line Status is offered once the lines were submitted, or when every line is already No Changes
    get step2Enabled() {
        // with a loaded table the button shows; updateLineStatusDisabled decides when it can be clicked
        const loaded = this.linesRows.length > 0 && this.linesState === 'ready';
        return (this.linesState === 'done' && (this.linesSuccessCount > 0 || this._loadJobCompleted)) || loaded;
    }

    // ── Child tables (Risk Line Terms, Line Product Items) ──

    get isTreasury()        { return this.selectedRecordType === 'TreasurySettlement'; }
    // The child zones open once the Lines table has rows: child rows are accepted only for those lines
    get childrenEnabled()   { return this.linesRows.length > 0; }
    get childrenDisabled()  { return !this.childrenEnabled; }
    get childCardClass()    { return 'slds-card' + (this.childrenEnabled ? '' : ' section-disabled'); }

    // One entry per visible zone, rendered with for:each (Line Product Items only for Treasury lines)
    get childSections() {
        return Object.keys(CHILD_ZONES)
            .filter(zone => zone !== 'lpi' || this.isTreasury)
            .map(zone => {
                const state = this.childState[zone];
                const table = this._childTable(zone); // CIBGLOBALD-5228
                const view = this._childView(zone); // CIBGLOBALD-5228
                const label = CHILD_ZONES[zone].label;
                const fileRowCount = state.fileRows.length + (state.refusedRows || []).length; // CIBGLOBALD-5228
                let dropZoneText = fileRowCount > 0
                    ? `${state.fileName}: ${fileRowCount} rows. Drop another ${label} file on this section or paste (Ctrl+V) to replace them`
                    : `Drop ${label} XLSX or CSV here, or paste with Ctrl+V`;
                if (this.linesIsDone) dropZoneText = 'Processed. Click Start Over to load new files.'; // CIBGLOBALD-5228
                return {
                    key: zone,
                    label,
                    dropZoneClass: 'drop-zone drop-zone_compact' + (this.childDragZone === zone ? ' drop-zone_active' : '') + (this.loadDisabled ? ' drop-zone_disabled' : ''), // CIBGLOBALD-5228
                    dropZoneText,
                    // CIBGLOBALD-5228 - file errors only (wrong columns, too many rows); a row not loaded is a table row
                    hasErrors: state.errors.length > 0,
                    errors: state.errors,
                    hasRows: table.hasRows,
                    columns: table.columns,
                    pills: view.pills, // CIBGLOBALD-5228
                    ...this._sortState(zone), // CIBGLOBALD-5228
                    ...this._shownTable(zone, view.rows, view.total) // CIBGLOBALD-5228
                };
            });
    }

    /**
     * CIBGLOBALD-5228 - the rows a table draws (key lines, rlt or lpi): the first _tableShownRows[key] rows (TABLE_PAGE_ROWS
     * at first), more each time the table is scrolled to the bottom (handleTableLoadMore). The counts are for every row.
     */
    _shownTable(key, allRows, tableTotal) {
        const limit = this._tableShownRows[key] || TABLE_PAGE_ROWS;
        return this._memo(`shown-${key}`, [allRows, limit, tableTotal], () => {
            const rows = allRows.length > limit ? allRows.slice(0, limit) : allRows;
            const moreRows = rows.length < allRows.length;
            // the rows the pill and search box let through, of every row of the table
            const filtered = tableTotal !== undefined && allRows.length < tableTotal ? ` (filtered from ${tableTotal})` : '';
            return {
                rows,
                moreRows,
                tableWrapperClass: 'preview-table-wrapper' + (moreRows ? ' preview-table-wrapper_paged' : ''),
                rowsLabel: moreRows ? `Showing ${rows.length} of ${allRows.length} rows${filtered}. Scroll the table to see more.`
                    : `Showing all ${allRows.length} rows${filtered}`
            };
        });
    }

    // CIBGLOBALD-5228 - a table scrolled to the bottom (data-zone lines, rlt or lpi): the next TABLE_PAGE_ROWS rows
    handleTableLoadMore(event) {
        const key = event.target.dataset.zone;
        const total = key === 'lines' ? this._linesView().rows.length : this._childView(key).rows.length;
        const shown = this._tableShownRows[key] || TABLE_PAGE_ROWS;
        if (shown >= total) return;
        this._tableShownRows = { ...this._tableShownRows, [key]: Math.min(shown + TABLE_PAGE_ROWS, total) };
    }

    /**
     * CIBGLOBALD-5228 - the products table of a zone (rows, columns, counts), computed once per change of the data it
     * shows; the datatable then gets the same rows on every render and does not draw them again.
     */
    _childTable(zone) {
        return this._memo(`table-${zone}`,
            [this.childState[zone], this.linesRows, this.linesState, this.selectedRecordType, this._processedChildren, this.linesFailedIds,
             this.linesPreviewRows, this._lineErrorById], // CIBGLOBALD-5228 - the lines not saved and their links
            () => {
                const rows = this._childRowsFor(zone);
                return {
                    hasRows: rows.length > 0,
                    columns: sortableColumns(this._childColumns(zone, rows)), // CIBGLOBALD-5228
                    rows: this._childDisplayRows(zone, rows) // CIBGLOBALD-5228
                };
            });
    }

    // CIBGLOBALD-5228 - the products table of a zone as shown: filtered by its pill and search box (any column), sorted
    // by the column the user clicked
    _childView(zone) {
        const table = this._childTable(zone);
        return this._memo(`view-${zone}`, [table, this.linesState, this.tableFilter[zone], this.tableSearch[zone], this.tableSort[zone]],
            () => this._tableView(zone, table.rows, this.linesIsDone ? PRODUCT_LABELS_AFTER : PRODUCT_LABELS_BEFORE, table.columns));
    }

    /**
     * CIBGLOBALD-5228 - by Line ID, why a line will not be saved at Process (its Validation / Status Change cell) or, after
     * Process, why it was not saved (the batch message): its product rows are not created and its records not deleted.
     */
    _lineProblems() {
        return this._memo('line-problems', [this.linesPreviewRows, this.linesState, this.linesFailedIds, this._lineErrorById], () => {
            const problems = new Map();
            if (this.linesIsDone) {
                this.linesFailedIds.forEach(lineId => problems.set(lineId,
                    `Line ${lineId} was not saved: ${this._lineErrorById.get(lineId) || RESULT_NOT_RECEIVED}`));
            } else {
                this.linesPreviewRows.filter(r => r.__notSaved)
                    .forEach(r => problems.set(r['Line_Id__c'], `Line ${r['Line_Id__c']} will not be saved: ${r.__notSavedReason}`));
            }
            return problems;
        });
    }

    /**
     * CIBGLOBALD-5228 - the value of compute(), computed again only when one of deps is not the same object or value as
     * last time. The screen replaces its data on every change and never edits it in place, so the same object means the
     * same data.
     */
    _memo(name, deps, compute) {
        let cache = MEMO.get(this);
        if (!cache) {
            cache = new Map();
            MEMO.set(this, cache);
        }
        const entry = cache.get(name);
        if (entry && entry.deps.length === deps.length && entry.deps.every((dep, i) => dep === deps[i])) return entry.value;
        const value = compute();
        cache.set(name, { deps, value });
        return value;
    }

    /**
     * CIBGLOBALD-5228 - File rows (New) plus the Salesforce records of the loaded lines: Will Be Deleted when that table is loaded (it
     * replaces the records of every line of the load, _zoneLoaded), Kept when it is not. After Process only the lines
     * that failed keep their file rows (Not Created). Sorted by line, file rows first, then the file rows not loaded.
     */
    _childRowsFor(zone) {
        const state   = this.childState[zone];
        // only the records of the lines still in the load
        const loadedLines = new Set(this.linesRows.map(r => r['Line_Id__c']));
        let rows;
        if (this.linesIsDone) {
            // CIBGLOBALD-5228 - after Process: the records of the lines whose products the load replaced were created by
            // it, the records it deleted come from the copy taken at Process, the others are Kept; the file rows left are
            // those of the lines not saved (Not Created)
            const created = this._showChildResult ? this._savedReplacedLines(zone) : new Set();
            const sfRows = state.sfRows.filter(r => loadedLines.has(r.__lineId))
                .map(r => ({ ...r, __status: created.has(r.__lineId) ? CHILD_STATUS_CREATED : CHILD_STATUS_KEPT, __marked: false }));
            const deleted = this._deletedChildRows(zone)
                .map(r => ({ ...r, __key: `deleted-${r.__key}`, __status: CHILD_STATUS_DELETED, __marked: false }));
            rows = [...state.fileRows, ...sfRows, ...deleted];
        } else {
            // requirement point 2 (Diego, 2026-11-13): a loaded table replaces the records of every line of
            // the load, also the lines without rows in it
            const covered = this._zoneLoaded(zone)
                ? new Set(this.linesRows.map(r => r['Line_Id__c']).filter(lineId => this._zoneCovers(zone, lineId)))
                : new Set(state.fileRows.map(r => r.__lineId));
            // a record removed one by one shows Will Be Deleted with Restore (__marked)
            const marked  = new Set(state.marked || []);
            const sfRows  = state.sfRows.filter(r => loadedLines.has(r.__lineId)).map(r => {
                if (covered.has(r.__lineId)) return { ...r, __status: CHILD_STATUS_DELETE, __marked: false };
                if (marked.has(r.__sfId))    return { ...r, __status: CHILD_STATUS_DELETE, __marked: true };
                return { ...r, __status: CHILD_STATUS_KEPT, __marked: false };
            });
            rows = [...state.fileRows, ...sfRows];
        }
        const sorted = rows
            .map((r, idx) => ({ r, idx }))
            .sort((a, b) => a.r.__lineId.localeCompare(b.r.__lineId) || a.idx - b.idx)
            .map(x => x.r);
        return [...sorted, ...(state.refusedRows || [])]; // CIBGLOBALD-5228 - the file rows not loaded, in file order
    }

    _childColumns(zone, rows) {
        const fields = [...CHILD_ZONES[zone].displayFields];
        rows.forEach(r => Object.keys(r).forEach(k => { if (!k.startsWith('__') && !fields.includes(k)) fields.push(k); }));
        return [
            // CIBGLOBALD-5228 - file row, Status word, why the row is not created (or the record not deleted), Line ID as a
            // link to the line when it is in Salesforce
            ROW_COLUMN,
            { label: 'Status', fieldName: '__statusLabel', type: 'text', initialWidth: 160,
              cellAttributes: { class: { fieldName: '__statusClass' } } },
            { label: 'Reason', fieldName: '__reason', type: 'text', initialWidth: 320, wrapText: true,
              cellAttributes: { class: 'slds-text-color_error' } },
            ...lineIdColumns('__lineId'),
            ...fields.map(f => ({ label: f, fieldName: this._safeKey(f), type: 'text', initialWidth: 160 })),
            { type: 'action', typeAttributes: { rowActions: this._childRowActions } }
        ];
    }

    /**
     * CIBGLOBALD-5228 - the Status word and the reason of a products row. Before Process: a file row is New, or Will Not
     * Be Created when it has a wrong value itself (bulkImportRules.productRowError) or its line will not be saved; a record
     * a loaded file replaces is Will Be Deleted, or Kept when its line will not be saved. After Process: a file row left
     * (its line was not saved) is Not Created. A file row not loaded (Refused) is Will Not Be Created / Not Created.
     */
    _childStatus(zone, row, problems, rules, done) {
        const problem = problems.get(row.__lineId);
        if (row.__status === CHILD_STATUS_REFUSED) {
            return { label: done ? 'Not Created' : 'Will Not Be Created', reason: row.__reason };
        }
        if (row.__status === CHILD_STATUS_NEW) {
            const own = productRowError(zone, row, rules);
            if (done) return { label: 'Not Created', reason: own ? own.message : (problem || '') };
            if (own || problem) return { label: 'Will Not Be Created', reason: own ? own.message : problem };
            return { label: CHILD_STATUS_NEW, reason: '' };
        }
        if (row.__status === CHILD_STATUS_DELETE && problem) {
            return { label: CHILD_STATUS_KEPT, reason: `Not deleted: ${problem}` };
        }
        return { label: row.__status, reason: '' };
    }

    _childDisplayRows(zone, rows) {
        // CIBGLOBALD-5228 - Status word and reason of each row, link of its line
        const done = this.linesIsDone;
        const problems = this._lineProblems();
        const rules = this._statusContext ? this._statusContext.fileValueRules : null;
        const urlByLine = new Map(this.linesPreviewRows.filter(r => r.__lineUrl).map(r => [r['Line_Id__c'], r.__lineUrl]));
        return rows.map(r => {
            const { label, reason } = this._childStatus(zone, r, problems, rules, done);
            const flat = { __key: r.__key, __lineId: r.__lineId, __status: r.__status, __statusLabel: label, // CIBGLOBALD-5228
                           __statusClass: label in LABEL_TEXT_CLASS ? LABEL_TEXT_CLASS[label] : 'slds-text-color_error', // CIBGLOBALD-5228
                           __reason: reason || '', __row: r.__rowIndex ? String(r.__rowIndex) : '', // CIBGLOBALD-5228
                           __lineUrl: urlByLine.get(r.__lineId) || null, __openLabel: urlByLine.get(r.__lineId) ? 'Open' : '', // CIBGLOBALD-5228
                           __marked: !!r.__marked };
            Object.keys(r).forEach(k => {
                if (k.startsWith('__')) return;
                const v = r[k];
                flat[this._safeKey(k)] = (v === null || v === undefined) ? '' : String(v);
            });
            return flat;
        });
    }

    // a Salesforce record removed one by one (marked) or put back
    _setMarked(zone, recordId, on) {
        const marked = (this.childState[zone].marked || []).filter(id => id !== recordId);
        if (on) marked.push(recordId);
        this._setChildState(zone, { marked });
    }

    // Ids removed one by one, by line (none when the table is loaded: it replaces everything)
    _markedByLine(zone) {
        return this._zoneIndex(zone).markedByLine; // CIBGLOBALD-5228
    }

    /**
     * CIBGLOBALD-5228 - a products table indexed by line, once per change of that table (or of the load state and line
     * type, which decide whether the loaded table applies): fileRowsByLine = its file rows as Process sends them,
     * sfRowsByLine = the Salesforce records, markedByLine = Ids of the records removed one by one. Every line used to scan
     * every row of the table, several times per render.
     */
    _zoneIndex(zone) {
        const state = this.childState[zone];
        return this._memo(`zone-${zone}`, [state, this.linesState, this.selectedRecordType], () => {
            const group = (rows, value) => {
                const byLine = new Map();
                rows.forEach(r => {
                    if (!byLine.has(r.__lineId)) byLine.set(r.__lineId, []);
                    byLine.get(r.__lineId).push(value(r));
                });
                return byLine;
            };
            const fileRowsByLine = group(state.fileRows, r => this._cleanRow(r));
            const sfRowsByLine   = group(state.sfRows, r => r);
            const marked = new Set(state.marked || []);
            // a line the loaded table applies to has all its records replaced
            const markedRows = zone === 'lpi' && !this.isTreasury ? []
                : state.sfRows.filter(r => marked.has(r.__sfId) && !this._zoneCovers(zone, r.__lineId));
            return { fileRowsByLine, sfRowsByLine, markedByLine: group(markedRows, r => r.__sfId) };
        });
    }

    // result of the last Process for the child tables: per zone the lines whose products were replaced
    // and how many Salesforce records they had (deleted). Cleared when a new file is loaded.
    get _showChildResult() { return this.linesIsDone && !!this._processedChildren; }

    _savedReplacedLines(zone) {
        const result = this._processedChildren && this._processedChildren[zone];
        if (!result) return new Set();
        return new Set([...result.lines].filter(lineId => !this.linesFailedIds.has(lineId)));
    }

    // CIBGLOBALD-5228 - after Process: the Salesforce records the load deleted (copied at Process), of the lines saved
    _deletedChildRows(zone) {
        if (!this._showChildResult) return [];
        return this._processedChildren[zone].deletedRows.filter(r => !this.linesFailedIds.has(r.__lineId));
    }

    // at Process: the lines each zone replaces and their Salesforce records (to be deleted)
    _snapshotChildChanges(units) {
        const processedChildren = {}; // CIBGLOBALD-5228 - assigned once filled (_childTable compares the object)
        ['rlt', 'lpi'].forEach(zone => {
            const lines = new Set(units.filter(u => u[zone]).map(u => u.line['Line_Id__c']));
            // CIBGLOBALD-5228 - the records themselves (shown as Deleted after Process): those of the lines the zone
            // replaces and the records removed one by one
            const removedIds = new Set(units.flatMap(u => u[zone + 'Delete'] || []));
            const deletedRows = this.childState[zone].sfRows.filter(r => lines.has(r.__lineId) || removedIds.has(r.__sfId));
            processedChildren[zone] = { lines, deletedRows }; // CIBGLOBALD-5228
        });
        this._processedChildren = processedChildren; // CIBGLOBALD-5228
    }

    // File rows can be removed; a Kept Salesforce record can be removed one by one (before Process) and put back with
    // Restore; records a loaded table replaces cannot
    _childRowActions = (row, doneCallback) => {
        if (row.__marked) {
            doneCallback([{ label: 'Restore', name: 'restore' }]);
            return;
        }
        // CIBGLOBALD-5228 - only before Process (no retry after it: Start Over)
        const removable = this.linesState === 'ready' && (row.__status === CHILD_STATUS_NEW || row.__status === CHILD_STATUS_KEPT);
        doneCallback([{ label: 'Remove row', name: 'remove', disabled: !removable }]);
    };

    handleChildRowAction(event) {
        if (this._waitForJob() || this.linesState !== 'ready') return; // CIBGLOBALD-5228
        const zone  = event.target.dataset.zone;
        const key   = event.detail.row.__key;
        // a Salesforce record removed one by one (Kept -> Will Be Deleted) and Restore
        if (event.detail.action.name === 'restore') {
            this._setMarked(zone, key, false);
            return;
        }
        if (event.detail.action.name !== 'remove') return;
        if (event.detail.row.__status === CHILD_STATUS_KEPT) {
            this._setMarked(zone, key, true);
            this._showUndo(`${CHILD_ZONES[zone].label} record of line ${event.detail.row.__lineId} will be deleted.`,
                () => this._setMarked(zone, key, false));
            return;
        }
        const state = this.childState[zone];
        // the removed row can be put back for 5 seconds (Undo)
        const index = state.fileRows.findIndex(r => r.__key === key);
        if (index < 0) return;
        const removed = state.fileRows[index];
        this._setChildState(zone, { fileRows: state.fileRows.filter(r => r.__key !== key) });
        this._showUndo(`${CHILD_ZONES[zone].label} row of line ${removed.__lineId} removed.`, () => {
            const rows = [...this.childState[zone].fileRows];
            rows.splice(Math.min(index, rows.length), 0, removed);
            this._setChildState(zone, { fileRows: rows });
        });
    }

    // ── Remove a line before Process (with its product rows of the files), Undo for 5 seconds ──────

    _lineRowActions = (row, doneCallback) => {
        doneCallback([{ label: 'Remove row', name: 'remove', disabled: this.linesState !== 'ready' || row.__status === 'Refused' }]); // CIBGLOBALD-5228
    };

    handleLineRowAction(event) {
        if (this._waitForJob()) return;
        if (event.detail.action.name !== 'remove' || this.linesState !== 'ready') return;
        const lineId = event.detail.row['Line_Id__c'];
        const index  = this.linesRows.findIndex(r => r['Line_Id__c'] === lineId);
        if (index < 0) return;
        const removedLine = this.linesRows[index];
        const removedChildren = {};
        ['rlt', 'lpi'].forEach(zone => {
            removedChildren[zone] = this.childState[zone].fileRows.filter(r => r.__lineId === lineId);
            if (removedChildren[zone].length > 0) {
                this._setChildState(zone, { fileRows: this.childState[zone].fileRows.filter(r => r.__lineId !== lineId) });
            }
        });
        this._setLineRows(this.linesRows.filter((r, i) => i !== index));
        const childCount = removedChildren.rlt.length + removedChildren.lpi.length;
        this._showUndo(`Line ${lineId} removed${childCount > 0 ? ` with its ${childCount} product row(s) of the files` : ''}.`, () => {
            const rows = [...this.linesRows];
            rows.splice(Math.min(index, rows.length), 0, removedLine);
            this._setLineRows(rows);
            ['rlt', 'lpi'].forEach(zone => {
                if (removedChildren[zone].length > 0) {
                    this._setChildState(zone, { fileRows: [...this.childState[zone].fileRows, ...removedChildren[zone]] });
                }
            });
        });
    }

    // The Lines table after a remove / undo: same comparison with Salesforce, nothing queried again
    _setLineRows(rows) {
        this.linesRows = rows;
        this.linesRowCount = rows.length;
        if (this._sfLinesById) {
            this._applyLineEnrichment(rows, [...this._sfLinesById.values()]);
        } else {
            const ids = new Set(rows.map(r => r['Line_Id__c']));
            this.linesPreviewRows = this.linesPreviewRows.filter(p => ids.has(p['Line_Id__c']));
        }
    }

    // A bar at the bottom of the screen with the message and Undo; it closes after 5 seconds
    undoNotice = null;

    _showUndo(message, undo) {
        clearTimeout(this._undoTimer);
        this.undoNotice = { message };
        this._undoAction = undo;
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        this._undoTimer = setTimeout(() => { this.undoNotice = null; this._undoAction = null; }, 5000);
    }

    handleUndo() {
        if (this.isBusy) return;
        clearTimeout(this._undoTimer);
        const undo = this._undoAction;
        this.undoNotice = null;
        this._undoAction = null;
        if (undo) undo();
    }

    _setChildState(zone, changes) {
        this.childState = { ...this.childState, [zone]: { ...this.childState[zone], ...changes } };
        // the products change the Status Change cells (products total, Ready to close recheck)
        if (this.linesPreviewRows && this.linesPreviewRows.length > 0) this._refreshStatusCells();
    }

    _resetChildren() {
        this.childState = { rlt: emptyChildState(), lpi: emptyChildState() };
    }

    openChildFilePicker(event) {
        if (this._waitForJob() || this._loadClosed()) return; // CIBGLOBALD-5228
        const zone = event.target.dataset.zone;
        this.template.querySelector(`input[data-zone="${zone}"]`).click();
    }

    handleChildFileInputChange(event) {
        const file = event.target.files[0];
        if (file) this._processFile(file, event.target.dataset.zone);
        event.target.value = '';
    }

    handleChildDragOver(event) {
        event.preventDefault();
        const zone = event.currentTarget.dataset.zone;
        if (this.childDragZone !== zone) this.childDragZone = zone; // dragover fires continuously: re-render only on change
    }

    handleChildDragLeave() {
        this.childDragZone = '';
    }

    handleChildFileDrop(event) {
        event.preventDefault();
        this.childDragZone = ''; // CIBGLOBALD-5228 - also when the drop is refused
        if (this._waitForJob() || this._loadClosed()) return; // CIBGLOBALD-5228
        const file = event.dataTransfer.files[0];
        if (file) this._processFile(file, event.currentTarget.dataset.zone);
    }

    /**
     * File type from its columns: 'lines', 'rlt', 'lpi' or null. The old Other Products Lines file carries term columns
     * too and is recognised by gf_cutoff_date.
     */
    _detectFileType(headers) {
        const set = new Set(headers);
        if (set.has('gf_cutoff_date')) return 'lines';
        if (CHILD_ZONES.lpi.fingerprint.some(c => set.has(c))) return 'lpi';
        if (CHILD_ZONES.rlt.fingerprint.some(c => set.has(c))) return 'rlt';
        if (set.has('Line_Id__c')) return 'lines';
        return null;
    }

    _zoneLabel(zone) {
        return zone === 'lines' ? 'Lines' : CHILD_ZONES[zone].label;
    }

    /**
     * Sends parsed rows to the zone they belong to. A file dropped in another zone than its columns say asks first
     * (LightningConfirm) and, on OK, loads where it belongs.
     */
    async _routeParsedRows(rows, fileName, zone) {
        if (rows.length === 0) {
            this._zoneErrors(zone, [{ key: 'empty', message: 'The file contains no data rows.' }]);
            return;
        }
        const detected = this._detectFileType(Object.keys(rows[0]).filter(k => k !== '__rowIndex'));
        let target = zone;
        if (detected && detected !== zone) {
            const confirmed = await LightningConfirm.open({
                label: 'Wrong drop zone',
                message: `${fileName} looks like a ${this._zoneLabel(detected)} file, not a ${this._zoneLabel(zone)} file. Load it as ${this._zoneLabel(detected)}?`,
                theme: 'warning'
            });
            if (!confirmed) return;
            target = detected;
        }
        if (target === 'lines') this._onRowsParsed(rows, fileName, 'lines');
        else this._loadChildFile(target, rows, fileName);
    }

    _zoneErrors(zone, errors) {
        if (zone === 'lines') this._setValidationErrors('lines', errors);
        else this._setChildState(zone, { errors });
    }

    /**
     * A child file replaces that table's file rows. Rows without a line id, or for a line that is not in the Lines
     * table, are rejected and listed.
     */
    _loadChildFile(zone, rows, fileName) {
        this._processedChildren = null; // a new load: no Created / Deleted result
        this._processedPlans = null;
        const conf = CHILD_ZONES[zone];
        if (zone === 'lpi' && !this.isTreasury) {
            this._toast('Line Product Items not loaded', 'Line Product Items are only loaded for Treasury lines. Select Line Treasury as Line Type.');
            return;
        }
        if (!this.childrenEnabled) {
            this._toast(`${conf.label} not loaded`, 'Load the Lines file first: child rows are accepted only for the lines in the Lines table.');
            return;
        }
        // CIBGLOBALD-5228 - largest products file of a load: a bigger file is not loaded (the table keeps what it had)
        if (rows.length > MAX_PRODUCT_ROWS) {
            this._setChildState(zone, { errors: [{ key: 'max-rows',
                message: `${fileName} has ${rows.length} rows. The maximum is ${MAX_PRODUCT_ROWS} ${conf.label} rows per load: split the load (lines and products) into parts.` }] });
            return;
        }
        const headers      = Object.keys(rows[0]).filter(k => k !== '__rowIndex');
        const lineIdColumn = conf.lineIdColumns.find(c => headers.includes(c));
        if (!lineIdColumn) {
            this._setChildState(zone, { errors: [{ key: 'line-id-column', message: `Missing column: ${conf.lineIdColumns.join(' or ')}` }] });
            return;
        }
        // CIBGLOBALD-5228 - by lineKey: a product row takes the Line ID as the Lines table has it
        const knownLineIds = new Map(this.linesRows.map(r => [lineKey(r['Line_Id__c']), r['Line_Id__c']]));
        // CIBGLOBALD-5228 - a row not loaded is a table row (Will Not Be Created) with its reason, not a message
        const refusedLineKeys = new Set(this.refusedLineRows.map(r => lineKey(r['Line_Id__c'])));
        const accepted = [];
        const refusedRows = [];
        const refuse = (row, lineId, reasonText) => refusedRows.push({ ...this._fileRowToChild(zone, row, lineId),
            __key: `${zone}-refused-${refusedRows.length}`, __status: CHILD_STATUS_REFUSED, __reason: reasonText });
        rows.forEach(row => {
            const fileLineId = String(row[lineIdColumn] || '').trim(); // CIBGLOBALD-5228
            const lineId = knownLineIds.get(lineKey(fileLineId)) || fileLineId;
            if (!lineId) refuse(row, '', `${lineIdColumn} is blank: the row has no line.`); // CIBGLOBALD-5228
            else if (knownLineIds.has(lineKey(lineId))) accepted.push(this._fileRowToChild(zone, row, lineId, accepted.length)); // CIBGLOBALD-5228
            else if (refusedLineKeys.has(lineKey(lineId))) refuse(row, lineId, `Line ${lineId} is more than once in the Lines file: the line was not loaded.`); // CIBGLOBALD-5228
            else refuse(row, lineId, `Line ${lineId} is not in the Lines table.`); // CIBGLOBALD-5228
        });
        this._tableShownRows = { ...this._tableShownRows, [zone]: TABLE_PAGE_ROWS }; // CIBGLOBALD-5228 - a new file: first page
        this._setChildState(zone, { fileName, fileRows: accepted, refusedRows, errors: [], lineIds: null }); // CIBGLOBALD-5228
    }

    /**
     * CIBGLOBALD-5228 - product rows not loaded because their line was not in the Lines table (or was there more than
     * once) are loaded once the Lines table has that line, with its spelling.
     */
    _loadRefusedChildRows() {
        const knownLineIds = new Map(this.linesRows.map(r => [lineKey(r['Line_Id__c']), r['Line_Id__c']]));
        ['rlt', 'lpi'].forEach(zone => {
            const state = this.childState[zone];
            const loaded = (state.refusedRows || []).filter(r => r.__lineId && knownLineIds.has(lineKey(r.__lineId)));
            if (loaded.length === 0) return;
            this._childKeySeq = (this._childKeySeq || 0) + 1;
            const newRows = loaded.map((r, i) => {
                const row = {};
                Object.keys(r).filter(k => k !== '__reason').forEach(k => { row[k] = r[k]; });
                return { ...row, __lineId: knownLineIds.get(lineKey(r.__lineId)), __status: CHILD_STATUS_NEW,
                         __key: `${zone}-loaded-${this._childKeySeq}-${i}` };
            });
            this._setChildState(zone, { fileRows: [...state.fileRows, ...newRows],
                                        refusedRows: state.refusedRows.filter(r => !loaded.includes(r)) });
        });
    }

    // A file row keyed by field name: line id columns become __lineId, 'DMT_Risk_Line_Term__c <field>' becomes <field>
    _fileRowToChild(zone, row, lineId, position) {
        // CIBGLOBALD-5228 - keyed by its position in the table: the term rows of two Lines files can share a row number
        const child = { __key: `${zone}-file-${position}`, __rowIndex: row.__rowIndex, __lineId: lineId, __status: CHILD_STATUS_NEW };
        Object.keys(row).forEach(k => {
            if (k === '__rowIndex' || CHILD_ZONES[zone].lineIdColumns.includes(k)) return;
            child[k.startsWith(TERM_COLUMN_PREFIX) ? k.substring(TERM_COLUMN_PREFIX.length) : k] = row[k];
        });
        return child;
    }

    _setSfChildren(zone, records) {
        const relationship = CHILD_ZONES[zone].sfRelationship;
        const sfRows = (records || []).map(record => {
            const child = { __key: record.Id, __sfId: record.Id, __lineId: record[relationship] ? record[relationship].Line_Id__c : '' };
            // the parent lookup Id (DMT_Line__c / Line__c) comes with the relationship and is not shown
            const lookupField = relationship.replace(/__r$/, '__c');
            Object.keys(record).forEach(k => { if (k !== 'Id' && k !== relationship && k !== lookupField) child[k] = record[k]; });
            return child;
        });
        // marks of records that no longer exist (deleted by the load) are dropped
        const ids = new Set(sfRows.map(r => r.__sfId));
        this._setChildState(zone, { sfRows, marked: (this.childState[zone].marked || []).filter(id => ids.has(id)) });
    }

    // Old Other Products Lines file: its term columns are the Risk Line Terms file rows
    _loadTermsFromLinesFile() {
        if (this.pendingTermsFromLines.length === 0) return;
        const rows = this.pendingTermsFromLines; // each term keeps the row of its line in the Lines file
        this._loadChildFile('rlt', rows, `${this.linesFileName} (term columns)`);
    }

    // ── Update Line Status ────────────────────────────────────────────────────

    lineStatusUpdateState = 'idle'; // idle | launching | launched

    // Line_Id__c of this import that exist in Salesforce — failed rows are excluded
    get importedLineIds() {
        return this.linesRows
            .filter(r => r.__status !== 'Failed')
            .map(r => r['Line_Id__c'])
            .filter(Boolean);
    }
    get showUpdateLineStatus()      { return this.step2Enabled; }

    /**
     * The lines the button moves: existing Draft lines whose code points to another status (plan
     * byButton), with the plan of the moment of Process once processed; lines it already moved are left out. Lines
     * Process moves itself are not the button's.
     */
    get _buttonPlans() {
        // CIBGLOBALD-5228 - once per change of the lines, their plans and the status results (four getters of a render
        // read it); the rows come in one pass instead of a search of the table per line
        const frozen = this._processedPlans && this.linesState !== 'ready';
        const plans = frozen ? this._processedPlans : this._plansByLine();
        return this._memo('button-plans', [this.linesRows, plans, this.linesState, this._statusResults], () =>
            this.linesRows
                .filter(row => row.__status !== 'Failed' && row['Line_Id__c'])
                .map(row => ({ row, plan: plans.get(row['Line_Id__c']) || null }))
                .filter(p => {
                    const result = this._statusResults ? this._statusResults.get(p.row['Line_Id__c']) : null;
                    return p.plan && p.plan.byButton && !(result && result.state === 'moved');
                }));
    }

    get linesWithStatusCode() {
        return this._buttonPlans.map(p => p.row);
    }

    // lines or products of the file not saved yet: the button reads the lines from Salesforce, so it
    // waits for Process
    get _hasUnsavedChanges() {
        return this.linesState === 'ready' && this._buildUnits().length > 0;
    }

    // status of the line's code once saved: the file column when present, else the stored code
    _savedCodeStatus(row) {
        const sf = this._sfLinesById ? this._sfLinesById.get(row['Line_Id__c']) : null;
        const code = 'g_line_status_type__c' in row ? row['g_line_status_type__c'] : (sf ? sf.g_line_status_type__c : '');
        return STATUS_BY_CODE[valueText(code).toUpperCase()] || null;
    }

    // lines with a code that the org rules would reject (same check as Process, _stayDraftReasons):
    // they are not sent, so no failure email; [{ lineId, reasons }]. Replaces the old products-amount pre-check: the
    // Treasury flow DMT_TRSR_Line_Validations is skipped for DMT_Line_God, which this screen requires.
    get linesBlockingUpdateLineStatus() {
        return this._buttonPlans.filter(p => p.plan.stayDraft)
            .map(p => ({ lineId: p.row['Line_Id__c'], reasons: p.plan.stayDraft }));
    }

    get updateLineStatusBlockedMessage() {
        // why the button is disabled or what it will skip
        if (this._backgroundJobRunning && this.lineStatusUpdateState === 'idle') {
            return 'Wait: another job is running on these lines (Process, status move or Add OU).';
        }
        if (this._hasUnsavedChanges) {
            return 'Process first: the file has lines or products not saved yet, and Update Line Status moves the lines as they are in Salesforce.';
        }
        const blocking = this.linesBlockingUpdateLineStatus;
        if (blocking.length === 0) return '';
        const shown = blocking.slice(0, 5).map(b => `${b.lineId} (${reasonText(b.reasons)})`).join(' | ')
                      + (blocking.length > 5 ? ` | +${blocking.length - 5} more` : '');
        return `${blocking.length} of ${this.linesWithStatusCode.length} line(s) with a status code will stay in Draft and are not sent: ${shown}.`;
    }

    // enabled only with nothing left to save and at least one line it can move
    get updateLineStatusDisabled() {
        const movable = this.linesWithStatusCode.length - this.linesBlockingUpdateLineStatus.length;
        return this._backgroundJobRunning || this._hasUnsavedChanges || movable <= 0;
    }

    async updateLineStatus() {
        const blocking = this.linesBlockingUpdateLineStatus;
        const blocked = new Set(blocking.map(b => b.lineId));
        const lineIds = this.importedLineIds.filter(lineId => !blocked.has(lineId));
        if (lineIds.length === 0) return;

        this.lineStatusUpdateState = 'launching';
        // the lines with a code follow the job: events (Phase STATUS, this jobId) and the job state
        const jobId = this._newJobId();
        const moves = this.linesWithStatusCode
            .filter(line => !blocked.has(line['Line_Id__c']))
            .map(line => ({ lineId: line['Line_Id__c'], target: this._savedCodeStatus(line) }));
        await this._watchStatusMoves(jobId, moves);
        updateLineStatusApex({ lineIds, jobId })
            .then(asyncJobId => {
                this.lineStatusUpdateState = 'launched';
                this._startStatusWait(moves, () => Promise.resolve(asyncJobId));
                this._toast('Update Line Status running in the background',
                    `${moves.length} line(s) move to the status of their code. The result will show in the Validation / Status Change column.`,
                    'info');
            })
            .catch(e => {
                console.error('updateLineStatus error', e);
                this.lineStatusUpdateState = 'idle';
                this._endWatch(PHASE_STATUS);
                this._toast('Update Line Status failed', (e && e.body && e.body.message) || 'Unexpected error');
            });
    }

    // ── Add OU ──────────────────────────────────────────────
    // One OU per load (Diego): after Process, the users of the OU with a DMT Read/Write role and each line's owner become
    // participants (Edit, Approval Edit) of the lines of the load (DMT_BulkImportController.addOuParticipants).

    ouCode  = '';
    ouState = 'idle'; // idle | running | done
    ouResultText = '';
    ouOptions = null; // OU search result (null = no search)
    ouOptionsOpen = false;
    ouResultIsError = false;
    // background status move: progress text and the result per Line_Id__c (_finishStatusMoves)
    statusProgressText = '';
    _statusMoves = []; // lines of the status move being followed
    _statusDone = false;
    _statusResults = new Map();
    _loadJobCompleted = false; // the load job Completed while its final event was lost (_onLoadJobDone)
    // CIBGLOBALD-5228 - Process: failed rows received (by row, line and message), the lines sent, and the end being shown
    _rowErrors = new Map();
    _sentLineIds = new Set();
    _finishingLoad = false;
    // CIBGLOBALD-5228 - rows each table draws (_shownTable), by lines / rlt / lpi; replaced, never edited in place
    _tableShownRows = {};
    // CIBGLOBALD-5228 - Salesforce lines per Line ID (lineKey), from the existing-lines query (_takeSalesforceLineIds)
    _sfLineCountByKey = null;

    // after Process, or before it when every line of the table already exists in Salesforce (a line to
    // create gets its participants only once Process has created it)
    get showAddOu() {
        if (this.linesIsDone) return this.importedLineIds.length > 0;
        return this.linesState === 'ready' && this.linesRows.length > 0 && !!this._sfLinesById
               && this.linesRows.every(r => this._sfLinesById.has(r['Line_Id__c']));
    }
    get ouLocked()      { return this.ouState !== 'idle'; }
    get ouResultClass() {
        const colour = this.ouState === 'running' ? 'slds-text-color_weak' : (this.ouResultIsError ? 'slds-text-color_error' : 'slds-text-color_success');
        return 'slds-m-left_small slds-text-body_small ' + colour;
    }
    get addOuDisabled() { return this.ouLocked || !this.ouCode.trim() || this._backgroundJobRunning; }

    handleOuChange(event) {
        this.ouCode = event.detail.value || '';
        // OU search: from 2 characters, once the user stops typing
        clearTimeout(this._ouSearchTimer);
        const text = this.ouCode.trim();
        if (text.length < OU_SEARCH_MIN_CHARS) {
            this.ouOptions = null;
            return;
        }
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        this._ouSearchTimer = setTimeout(() => this._searchOus(text), OU_SEARCH_DELAY_MS);
    }

    // up to 10 OUs that contain the text and have Read/Write users (the ones Add OU adds)
    async _searchOus(text) {
        try {
            const found = await searchOusApex({ prefix: text });
            if (text !== this.ouCode.trim()) return; // the user kept typing: a newer search follows
            this.ouOptions = found.map(o => ({ code: o.code, users: `${o.users} user(s)` }));
            this.ouOptionsOpen = true;
        } catch (e) {
            console.error('OU search failed', e);
            this.ouOptions = null;
        }
    }

    // the list under the OU input: the OUs found, or a line saying none was found
    get showOuOptions()  { return this.ouOptionsOpen && !!this.ouOptions && !this.ouLocked; }
    get ouOptionsEmpty() { return !!this.ouOptions && this.ouOptions.length === 0; }

    handleOuPick(event) {
        event.preventDefault(); // mousedown before the input blur, so the click is not lost
        this.ouCode = event.currentTarget.dataset.code;
        this.ouOptionsOpen = false;
    }

    handleOuFocus() {
        if (this.ouOptions) this.ouOptionsOpen = true;
    }

    handleOuBlur() {
        this.ouOptionsOpen = false;
    }

    handleOuKeyDown(event) {
        if (event.key === 'Escape') this.ouOptionsOpen = false;
    }

    // The batch adds the participants in the background; the screen follows the job and, when it ends, checks in
    // Salesforce that every OU user and owner is a participant (countMissingOuParticipants): success or the number missing
    addOu() {
        const lineIds = this.importedLineIds;
        if (this.addOuDisabled || lineIds.length === 0) return;
        const ouCode = this.ouCode.trim();
        // the failed rows are lines that do not exist in Salesforce yet: the OU is not added to them
        const notSavedCount = this.linesRows.filter(r => r.__status === 'Failed').length;
        this.ouState = 'running';
        this._ouLineIds = new Set(lineIds); // the lines this OU is added to
        this.ouResultText = 'Adding participants…';
        this.ouResultIsError = false;
        addOuParticipantsApex({ ouCode, lineIds })
            .then(result => {
                this._toast('Add OU running in the background', `Adding ${result.users} users to the ${lineIds.length} saved line(s) of the load.`, 'info');
                this._pollJob('OU', () => Promise.resolve(result.asyncJobId), state => this._finishAddOu(ouCode, lineIds, result.users, state, notSavedCount));
            })
            .catch(e => {
                this.ouState = 'idle';
                this.ouResultText = '';
                this._toast('Add OU failed', (e && e.body && e.body.message) || 'Unexpected error');
            });
    }

    async _finishAddOu(ouCode, lineIds, users, state, notSavedCount) {
        let missing = null;
        try {
            missing = await countMissingOuParticipantsApex({ ouCode, lineIds });
        } catch (e) {
            console.error('Add OU result check failed', e);
        }
        this.ouState = 'done';
        // lines of the load left out because they were not saved (failed rows): named in the result and the toast
        const notSavedText = notSavedCount > 0
            ? ` ${notSavedCount} line(s) do not exist in Salesforce yet (failed rows): the OU was not added to them.` : '';
        // the result stays next to the Add OU button
        this.ouResultText = missing === 0
            ? `${users} participant(s) added to ${notSavedCount > 0 ? '' : 'all '}${lineIds.length} line(s).${notSavedText}`
            : missing === null ? 'Add OU ended but the result could not be checked. Check the participants of the lines.'
            : `${missing} participant(s) missing or without Edit / Approval Edit. Check the exception log.`;
        this.ouResultIsError = missing !== 0;
        if (missing === 0) {
            this._toast('Add OU finished', notSavedCount > 0
                ? `${users} users added to the ${lineIds.length} saved line(s).${notSavedText}`
                : `${users} users added to all the lines of the load.`, 'success');
        } else if (missing === null) {
            this._toast('Add OU finished', `The job ended (${state.status}) but the result could not be checked. Check the participants of the lines.`, 'warning');
        } else {
            this._toast('Add OU finished with errors',
                `${missing} participant(s) are missing or without Edit / Approval Edit.${state.extendedStatus ? ' ' + state.extendedStatus : ''} Check the exception log.`,
                'error');
        }
    }

    // ── File picker triggers ──────────────────────────────────────────────────

    openLinesFilePicker() {
        if (this._waitForJob() || this._loadClosed()) return; // CIBGLOBALD-5228
        this.template.querySelector('input[data-section="lines"]').click();
    }

    handleFileInputChange(event) {
        const file    = event.target.files[0];
        const section = event.target.dataset.section;
        if (file) this._processFile(file, section);
        event.target.value = '';
    }

    // ── Drag and drop ─────────────────────────────────────────────────────────

    // Lines drop zone only; the child zones use handleChildDragOver / handleChildDragLeave
    handleDragOver(event) {
        event.preventDefault();
        this.linesDragging = true;
    }

    handleDragLeave() {
        this.linesDragging = false;
    }

    handleLinesFileDrop(event) {
        event.preventDefault();
        this.linesDragging = false; // CIBGLOBALD-5228 - also when the drop is refused
        if (this._waitForJob() || this._loadClosed()) return; // CIBGLOBALD-5228
        const file = event.dataTransfer.files[0];
        if (file) this._processFile(file, 'lines');
    }

    // CIBGLOBALD-5228 - the retry drop zone of the failed rows was removed: after Process only Start Over loads files

    // ── Start Over ────────────────────────────────────────────────────────────

    get hasAnyData() { return this.linesRows.length > 0; } // child rows exist only with lines

    resetAll() {
        if (this._waitForJob()) return;
        this._resetLoadState();
        this._unsubscribe(this.linesSubscription);
        this.linesSubscription    = null;

        this.linesState            = 'idle';
        this.linesFileName         = '';
        this.linesRowCount         = 0;
        this.linesRows             = [];
        this.linesValidationErrors = [];
        this.linesPreviewColumns   = [];
        this.linesPreviewRows      = [];
        this.linesEnrichedStats    = null;
        this.linesResultErrors     = [];
        this.linesSuccessCount     = 0;
        this.linesErrorCount       = 0;
        this.linesFailedIds        = new Set();
        this.pendingTermsFromLines = [];
        this.refusedLineRows       = []; // CIBGLOBALD-5228
        this._resetChildren();
        this.ouCode  = '';
        this.ouOptions = null;
        this.ouOptionsOpen = false;
        this.ouState = 'idle';
        this.lineStatusUpdateState    = 'idle';
    }

    /**
     * Everything a load leaves behind (Start Over and a cleared Lines file): background follow-up
     * (events, polls, results, plans), the Salesforce data of its lines (existing lines, client context, custom association
     * clients), and an open Undo bar, whose Undo would otherwise put a row of the old load back.
     */
    _resetLoadState() {
        this._endAllWatches();
        this.ouResultText = '';
        this.ouResultIsError = false;
        this._ouLineIds = null;
        this._loggedReasons = null;
        this._processedChildren = null;
        this._processedPlans = null;
        this._statusResults = new Map();
        this._statusMoves = [];
        this._statusDone = false;
        this._pendingMoves = [];
        this._loadAsyncJobId = null;
        this._loadJobCompleted = false;
        // CIBGLOBALD-5228 - errors and lines of the last Process, rows shown in the products tables
        this._rowErrors = new Map();
        this._sentLineIds = new Set();
        this._finishingLoad = false;
        this._tableShownRows = {};
        this._sfLinesById = null;
        this._sfLineCountByKey = null; // CIBGLOBALD-5228
        this._sfIdByKey = null; // CIBGLOBALD-5228
        this._lineErrorById = new Map(); // CIBGLOBALD-5228
        this.tableFilter = {}; // CIBGLOBALD-5228
        this.tableSearch = {}; // CIBGLOBALD-5228
        this.tableSort = {}; // CIBGLOBALD-5228
        Object.values(this._searchTimers || {}).forEach(timer => clearTimeout(timer)); // CIBGLOBALD-5228
        this._statusContext = null;
        this._associationClientsByLine = null;
        this.statusProgressText = '';
        clearTimeout(this._undoTimer);
        this.undoNotice = null;
        this._undoAction = null;
    }

    // ── Clear file ────────────────────────────────────────────────────────────

    clearLinesFile() {
        this._resetLoadState();
        this.linesState            = 'idle';
        this.linesFileName         = '';
        this.linesRowCount         = 0;
        this.linesRows             = [];
        this.linesValidationErrors = [];
        this.linesPreviewColumns   = [];
        this.linesPreviewRows      = [];
        this.linesEnrichedStats    = null;
        this.pendingTermsFromLines = [];
        this.refusedLineRows       = []; // CIBGLOBALD-5228
        this._resetChildren(); // child rows belong to the lines
    }

    // ── Clipboard paste (Ctrl+V) ──────────────────────────────────────────────

    _processPastedText(text) {
        const rows = this._parseCSV(text); // same quote-aware parser as a dropped CSV
        if (rows.length === 0) return;
        const headers = Object.keys(rows[0]).filter(k => k !== '__rowIndex');

        // Bail silently if content doesn't look like a Salesforce data file at all
        if (!headers.some(h => h.includes('__c') || h === 'gf_cutoff_date')) return;

        // route by the columns (Lines, Risk Line Terms, Line Product Items)
        const section = this._detectFileType(headers);
        if (!section) return;
        if (section === 'lines') this._onRowsParsed(rows, 'Clipboard', section);
        else this._loadChildFile(section, rows, 'Clipboard');
    }

    // ── File parsing ──────────────────────────────────────────────────────────

    _processFile(file, section) {
        const ext = file.name.split('.').pop().toLowerCase();
        if (!['csv', 'xlsx', 'xls'].includes(ext)) {
            this._zoneErrors(section, [{ key: 'ext', message: `File type .${ext} is not supported. Use CSV, XLSX or XLS.` }]);
            return;
        }

        const reader = new FileReader();

        if (ext === 'csv') {
            reader.onload = e => {
                const rows = this._parseCSV(e.target.result);
                this._routeParsedRows(rows, file.name, section);
            };
            reader.readAsText(file);
        } else {
            if (!this.sheetJsLoaded) {
                this._zoneErrors(section, [{ key: 'sheetjs', message: 'SheetJS library is still loading. Try again in a moment.' }]);
                return;
            }
            reader.onload = e => {
                const rows = this._parseXLSX(e.target.result);
                this._routeParsedRows(rows, file.name, section);
            };
            reader.readAsArrayBuffer(file);
        }
    }

    /**
     * Delimited text (CSV file or pasted table) to row objects keyed by header. Values in double
     * quotes may contain the delimiter, line breaks and doubled quotes (""), as Excel exports them. Delimiter from the
     * header line: tab, pipe, semicolon (when there is no comma) or comma. Blank lines are skipped.
     */
    _parseCSV(text) {
        const source    = String(text || '').replace(/^﻿/, '');
        const firstLine = source.split(/\r?\n/, 1)[0] || '';
        const delimiter = firstLine.includes('\t') ? '\t'
            : firstLine.includes('|') ? '|'
            : (firstLine.includes(';') && !firstLine.includes(',')) ? ';'
            : ',';

        const records = [];
        let record = [];
        let value = '';
        let inQuotes = false;
        for (let i = 0; i < source.length; i++) {
            const ch = source[i];
            if (inQuotes) {
                if (ch === '"' && source[i + 1] === '"') { value += '"'; i++; }
                else if (ch === '"') { inQuotes = false; }
                else { value += ch; }
            } else if (ch === '"') {
                inQuotes = true;
            } else if (ch === delimiter) {
                record.push(value); value = '';
            } else if (ch === '\n' || ch === '\r') {
                if (ch === '\r' && source[i + 1] === '\n') i++;
                record.push(value); value = '';
                records.push(record); record = [];
            } else {
                value += ch;
            }
        }
        record.push(value);
        records.push(record);

        // Enhancement fix to existing process: __rowIndex is the row in Excel (blank rows count, a quoted
        // line break stays in its row); it used to count only the non-blank rows, so messages after a blank row were off
        const nonBlank = records.map((values, idx) => ({ values, rowNumber: idx + 1 }))
            .filter(r => r.values.some(v => v.trim() !== ''));
        if (nonBlank.length < 2) return [];
        const headers = nonBlank[0].values.map(h => h.trim());
        return nonBlank.slice(1).map(({ values, rowNumber }) => {
            const row = { __rowIndex: rowNumber };
            headers.forEach((h, i) => { if (h) row[h] = (values[i] || '').trim(); });
            return row;
        });
    }

    _parseXLSX(arrayBuffer) {
        // eslint-disable-next-line no-undef
        const workbook = XLSX.read(new Uint8Array(arrayBuffer), { type: 'array', cellDates: true });
        const sheet    = workbook.Sheets[workbook.SheetNames[0]];
        // eslint-disable-next-line no-undef
        // Enhancement fix to existing process: blank rows are kept so __rowIndex is the Excel row (the
        // used range may start below row 1), then skipped like in a CSV file
        const rawRows  = XLSX.utils.sheet_to_json(sheet, { header: 1, defval: '', blankrows: true });
        // eslint-disable-next-line no-undef
        const firstRow = sheet['!ref'] ? XLSX.utils.decode_range(sheet['!ref']).s.r + 1 : 1;
        const nonBlank = rawRows.map((values, idx) => ({ values, rowNumber: firstRow + idx }))
            .filter(r => r.values.some(v => v !== undefined && v !== null && String(v).trim() !== ''));
        if (nonBlank.length < 2) return [];
        const headers = nonBlank[0].values.map(h => String(h).trim());
        return nonBlank.slice(1).map(({ values, rowNumber }) => {
            const row = { __rowIndex: rowNumber };
            headers.forEach((h, i) => {
                const v = values[i];
                // Enhancement fix to existing process: a date cell is the local midnight of that day;
                // toISOString() turned it into UTC and saved the previous day (UTC+1 / UTC+2), so the local date is used.
                row[h] = v instanceof Date
                    ? `${v.getFullYear()}-${String(v.getMonth() + 1).padStart(2, '0')}-${String(v.getDate()).padStart(2, '0')}`
                    : (v !== undefined && v !== null ? String(v).trim() : '');
            });
            return row;
        });
    }

    // Lines rows only: child files load through _loadChildFile (section kept for the callers)
    _onRowsParsed(rows, fileName, section) {
        if (section !== 'lines') return;
        this._processedChildren = null; // a new load: no Created / Deleted result
        this._processedPlans = null;

        // Reject any rows missing Line_Id__c — it is the external key from the source system
        const missingIdRows = rows.filter(r => !r['Line_Id__c'] || !String(r['Line_Id__c']).trim());
        if (missingIdRows.length > 0) {
            const rowNums = listText(missingIdRows.map(r => `Row ${r.__rowIndex}`), MESSAGE_LIST_MAX, ', '); // CIBGLOBALD-5228
            this._setValidationErrors('lines', [{
                key: 'missing-line-id',
                message: `Line_Id__c is required for all rows but was blank in: ${rowNums}`
            }]);
            this.linesState = 'error';
            return;
        }

        // Duplicate Line_Id__c detection — remove ALL occurrences and toast
        const lineIdRows = {};
        rows.forEach(r => {
            const id = lineKey(r['Line_Id__c']); // CIBGLOBALD-5228 - abc and ABC are the same line
            if (id) (lineIdRows[id] = lineIdRows[id] || []).push(r.__rowIndex);
        });
        const dupes = Object.entries(lineIdRows).filter(([, rns]) => rns.length > 1);
        // CIBGLOBALD-5228 - the rows of a duplicate Line ID are not loaded; they show in the Lines table as not saved with
        // the reason (refusedLineRows), and so do their product rows
        const dupeRows = [];
        if (dupes.length > 0) {
            const spelling = new Map(rows.map(r => [lineKey(r['Line_Id__c']), r['Line_Id__c']]));
            const msg = listText(dupes.map(([id, rns]) => `${spelling.get(id)} (rows ${rns.join(', ')})`), MESSAGE_LIST_MAX, ' | '); // CIBGLOBALD-5228
            this._toast('Duplicate Line IDs detected', `Each Line ID must appear only once. Not loaded: ${msg}`, 'error'); // CIBGLOBALD-5228
            const dupeRowsById = new Map(dupes);
            const loadedKeys = new Set(this.linesRows.map(r => lineKey(r['Line_Id__c'])));
            rows.filter(r => dupeRowsById.has(lineKey(r['Line_Id__c'])) && !loadedKeys.has(lineKey(r['Line_Id__c'])))
                .forEach(r => dupeRows.push({ ...r, __reason: `Line ID ${r['Line_Id__c']} is more than once in the Lines file (rows ${dupeRowsById.get(lineKey(r['Line_Id__c'])).join(', ')}): fix the file and load it again.` }));
            rows = rows.filter(r => !dupeRowsById.has(lineKey(r['Line_Id__c']))); // CIBGLOBALD-5228
        }
        // Merge with existing rows (incoming overrides existing for same Line_Id__c)
        const merged              = this._mergeLineRows(this.linesRows, rows);
        // CIBGLOBALD-5228 - largest load: a bigger file is not loaded (the lines already loaded stay)
        if (merged.length > MAX_LOAD_LINES) {
            const already = this.linesRows.length;
            const message = `${fileName} has ${rows.length} lines${already > 0 ? ` (${merged.length} with the ${already} already loaded)` : ''}. `
                + `The maximum is ${MAX_LOAD_LINES} lines per load: split the file and load and Process the parts one after the other.`;
            if (already > 0) {
                this._toast('Too many lines', message);
            } else {
                this._setValidationErrors('lines', [{ key: 'max-lines', message }]);
            }
            return;
        }
        this.linesFileName        = fileName;
        this.linesRowCount        = merged.length;
        this.linesRows            = merged;
        // CIBGLOBALD-5228 - rows not loaded: those of this file, and those of earlier files whose Line ID is still not loaded
        const mergedKeys = new Set([...merged.map(r => lineKey(r['Line_Id__c'])), ...dupeRows.map(r => lineKey(r['Line_Id__c']))]);
        this.refusedLineRows      = [...this.refusedLineRows.filter(r => !mergedKeys.has(lineKey(r['Line_Id__c']))), ...dupeRows];
        this._loadRefusedChildRows(); // CIBGLOBALD-5228
        this._tableShownRows      = { ...this._tableShownRows, lines: TABLE_PAGE_ROWS }; // CIBGLOBALD-5228 - a new file: first page
        this.pendingTermsFromLines = this._extractTermRows(merged);

        const errors = this._validate(this.linesRows, null, LINES_REQUIRED);
        if (errors.length > 0) {
            this._setValidationErrors('lines', errors);
            return;
        }
        this._setValidationErrors('lines', []);
        this._buildPreview(this.linesRows, this._linePreviewHeaders(this._linesFileHeaders()), 'lines');
        this.linesState = 'ready';
        this._enrichLinesPreview(this.linesRows);
    }

    // ── Validation ────────────────────────────────────────────────────────────

    _validate(rows, expectedHeaders, requiredFields) {
        const errors = [];

        if (!rows || rows.length === 0) {
            errors.push({ key: 'empty', message: 'The file contains no data rows.' });
            return errors;
        }

        const actualHeaders = Object.keys(rows[0]).filter(k => k !== '__rowIndex');
        // null = header-driven file (Lines): only the required columns must be there
        const missing = (expectedHeaders || requiredFields).filter(h => !actualHeaders.includes(h));
        if (missing.length > 0) {
            errors.push({ key: 'headers', message: `Missing columns: ${missing.join(', ')}` });
            return errors;
        }

        rows.forEach(row => {
            if (errors.length >= 20) return;
            requiredFields.forEach(field => {
                if (!row[field] || !String(row[field]).trim()) {
                    errors.push({
                        key: `${row.__rowIndex}-${field}`,
                        message: `Row ${row.__rowIndex}: "${field}" is required.`
                    });
                }
            });
        });

        return errors;
    }

    // Lines only: child tables keep their own errors (_zoneErrors)
    _setValidationErrors(section, errors) {
        if (section !== 'lines') return;
        if (errors.length > 0) { // CIBGLOBALD-5228 - the table and its search box are hidden: their filter, search and sort go
            this.tableFilter = { ...this.tableFilter, lines: '' };
            this.tableSearch = { ...this.tableSearch, lines: '' };
            this.tableSort = { ...this.tableSort, lines: {} };
        }
        this.linesValidationErrors = errors;
        this.linesState = errors.length > 0 ? 'error' : this.linesState;
    }

    // ── Preview table builder ────────────────────────────────────────────────

    _buildPreview(rows, headers, section) {
        const hasStatus  = rows.some(r => r.__status);
        const statusCol  = hasStatus
            ? [{ label: 'Status', fieldName: '__statusLabel', type: 'text', initialWidth: 120, wrapText: false }] // CIBGLOBALD-5228 - _linesView
            : [];
        const dataCols   = headers.map(h => ({
            label: h, fieldName: this._safeKey(h), type: 'text', initialWidth: 160, wrapText: false
        }));
        const columns    = [ROW_COLUMN, ...statusCol, ...dataCols]; // CIBGLOBALD-5228

        const tableRows = rows.map((row, idx) => { // CIBGLOBALD-5228 - every row (the table draws a page at a time)
            const flat = { __previewKey: String(idx), __row: String(row.__rowIndex || '') }; // CIBGLOBALD-5228
            if (hasStatus) flat.__status = row.__status || '';
            headers.forEach(h => { flat[this._safeKey(h)] = row[h] || ''; });
            return flat;
        });

        if (section === 'lines') { // the child tables build their rows in childSections
            this.linesPreviewColumns = columns;
            this.linesPreviewRows    = tableRows;
        }
    }

    _safeKey(str) {
        return str.replace(/\s+/g, '_');
    }

    _isTermCol(col) {
        return TERM_COLS.has(col) || col.startsWith('DMT_Risk_Line_Term__c ');
    }

    // the columns of the loaded Lines rows (header-driven), in file order
    _linesFileHeaders() {
        const headers = [];
        this.linesRows.forEach(row => Object.keys(row).forEach(k => {
            if (!k.startsWith('__') && !headers.includes(k)) headers.push(k);
        }));
        return headers;
    }

    _linePreviewHeaders(headers) {
        const cols = headers.filter(h => !this._isTermCol(h));
        return ['Line_Id__c', ...cols.filter(h => h !== 'Line_Id__c')];
    }

    _extractTermRows(rows) {
        const termHeaders = LINES_HEADERS.filter(h => this._isTermCol(h));
        const seen = new Set();
        const dupeIds = [];
        const extracted = [];
        rows.forEach(row => {
            const term = { 'Line_Id__c': row['Line_Id__c'] || '', __rowIndex: row.__rowIndex };
            termHeaders.forEach(h => { term[h] = row[h] || ''; });
            const id = term['DMT_RiskLineTermId__c'];
            if (!id) return;
            if (seen.has(id)) { dupeIds.push(id); return; }
            seen.add(id);
            extracted.push(term);
        });
        if (dupeIds.length > 0) {
            this._toast(
                'Duplicate Term IDs in lines file',
                `Term ID must be unique. Duplicates ignored: ${[...new Set(dupeIds)].join(', ')}`,
                'warning'
            );
        }
        return extracted;
    }

    _mergeLineRows(existing, incoming) {
        // Incoming overrides existing rows with same Line_Id__c; new IDs are appended
        // CIBGLOBALD-5228 - compared by lineKey (abc and ABC are the same line)
        const incomingMap  = new Map(incoming.map(r => [lineKey(r['Line_Id__c']), r]));
        const existingIds  = new Set(existing.map(r => lineKey(r['Line_Id__c'])).filter(Boolean));
        const updated      = existing.map(r => (incomingMap.has(lineKey(r['Line_Id__c']))
            ? { ...incomingMap.get(lineKey(r['Line_Id__c'])), Line_Id__c: r['Line_Id__c'] } : r)); // CIBGLOBALD-5228 - the spelling already loaded
        const added        = incoming.filter(r => r['Line_Id__c'] && !existingIds.has(lineKey(r['Line_Id__c'])));
        return [...updated, ...added];
    }

    // ── Post-batch: update status column in-place, table stays unchanged ─────

    // CIBGLOBALD-5228 - the count bar after Process is made of the Lines table pills (_linesView)

    _updateSubmissionStatuses(section, failedIds) {
        if (section === 'lines') {
            this.linesRows = this.linesRows.map(r => {
                if (failedIds.has(r['Line_Id__c'])) return { ...r, __status: 'Failed' }; // products-only lines can fail too
                if (r.__status === 'No Changes') return r;
                if (r.__status === 'Unknown') return { ...r, __status: 'Saved' }; // CIBGLOBALD-5228 - not known whether it existed
                return { ...r, __status: r.__status === 'New' ? 'Created' : 'Updated' };
            });
            // Ensure status column is present in preview columns
            if (!this.linesPreviewColumns.some(c => c.fieldName === '__statusLabel')) { // CIBGLOBALD-5228
                this.linesPreviewColumns = [
                    { label: 'Status', fieldName: '__statusLabel', type: 'text', initialWidth: 100, wrapText: false }, // CIBGLOBALD-5228
                    ...this.linesPreviewColumns
                ];
            }
            const statusMap = new Map(this.linesRows.map(r => [r['Line_Id__c'], r.__status]));
            this.linesPreviewRows = this.linesPreviewRows.map(row => ({
                ...row, __status: statusMap.get(row['Line_Id__c']) || row.__status || ''
            }));
        }
    }

    // ── Post-batch: backfill SF record IDs for newly created lines ────────────

    async _backfillCreatedLineUrls(lineIds) {
        try {
            const records = await queryCreatedLinesApex({ lineIds });
            const idMap = new Map(records.map(r => [r.Line_Id__c, r.Id]));
            this.linesPreviewRows = this.linesPreviewRows.map(row => {
                const sfId = idMap.get(row['Line_Id__c']);
                if (!sfId) return row;
                return { ...row, __lineUrl: recordUrl(sfId) }; // CIBGLOBALD-5228
            });
            // CIBGLOBALD-5228 - the Line_Id__c column is a link column (the rows of lines in Salesforce link to them)
            if (idMap.size > 0) {
                if (!this.linesPreviewColumns.some(col => col.fieldName === '__lineUrl')) { // CIBGLOBALD-5228 - the Open link column
                    this.linesPreviewColumns = this.linesPreviewColumns.flatMap(col => (col.fieldName === 'Line_Id__c' ? lineIdColumns('Line_Id__c') : [col]));
                }
            }
        } catch (e) {
            console.error('backfill created line URLs failed', e);
        }
    }

    // ── Enrichment: query SF for existing lines + terms after CSV parse ────────

    async _enrichLinesPreview(rows) {
        const lineIds = [...new Set(rows.map(r => r['Line_Id__c']).filter(Boolean))];
        if (lineIds.length === 0) return;
        try {
            const clientCodes = [...new Set(rows.map(r => valueText(r['Client_Code__c']).toUpperCase()).filter(Boolean))];
            // CIBGLOBALD-5228 - with the Line IDs not loaded (duplicate in the file): their table rows say Created or Updated
            const refusedIds = this.refusedLineRows.map(r => r['Line_Id__c']).filter(Boolean);
            const ownerIds = [...new Set(rows.map(ownerOf).filter(Boolean))]; // CIBGLOBALD-5228
            const [existingLines, existingTerms, existingItems, statusContext, associationClients, activeOwnerIds] = await Promise.all([
                getExistingLinesApex({ lineIds: [...lineIds, ...refusedIds] }), // CIBGLOBALD-5228
                getExistingTermsForLinesApex({ lineIds }),
                getExistingProductItemsForLinesApex({ lineIds }),
                getStatusContextApex({ clientCodes }),
                getCustomAssociationClientsApex({ lineIds }), // Custom lines (bulkImportRules.treasuryFlowReasons)
                ownerIds.length > 0 ? getActiveUserIdsApex({ userIds: ownerIds }) : Promise.resolve([]) // CIBGLOBALD-5228 - _lineWarnings
            ]);
            // Guard: user may have cleared or resubmitted the file while we were loading
            if (this.linesState !== 'ready') return;
            this._activeOwnerIds = new Set(activeOwnerIds || []); // CIBGLOBALD-5228 - the owner rules (_changedLineFields, _lineWarnings)
            this._statusContext = statusContext; // _stayDraftReasons
            this._associationClientsByLine = new Map(); // bulkImportRules.treasuryFlowReasons
            (associationClients || []).forEach(client => {
                const lineId = client.Custom_Association__r && client.Custom_Association__r.DMT_Line__r
                    ? client.Custom_Association__r.DMT_Line__r.Line_Id__c : '';
                if (!this._associationClientsByLine.has(lineId)) this._associationClientsByLine.set(lineId, []);
                this._associationClientsByLine.get(lineId).push(client);
            });
            rows = this._takeSalesforceLineIds(rows, existingLines); // CIBGLOBALD-5228
            this._applyLineEnrichment(rows, existingLines);
            // Salesforce records of the loaded lines in the child tables; term columns of an old
            // Other Products Lines file become the Risk Line Terms file rows
            this._setSfChildren('rlt', existingTerms);
            this._setSfChildren('lpi', existingItems);
            this._loadTermsFromLinesFile();
        } catch (e) {
            // CIBGLOBALD-4157 - a failed enrichment call used to leave every row's __status
            // unset, which made _buildPreview's `rows.some(r => r.__status)` gate drop the
            // whole Status column rather than just the values in it. Falling back to 'Unknown'
            // keeps the column (and the rest of the table) visible and tells the user plainly
            // that the New/Update/No Changes comparison against Salesforce could not be made.
            console.error('enrichment query failed', e);
            this.linesRows = this.linesRows.map(r => ({ ...r, __status: r.__status || 'Unknown' }));
            this._buildPreview(this.linesRows, this._linePreviewHeaders(this._linesFileHeaders()), 'lines');
            this.linesEnrichedStats = { unknown: true }; // CIBGLOBALD-5228 - the pills and search box show (Unknown)
            this._toast(
                'Could not check existing Salesforce data',
                'The New / Will Update / No Changes status could not be determined for these lines. You can still proceed, but double-check for duplicates yourself.',
                'warning'
            );
        }
    }

    /**
     * CIBGLOBALD-5228 - Line_Id__c is not case sensitive in Salesforce: a file line whose ID matches a Salesforce line
     * only ignoring case takes the Salesforce spelling (Lines table and its product file rows), so it updates that line
     * instead of creating a second one. Counts the Salesforce lines of each Line ID (_sfLineCountByKey): a Line ID on
     * more than one Salesforce line is not saved (_saveError). Returns the rows with the Salesforce spelling.
     */
    _takeSalesforceLineIds(rows, existingLines) {
        const sfSpelling = new Map();
        this._sfLineCountByKey = new Map();
        this._sfIdByKey = new Map(); // the Salesforce Id of each Line ID (link of the rows not loaded)
        (existingLines || []).forEach(rec => {
            const key = lineKey(rec.Line_Id__c);
            sfSpelling.set(key, rec.Line_Id__c);
            this._sfLineCountByKey.set(key, (this._sfLineCountByKey.get(key) || 0) + 1);
            this._sfIdByKey.set(key, rec.Id);
        });
        const renamed = new Map();
        const canonical = rows.map(r => {
            const sfId = sfSpelling.get(lineKey(r['Line_Id__c']));
            if (!sfId || sfId === r['Line_Id__c']) return r;
            renamed.set(r['Line_Id__c'], sfId);
            return { ...r, Line_Id__c: sfId };
        });
        if (renamed.size === 0) return rows;
        this.linesRows = canonical;
        ['rlt', 'lpi'].forEach(zone => {
            const fileRows = this.childState[zone].fileRows;
            if (fileRows.some(r => renamed.has(r.__lineId))) {
                this._setChildState(zone, { fileRows: fileRows.map(r => (renamed.has(r.__lineId) ? { ...r, __lineId: renamed.get(r.__lineId) } : r)) });
            }
        });
        return canonical;
    }

    _applyLineEnrichment(csvRows, existingLines) {
        const sfMap = new Map();
        existingLines.forEach(rec => sfMap.set(rec.Line_Id__c, rec));
        this._sfLinesById = sfMap; // status plan (_statusPlan) and reopen check

        let newCount = 0, updateCount = 0, noChangeCount = 0;

        const enrichedRows = csvRows.map(row => {
            const sf      = sfMap.get(row['Line_Id__c']);
            const enriched = { ...row };

            if (!sf) {
                enriched.__status      = 'New';
                enriched.__statusClass = 'status-new';
                newCount++;
            } else {
                // no backfill of blank cells with the Salesforce values: a column in the file is
                // saved as it is (a blank cell clears the field), a column not in the file is not touched.
                enriched.__sfId = sf.Id;

                if (this._hasLineChanges(enriched, sf)) {
                    enriched.__status      = 'Will Update';
                    enriched.__statusClass = 'status-update';
                    updateCount++;
                } else {
                    enriched.__status      = 'No Changes';
                    enriched.__statusClass = 'status-no-change';
                    noChangeCount++;
                }
            }
            return enriched;
        });

        // Update linesRows with the status tags so submission uses them
        this.linesRows = enrichedRows;

        // Rebuild preview: Line_Id__c is a URL column (clickable) when SF records exist, plain text otherwise.
        // lightning-datatable URL type renders nothing when the URL field is null, so we only use it
        // when at least one row already exists in SF (ensuring the label is always visible).
        const previewHeaders  = this._linePreviewHeaders(this._linesFileHeaders());
        // the line columns in one order (LINE_COLUMN_ORDER): a file column shows the file value, the others
        // the Salesforce value of existing lines (shown only, never saved); file columns this screen does not use, at the end
        const standardHeaders = LINE_COLUMN_ORDER.filter(h => previewHeaders.includes(h) || sfMap.size > 0);
        const nonIdHeaders    = [...standardHeaders, ...previewHeaders.filter(h => h !== 'Line_Id__c' && !LINE_COLUMN_ORDER.includes(h))];
        // CIBGLOBALD-5228 - Line ID text and the Open link of every row of a line in Salesforce
        const lineIdCols      = lineIdColumns('Line_Id__c');
        this.linesPreviewColumns = [
            { type: 'action', typeAttributes: { rowActions: this._lineRowActions } }, // Remove row
            ROW_COLUMN, // CIBGLOBALD-5228
            // CIBGLOBALD-5228 - the Status word of _linesView (Will Not Be Created / Updated for a line Process will not save)
            { label: 'Status', fieldName: '__statusLabel', type: 'text', initialWidth: 160, wrapText: false,
              cellAttributes: { class: { fieldName: '__statusClass' } } },
            // what the load does to the line's status (_statusPlan)
            { label: 'Validation / Status Change', fieldName: '__statusPlan', type: 'text', initialWidth: 320, wrapText: true,
              cellAttributes: { iconName: { fieldName: '__statusPlanIcon' }, iconPosition: 'left',
                                class: { fieldName: '__statusPlanClass' } } },
            ...lineIdCols, // CIBGLOBALD-5228
            ...nonIdHeaders.map(h => ({ label: h, fieldName: this._safeKey(h), type: 'text', initialWidth: 160, wrapText: false }))
        ];
        this.linesPreviewRows = enrichedRows.map((row, idx) => { // CIBGLOBALD-5228 - every line (the table draws a page at a time)
            const flat = { __previewKey: String(idx), __status: row.__status, 'Line_Id__c': row['Line_Id__c'] || '',
                           __row: String(row.__rowIndex || ''), __existed: !!row.__sfId, // CIBGLOBALD-5228
                           ...this._statusCellFields(row) };
            flat.__lineUrl = row.__sfId ? recordUrl(row.__sfId) : null; // CIBGLOBALD-5228
            const sf = sfMap.get(row['Line_Id__c']);
            nonIdHeaders.forEach(h => { flat[this._safeKey(h)] = h in row ? (row[h] || '') : (sf ? valueText(sf[h]) : ''); });
            return flat;
        });

        this.linesEnrichedStats = { newCount, updateCount, noChangeCount };
    }

    /**
     * True when a column of the file differs from the line in Salesforce. Only the columns present
     * in the file are compared (LINE_COMPARE_FIELDS); a blank cell differs from a filled field because saving clears it.
     * Status__c is never compared: DMT_BulkImportBatch ignores it (new lines start in Draft, existing ones keep theirs).
     */
    _hasLineChanges(csvRow, sf) {
        return this._changedLineFields(csvRow, sf).length > 0;
    }

    // the file columns (LINE_COMPARE_FIELDS) whose value differs from the line in Salesforce; the
    // old amount column of the Other Products files (saved to Amount__c by DMT_BulkImportBatch.buildLine) counts as Amount__c
    _changedLineFields(csvRow, sf) {
        const changed = Object.keys(LINE_COMPARE_FIELDS)
            .filter(field => field in csvRow && field !== 'DMT_ID_User__c') // CIBGLOBALD-5228 - the owner is compared below
            .filter(field => !(KEEP_WHEN_BLANK_FIELDS.includes(field) && valueText(csvRow[field]) === ''))
            .filter(field => {
                const type = LINE_COMPARE_FIELDS[field];
                // CIBGLOBALD-5228 - the line trigger saves the first NAME_MAX_LENGTH characters of Name (DMT_Line_Helper.fillFields)
                const fileValue = field === 'Name' ? valueText(csvRow[field]).substring(0, NAME_MAX_LENGTH) : csvRow[field];
                return normaliseValue(type, fileValue) !== normaliseValue(type, sf[field]); // CIBGLOBALD-5228
            });
        if (LEGACY_AMOUNT_COLUMN in csvRow && valueText(csvRow[LEGACY_AMOUNT_COLUMN]) !== ''
            && normaliseValue('number', csvRow[LEGACY_AMOUNT_COLUMN]) !== normaliseValue('number', sf.Amount__c)) {
            changed.push('Amount__c');
        }
        // CIBGLOBALD-5228 - the owner changes only to another active user (DMT_BulkImportBatch.buildLine): a blank, unknown
        // or inactive owner keeps the line's owner, so it is not a change (_lineWarnings tells it)
        const owner = ownerOf(csvRow);
        if (owner !== '' && this._activeOwnerIds && this._activeOwnerIds.has(owner) && owner !== valueText(sf.DMT_ID_User__c)) {
            changed.push('DMT_ID_User__c');
        }
        return changed;
    }

    /**
     * CIBGLOBALD-5228 - What a line saved by the load should know (orange, the row is saved): the owner it gets or keeps
     * when the file owner is not an active user (DMT_BulkImportBatch.buildLine: a new line gets the user running the
     * load, an existing one keeps its owner; a blank owner on an existing line says nothing), and a Name longer than the
     * 50 characters the line trigger keeps (DMT_Line_Helper.fillFields). Unknown owners when Salesforce could not be read.
     */
    _lineWarnings(row) {
        const warnings = [];
        const sf = this._sfLinesById ? this._sfLinesById.get(row['Line_Id__c']) : null;
        const owner = ownerOf(row);
        if (this._activeOwnerIds) {
            const active = owner !== '' && this._activeOwnerIds.has(owner);
            if (!sf && !active) {
                warnings.push(`Owner: you, the user running the load (${owner ? `DMT_ID_User__c ${owner} is not an active user` : 'no DMT_ID_User__c'})`);
            } else if (sf && owner !== '' && !active && owner !== valueText(sf.DMT_ID_User__c)) {
                warnings.push(`Owner kept: ${valueText(sf.DMT_ID_User__c) || 'its current owner'} (DMT_ID_User__c ${owner} is not an active user)`);
            }
        }
        const lineSaved = ['New', 'Will Update', 'Created', 'Updated'].includes(row.__status);
        if (lineSaved && valueText(row.Name).length > NAME_MAX_LENGTH) {
            warnings.push(`Name cut to its first ${NAME_MAX_LENGTH} characters`);
        }
        return warnings;
    }

    /**
     * What the load does to the line's status (same rules as DMT_BulkImportBatch.planStatus):
     * { toDraft, from, target, checks } or null when the status is not touched. New line with a code other than DR:
     * created in Draft, then moved to that status. Existing line not in Draft whose file changes a blocked field, or whose
     * code points to another status: saved in Draft, then moved to the code's status (file value, else the stored one),
     * or back to its previous status; a Closed line without a code stays in Draft. Existing Draft lines keep the Update
     * Line Status button. The move is one update straight to the target (DMT_BatchSanctionAMIWEB), so the only checkpoint
     * it passes is Draft to Proposal: checks = ['passport'] when the target is Proposal. Line staying in Ready to close
     * with a change (line or products): ['readytoclose']. stayDraft = the reasons the move would be rejected
     * (_stayDraftReasons): the line is saved but not moved (DMT_BulkImportBatch.UNIT_STAY_DRAFT) and nothing reopens.
     */
    _statusPlan(row) {
        // CIBGLOBALD-5228 - from the plans of the load (_planEntries); a row that is not in the Lines table is computed
        const entry = this._planEntries().get(row['Line_Id__c']);
        return entry && entry.row === row ? entry.plan : this._computeStatusPlan(row);
    }

    // CIBGLOBALD-5228 - row and plan of every line of the load, by Line_Id__c, once per change of what a plan reads
    _planEntries() {
        return this._memo('plan-entries',
            [this.linesRows, this._sfLinesById, this._statusContext, this._associationClientsByLine, this.childState,
             this.linesState, this.selectedRecordType, this._activeOwnerIds], // CIBGLOBALD-5228 - owner changes (_changedLineFields)
            () => new Map(this.linesRows.map(row => [row['Line_Id__c'], { row, plan: this._computeStatusPlan(row) }])));
    }

    // CIBGLOBALD-5228 - the plan of every line of the load by Line_Id__c
    _plansByLine() {
        const entries = this._planEntries();
        return this._memo('plans', [entries], () => new Map([...entries].map(([lineId, entry]) => [lineId, entry.plan])));
    }

    _computeStatusPlan(row) {
        const plan = this._statusMove(row);
        if (!plan || !plan.target) return plan;
        const reasons = this._stayDraftReasons(row, plan.target);
        return reasons.length > 0 ? { ...plan, stayDraft: reasons, checks: [] } : plan;
    }

    // the status move of the load before the org rules check (see _statusPlan)
    _statusMove(row) {
        const sf       = this._sfLinesById ? this._sfLinesById.get(row['Line_Id__c']) : null;
        const codeText = ('g_line_status_type__c' in row ? row['g_line_status_type__c'] : (sf ? sf.g_line_status_type__c : '')) || '';
        const code       = String(codeText).trim().toUpperCase();
        const codeStatus = STATUS_BY_CODE[code] || null;
        if (!sf) {
            return codeStatus && codeStatus !== 'Draft'
                ? { toDraft: false, from: 'Draft', target: codeStatus, checks: codeStatus === 'Proposal' ? ['passport'] : [] } : null;
        }
        const current = sf.Status__c;
        // an existing Draft line with a code is moved by the Update Line Status button, not by Process
        if (current === 'Draft') {
            return codeStatus && codeStatus !== 'Draft'
                ? { toDraft: false, from: 'Draft', target: codeStatus, byButton: true, checks: [] } : null;
        }
        const changed  = this._changedLineFields(row, sf);
        // a field blocked outside Draft (AvoidEditNotDraft), or a field the rule ApprovalProcessDataEdit
        // rejects in the current status (it reads the new status): both are saved through Draft
        const blocked  = BLOCKED_FILE_COLUMNS.some(column => changed.includes(column))
                         || approvalDataEditReasons({ status: current, closed: sf.Closed__c, allowApprovalEdit: sf.DMT_Allow_Approval_Edit__c },
                                                    changed, this.isTreasury).length > 0;
        const codeMoves = codeStatus !== null && codeStatus !== current;
        if (!blocked && !codeMoves) {
            const productsChange = this._zoneCovers('rlt', row['Line_Id__c']) || this._zoneCovers('lpi', row['Line_Id__c'])
                                   || this._markedByLine('rlt').has(row['Line_Id__c']) || this._markedByLine('lpi').has(row['Line_Id__c']);
            return current === 'Ready to close' && (changed.length > 0 || productsChange)
                ? { toDraft: false, from: current, target: null, checks: ['readytoclose'] } : null;
        }
        let target = codeStatus || current;
        if (!codeStatus && current === 'Closed') target = null;
        return { toDraft: true, from: current, target, checks: target === 'Proposal' ? ['passport'] : [] };
    }

    _statusPlanLabel(plan) {
        if (!plan) return '';
        if (plan.toDraft) return `${plan.from} → Draft${plan.target ? ' → ' + plan.target : ''}`;
        if (plan.target)  return `Draft → ${plan.target}`;
        return '';
    }

    /**
     * The Status Change cell (text, icon, SLDS text colour) of a row: the result of the background
     * status move when there is one (_statusResults: moving / moved / not moved), else the plan of the load. A line the
     * org rules would not let move (plan.stayDraft) shows a warning icon in red.
     */
    _statusCellFields(row) {
        const result = this._statusResults ? this._statusResults.get(row['Line_Id__c']) : null;
        let cell;
        if (row.__status === 'Failed') {
            // CIBGLOBALD-5228 - the batch message of the line (_lineErrorById), in the table instead of a separate list
            cell = { text: `Not saved: ${this._lineErrorById.get(row['Line_Id__c']) || RESULT_NOT_RECEIVED}`, icon: 'utility:error',
                     cls: 'slds-text-color_error' };
        } else if (result && result.state === 'moving') {
            cell = { text: `Moving to ${result.target}…`, icon: 'utility:clock', cls: 'slds-text-color_weak' };
        } else if (result && result.state === 'moved') {
            cell = { text: `Moved to ${result.target}`, icon: 'utility:success', cls: 'slds-text-color_success' };
        } else if (result) {
            // CIBGLOBALD-5228 - the line is saved, only its status did not move: a warning
            cell = { text: `Not moved to ${result.target}: ${result.message}`, icon: 'utility:warning', cls: WARNING_CELL_CLASS, warning: true };
        } else {
            // from Process on, the plan of that moment (_processedPlans): the file rows become Salesforce
            // records, and a plan computed again would describe a move that is not going to happen
            const frozen = this._processedPlans && this.linesState !== 'ready';
            const plan = frozen ? (this._processedPlans.get(row['Line_Id__c']) || null) : this._statusPlan(row);
            // a row Process will reject (DMT_BulkImportBatch.buildUnit), shown before Process
            const saveError = frozen ? null : this._saveError(row);
            // the reason in a short sentence; the org message and its source go to the console once
            if (saveError) {
                this._logReasonsOnce(row['Line_Id__c'], 'will not be saved', [saveError]);
                cell = { text: `Will not be saved: ${saveError.short}`, icon: 'utility:error', cls: 'slds-text-color_error', notSaved: true, // CIBGLOBALD-5228
                         notSavedReason: saveError.short }; // CIBGLOBALD-5228
            } else if (plan && plan.byButton && plan.stayDraft) {
                // the button will not send it: the org rules would reject the move
                this._logReasonsOnce(row['Line_Id__c'], `stays in Draft, Update Line Status will not move it to ${plan.target}`, plan.stayDraft);
                cell = { text: `Stays in Draft, the button will not move it to ${plan.target}: ${reasonShortText(plan.stayDraft)}`,
                         icon: 'utility:warning', cls: WARNING_CELL_CLASS, warning: true }; // CIBGLOBALD-5228
            } else if (plan && plan.byButton) {
                cell = { text: `Draft → ${plan.target} when you click Update Line Status`, icon: 'utility:refresh', cls: 'slds-text-color_weak' };
            } else if (plan && plan.stayDraft) {
                const verb = this.linesIsDone ? 'Stayed' : 'Stays';
                this._logReasonsOnce(row['Line_Id__c'], `stays in Draft, not moved to ${plan.target}`, plan.stayDraft);
                cell = { text: `${plan.toDraft ? plan.from + ' → ' : ''}${verb} in Draft, not moved to ${plan.target}: ${reasonShortText(plan.stayDraft)}`,
                         icon: 'utility:warning', cls: WARNING_CELL_CLASS, warning: true }; // CIBGLOBALD-5228
            } else {
                const text = this._statusPlanLabel(plan);
                cell = { text, icon: text ? 'utility:forward' : '', cls: '' };
            }
        }
        // CIBGLOBALD-5228 - a row that is saved shows its warnings in orange after the status text; a row that is not
        // saved (red) shows only why
        const warnings = cell.cls === 'slds-text-color_error' ? [] : this._lineWarnings(row);
        const warned = cell.warning === true || warnings.length > 0;
        if (warned) {
            cell = { ...cell, text: [cell.text, ...warnings].filter(Boolean).join(' · '), icon: 'utility:warning', cls: WARNING_CELL_CLASS };
        }
        return { __statusPlan: cell.text, __statusPlanIcon: cell.icon, __statusPlanClass: cell.cls, __notSaved: cell.notSaved === true, // CIBGLOBALD-5228
                 __notSavedReason: cell.notSavedReason || '', __warning: warned }; // CIBGLOBALD-5228 - the products of the line say it (_lineProblems)
    }

    /**
     * The error Process would reject the row with (bulkImportRules.rowSaveError, a copy of
     * DMT_BulkImportBatch.buildUnit), or null: the line columns when the line is saved (not No Changes, same as
     * _buildUnits), its client (found by getStatusContext, the same query as the batch) and the product rows the load
     * sends for it. Unknown context (getStatusContext failed): null, the batch still checks.
     */
    _saveError(row) {
        // CIBGLOBALD-5228 - a Line ID on more than one Salesforce line: DMT_BulkImportBatch refuses it (same message)
        const sfCount = this._sfLineCountByKey ? (this._sfLineCountByKey.get(lineKey(row['Line_Id__c'])) || 0) : 0;
        if (sfCount > 1) {
            return { message: `Line_Id__c ${row['Line_Id__c']} is used by ${sfCount} lines in Salesforce: fix the duplicate lines in Salesforce first.`,
                     source: 'Apex DMT_BulkImportBatch.buildUnit', short: `Line ID used by ${sfCount} lines in Salesforce` };
        }
        const context = this._statusContext;
        if (!context || !context.fileValueRules) return null;
        const lineId = row['Line_Id__c'];
        const sf = this._sfLinesById ? this._sfLinesById.get(lineId) : null;
        const clientTypeByCode = context.clientTypeByCode || {};
        // CIBGLOBALD-5228 - the line once saved (the old amount column of the file is Amount__c, DMT_BulkImportBatch.buildLine),
        // its Booking Unit Risk Analyst, and the terms it has once saved when the save sends it to Draft
        const saved = field => {
            if (field === 'Amount__c' && LEGACY_AMOUNT_COLUMN in row && valueText(row[LEGACY_AMOUNT_COLUMN]) !== '') return row[LEGACY_AMOUNT_COLUMN];
            return field in row ? row[field] : (sf ? sf[field] : '');
        };
        const analyst = sf && sf.DMT_Booking_Unit_Risk_Analyst__c
            ? { entific: sf.DMT_Booking_Unit_Risk_Analyst__r ? sf.DMT_Booking_Unit_Risk_Analyst__r.DMT_Entific__c : '' } : null;
        const plan = this._statusPlan(row);
        const line = row.__status === 'No Changes' ? null
            : { row, isNewLine: !sf, clientFound: code => code.toUpperCase() in clientTypeByCode,
                saved, isTreasury: this.isTreasury, analyst, // CIBGLOBALD-5228
                toDraftTerms: plan && plan.toDraft ? this._savedChildRows('rlt', lineId) : null }; // CIBGLOBALD-5228
        const productRows = zone => (this._zoneCovers(zone, lineId) ? this._replacementRows(zone, lineId) : null);
        const error = rowSaveError(line, productRows('rlt'), productRows('lpi'), context.fileValueRules);
        // CIBGLOBALD-5228 - the no-change update of a Ready to close line whose products change also runs the flow DMT_BeforeCreateLine
        const recheck = !line && sf && plan && (plan.checks || []).includes('readytoclose');
        return error || (recheck ? bookingAnalystReason(saved('Booking_Geography__c'), analyst) : null);
    }

    // console.info of the reasons a cell shows (bulkImportRules.logRuleReasons), each reason once per line
    // in a load, so the console has the org message and its source without repeating at every redraw
    _logReasonsOnce(lineId, what, reasons) {
        this._loggedReasons = this._loggedReasons || new Set();
        const fresh = reasons.filter(r => !this._loggedReasons.has(`${lineId}|${what}|${r.message}`));
        fresh.forEach(r => this._loggedReasons.add(`${lineId}|${what}|${r.message}`));
        if (fresh.length > 0) logRuleReasons(lineId, what, fresh);
    }

    // redraws the Status Change cells of the preview rows (after a background result)
    _refreshStatusCells() {
        const rowsById = new Map(this.linesRows.map(r => [r['Line_Id__c'], r]));
        this.linesPreviewRows = this.linesPreviewRows.map(flat => {
            const row = rowsById.get(flat['Line_Id__c']);
            return row ? { ...flat, ...this._statusCellFields(row) } : flat;
        });
    }

    /**
     * Why the org would reject moving the line from Draft to target after the load: the values the line
     * has once saved (file column if present, else Salesforce), its products once saved, and the copies of the org rules
     * in bulkImportRules.js (each names its exact source). Empty = the move is tried. Unknown context (getStatusContext
     * failed): no reason, the move is tried.
     */
    _stayDraftReasons(row, target) {
        const context = this._statusContext;
        if (!context || !target || target === 'Draft') return [];
        const lineId = row['Line_Id__c'];
        const sf     = this._sfLinesById ? this._sfLinesById.get(lineId) : null;
        const saved  = field => (field in row ? valueText(row[field]) : valueText(sf ? sf[field] : ''));
        const code   = valueText('g_line_status_type__c' in row ? row['g_line_status_type__c'] : (sf ? sf.g_line_status_type__c : '')).toUpperCase();
        const terms  = this._savedChildRows('rlt', lineId);
        const reasons = [
            ...stepRuleReasons(target, context.profileName),
            ...termContinuityReasons(terms, saved('Booking_Geography__c')), // CIBGLOBALD-5228
            ...prospectReasons(target, code, this._savedClientRecordType(row, sf))
        ];
        const clientType = this._savedClientType(row, sf, saved);
        if (this.isTreasury) {
            const clients = (this._associationClientsByLine && this._associationClientsByLine.get(lineId)) || [];
            return [...reasons, ...treasuryFlowReasons({
                bookingGeography: saved('Booking_Geography__c'), endDate: saved('End_Date__c'), clientType,
                fdAmount: saved('FD_Amount__c'), dvpAmount: saved('DvP_Amount__c'), waiver: saved('Waiver__c')
            }, this._savedChildRows('lpi', lineId), terms, clients)];
        }
        // Other Products: the line amount comes from the old amount column of the file, else Salesforce
        const amount = LEGACY_AMOUNT_COLUMN in row && valueText(row[LEGACY_AMOUNT_COLUMN]) !== ''
            ? row[LEGACY_AMOUNT_COLUMN] : (sf ? sf.Amount__c : null);
        const line = { clientType, typeOfRisk: saved('DMT_LastLevelId__c'), amount };
        return [...reasons, ...otherProductsFlowReasons(line), ...productsTotalReasons(line, terms, target, code)];
    }

    // the products of the line once saved: the replacement rows when the load replaces them, else the
    // Salesforce records
    _savedChildRows(zone, lineId) {
        return this._replacementRows(zone, lineId) || this._zoneIndex(zone).sfRowsByLine.get(lineId) || []; // CIBGLOBALD-5228
    }

    // DMT_Line__c.Client_Type__c once saved (formula order: Golden_Code__c, Custom_Association__c, client)
    _savedClientType(row, sf, saved) {
        if (saved('Golden_Code__c') !== '') return 'Golden';
        if (sf && sf.Custom_Association__c) return 'Custom';
        const code = valueText(row['Client_Code__c']).toUpperCase();
        if (code) return this._statusContext.clientTypeByCode[code] || '';
        return sf ? (sf.Client_Type__c || '') : '';
    }

    // record type DeveloperName of the line's client once saved (file Client_Code__c, else Salesforce)
    _savedClientRecordType(row, sf) {
        const code = valueText(row['Client_Code__c']).toUpperCase();
        if (code) return (this._statusContext.clientRecordTypeByCode || {})[code] || '';
        return sf && sf.Client__r && sf.Client__r.RecordType ? sf.Client__r.RecordType.DeveloperName || '' : '';
    }

    // ── Process ───────────────────────────────────────────────────────────────

    /**
     * One unit per line for DMT_BulkImportController.processImport (keys = DMT_BulkImportBatch.UNIT_*):
     * the line row (updated unless No Changes) and, when that table has file rows for the line, its Risk Line Terms /
     * Line Product Items rows (the line's records of that object are replaced). Lines with nothing to save are left out.
     */
    _buildUnits() {
        // CIBGLOBALD-5228 - once per change of the load: the Process button and Update Line Status read it at every render
        return this._memo('units', [this.linesRows, this._plansByLine(), this.childState, this.linesState, this.selectedRecordType],
            () => this._computeUnits());
    }

    _computeUnits() {
        const rltMarks = this._markedByLine('rlt');
        const lpiMarks = this._markedByLine('lpi');
        const units = [];
        this.linesRows.forEach(row => {
            const lineId     = row['Line_Id__c'];
            const updateLine = row.__status !== 'No Changes';
            const rltDelete = rltMarks.get(lineId); // records removed one by one
            const lpiDelete = lpiMarks.get(lineId);
            const rltLoaded = this._zoneCovers('rlt', lineId);
            const lpiLoaded = this._zoneCovers('lpi', lineId);
            if (!updateLine && !rltLoaded && !lpiLoaded && !rltDelete && !lpiDelete) return;
            const unit = { line: this._cleanRow(row), rowNumber: row.__rowIndex, updateLine };
            const plan = this._statusPlan(row); // a move the org rules would reject is not tried
            if (plan && plan.stayDraft && !plan.byButton) unit.stayDraft = true;
            if (rltLoaded) unit.rlt = this._replacementRows('rlt', lineId); // maybe empty: all deleted
            if (lpiLoaded) unit.lpi = this._replacementRows('lpi', lineId);
            if (rltDelete) unit.rltDelete = rltDelete; // DMT_BulkImportBatch.UNIT_RLT_DELETE
            if (lpiDelete) unit.lpiDelete = lpiDelete; // DMT_BulkImportBatch.UNIT_LPI_DELETE
            units.push(unit);
        });
        return units;
    }

    /**
     * A products table is part of the load when a file or a pasted table was loaded in its zone (Line
     * Product Items only for Treasury lines). Requirement point 2: then it is the complete list for every line of the load;
     * a line without rows in it loses all its records of that object. A table not loaded leaves that object untouched.
     */
    _zoneLoaded(zone) {
        // CIBGLOBALD-5228 - after Process the file rows are Salesforce records (only failed lines keep theirs, Not Created)
        return (zone !== 'lpi' || this.isTreasury) && !!this.childState[zone].fileName && !this.linesIsDone;
    }

    // the loaded table applies to this line (every line of the load, or after Process only the failed ones)
    _zoneCovers(zone, lineId) {
        const lineIds = this.childState[zone].lineIds;
        return this._zoneLoaded(zone) && (!lineIds || lineIds.has(lineId));
    }

    // the rows the line will have of that object after the load: the file rows (maybe none) when the
    // table is loaded, null when the object is not touched
    _replacementRows(zone, lineId) {
        if (this._zoneCovers(zone, lineId)) return this._fileRowsByLine(zone).get(lineId) || [];
        const marked = this._markedByLine(zone).get(lineId);
        if (!marked) return null;
        // records removed one by one: the line keeps its other Salesforce records
        return (this._zoneIndex(zone).sfRowsByLine.get(lineId) || []).filter(r => !marked.includes(r.__sfId)); // CIBGLOBALD-5228
    }

    _fileRowsByLine(zone) {
        return this._zoneIndex(zone).fileRowsByLine; // CIBGLOBALD-5228 - built once per change of the table
    }

    // one background job at a time on the lines of the load: the load (Process), the status moves
    // (Process or Update Line Status) and Add OU write the same lines, so each button waits for the others to finish
    get _backgroundJobRunning() {
        return this.linesState === 'submitting' || this.linesState === 'processing'
               || this.lineStatusUpdateState !== 'idle' || this.ouState === 'running'
               || (this._statusMoves.length > 0 && !this._statusDone);
    }

    // while a job runs the screen waits: loading controls disabled, drop zones greyed, paste, drop,
    // row actions and Undo ignored; the progress bar and texts stay visible
    get isBusy() { return this._backgroundJobRunning; }

    // true (with a toast) when an action must wait for the running job
    _waitForJob() {
        if (!this.isBusy) return false;
        this._toast('Please wait', this.busyText, 'info');
        return true;
    }

    get busyText() {
        if (this.linesState === 'submitting' || this.linesState === 'processing') return 'Processing the lines. Please wait until it finishes.';
        if (this.ouState === 'running') return 'Adding the OU participants. Please wait until it finishes.';
        return `${this.statusProgressText || 'Moving statuses.'} Please wait until it finishes.`;
    }

    get processDisabled() {
        return this.linesState !== 'ready' || this._buildUnits().length === 0 || this._backgroundJobRunning
            || !!this.loadTooLargeText; // CIBGLOBALD-5228
    }

    // CIBGLOBALD-5228 - the Process request of the load, built once per change of the load (_buildUnits)
    _unitsJson() {
        const units = this._buildUnits();
        return this._memo('units-json', [units], () => JSON.stringify(units));
    }

    // CIBGLOBALD-5228 - shown next to Process as soon as the files are loaded: the request must stay under what Lightning
    // accepts (MAX_PROCESS_JSON_CHARS), which a load under the line cap can pass when its lines have many products
    get loadTooLargeText() {
        if (this.linesState !== 'ready' || this._buildUnits().length === 0) return '';
        const size = this._unitsJson().length;
        return size > MAX_PROCESS_JSON_CHARS
            ? `This load is too large for one Process: its lines and products take ${Math.ceil(size / 1000)} KB and the maximum is ${MAX_PROCESS_JSON_CHARS / 1000} KB. Remove lines, or Start Over and load the files in parts.`
            : '';
    }

    async processImport() {
        const units = this._buildUnits();
        if (units.length === 0 || this.loadTooLargeText) return; // CIBGLOBALD-5228 - the button is disabled with the reason
        const unitsJson = this._unitsJson(); // CIBGLOBALD-5228

        this.linesState     = 'submitting';
        this.linesJobId     = this._newJobId();
        this.linesProcessed = 0;
        this.linesTotal     = units.length;
        // New lines submitted → allow launching Update Line Status again for them
        this.lineStatusUpdateState = 'idle';
        // one OU per load: an OU already added to every line of this Process stays (locked, with its
        // result); lines it did not reach (pasted after Add OU) open Add OU again
        const ouCoversLoad = this.ouState === 'done' && !!this._ouLineIds
                             && this.linesRows.every(r => this._ouLineIds.has(r['Line_Id__c']));
        if (!ouCoversLoad) {
            this.ouState = 'idle';
            this.ouResultText = '';
        }

        // features that will reopen (4811 check) and lines whose status continues in the background
        const plans = this.linesRows.map(row => ({ row, plan: this._statusPlan(row) })).filter(p => p.plan);
        this._processedPlans = new Map(plans.map(p => [p.row['Line_Id__c'], p.plan])); // frozen plans
        this._snapshotChildChanges(units); // Created / Deleted badges after Process
        // lines the status move after the load handles (only lines sent in a unit): its result comes with
        // this jobId (Phase STATUS)
        const sentLineIds = new Set(units.map(u => u.line['Line_Id__c']));
        this._statusResults = new Map();
        // CIBGLOBALD-5228 - the result of this Process starts empty
        this._rowErrors = new Map();
        this._sentLineIds = sentLineIds;
        this._finishingLoad = false;
        // CIBGLOBALD-5228 - each Process follows only its own moves
        this._statusMoves = [];
        this._statusDone = false;
        this._pendingMoves = plans.filter(p => p.plan.target && !p.plan.stayDraft && !p.plan.byButton && sentLineIds.has(p.row['Line_Id__c']))
            .map(p => ({ lineId: p.row['Line_Id__c'], target: p.plan.target }));
        if (this._pendingMoves.length > 0) {
            await this._watchStatusMoves(this.linesJobId, this._pendingMoves);
        }
        const reopens = await this._previewReopens(plans);
        if (reopens.length > 0) {
            this._toast('Features that will reopen', listText(reopens, REOPEN_TOAST_LINES, ' | '), 'warning'); // CIBGLOBALD-5228
        }

        this._subscribeProgress(this.linesJobId, 'lines');

        processImportApex({ unitsJson, jobId: this.linesJobId, recordTypeName: this.selectedRecordType }) // CIBGLOBALD-5228
            .then(asyncJobId => {
                this.linesState = 'processing';
                this._loadJobCompleted = false;
                // the end of the load is also read from its job (_onLoadJobDone)
                this._loadAsyncJobId = asyncJobId;
                this._pollJob(PHASE_PROCESS, () => Promise.resolve(asyncJobId), state => this._onLoadJobDone(state));
            })
            .catch(e => {
                console.error('processImport error', e);
                this.linesState = 'idle';
                this._unsubscribe(this.linesSubscription);
                this._endWatch(PHASE_STATUS);
                this._toast('Process failed', (e && e.body && e.body.message) || 'Unexpected error');
            });
    }

    /**
     * The 4811 check (DMT_ApprovalChangeStep_Handler.previewCompareUnsavedChanges) for every checkpoint
     * a line passes with this load: the line values the file changes and its product rows (Salesforce records replaced =
     * deleted, file rows = new). One line at a time (9 SOQL per check). Saves nothing; a failed check counts as no reopen.
     * @returns one entry per line with features to reopen: 'Line_Id__c: feature, feature'
     */
    async _previewReopens(plans) {
        // CIBGLOBALD-5228 - REOPEN_CHECK_PARALLEL lines at a time; the result keeps the order of the lines
        const checks = plans.filter(({ row, plan }) => this._sfLinesById && this._sfLinesById.get(row['Line_Id__c']) && plan.checks.length > 0);
        const results = new Array(checks.length).fill(null);
        let next = 0;
        const checkLine = async index => {
            const { row, plan } = checks[index];
            const sf = this._sfLinesById.get(row['Line_Id__c']);
            const unsavedValues = this._unsavedLineValues(row, sf);
            const unsavedRows   = this._unsavedChildRows(row['Line_Id__c']);
            const featureNames  = new Set();
            for (const caseTypeToCheck of plan.checks) {
                try {
                    // eslint-disable-next-line no-await-in-loop
                    const features = await previewCompareUnsavedChangesApex({ recordId: sf.Id, caseTypeToCheck, unsavedValues, unsavedRows });
                    (features || []).forEach(f => featureNames.add(f.featureName));
                } catch (e) {
                    console.error('reopen check failed', row['Line_Id__c'], caseTypeToCheck, e);
                }
            }
            if (featureNames.size > 0) results[index] = `${row['Line_Id__c']}: ${[...featureNames].join(', ')}`;
        };
        const worker = async () => {
            while (next < checks.length) {
                const index = next++;
                // eslint-disable-next-line no-await-in-loop
                await checkLine(index);
            }
        };
        await Promise.all(Array.from({ length: Math.min(REOPEN_CHECK_PARALLEL, checks.length) }, worker));
        return results.filter(Boolean);
    }

    // field API name -> value of the line fields the file changes, typed as the check expects
    _unsavedLineValues(row, sf) {
        const values = {};
        this._changedLineFields(row, sf).filter(field => field !== 'Amount__c').forEach(field => {
            const v = normaliseValue(LINE_COMPARE_FIELDS[field], row[field]);
            values[field] = LINE_COMPARE_FIELDS[field] === 'boolean' ? v === 'true' : (v === '' ? null : v);
        });
        if (LEGACY_AMOUNT_COLUMN in row && valueText(row[LEGACY_AMOUNT_COLUMN]) !== '') {
            values.Amount__c = normaliseValue('number', row[LEGACY_AMOUNT_COLUMN]);
        }
        return values;
    }

    // product rows of the line as the check expects ({objectApiName, rowId, values, deleted})
    _unsavedChildRows(lineId) {
        const rows = [];
        Object.keys(CHILD_ZONES).forEach(zone => {
            if (zone === 'lpi' && !this.isTreasury) return;
            const objectApiName = CHILD_ZONES[zone].objectApiName;
            // records removed one by one: only those are deleted, nothing new
            const marked = this._markedByLine(zone).get(lineId);
            if (marked) {
                marked.forEach(rowId => rows.push({ objectApiName, rowId, deleted: true }));
                return;
            }
            const fileRows = this._replacementRows(zone, lineId); // every record replaced when loaded
            if (!fileRows) return;
            (this._zoneIndex(zone).sfRowsByLine.get(lineId) || []) // CIBGLOBALD-5228
                .forEach(r => rows.push({ objectApiName, rowId: r.__sfId, deleted: true }));
            fileRows.forEach(fileRow => {
                const values = {};
                Object.keys(fileRow).forEach(k => {
                    const v = valueText(fileRow[k]);
                    if (/^(true|false)$/i.test(v))            values[k] = v.toLowerCase() === 'true';
                    else if (/^-?\d+([.,]\d+)?$/.test(v))    values[k] = v.replace(',', '.');
                    else                                      values[k] = v === '' ? null : v;
                });
                rows.push({ objectApiName, values });
            });
        });
        return rows;
    }

    /**
     * After Process: the file rows of the lines saved are now Salesforce records, so the child tables
     * reload from Salesforce; file rows of failed lines stay (Not Created).
     */
    async _reloadChildrenAfterProcess(failedIds) {
        ['rlt', 'lpi'].forEach(zone => {
            const state = this.childState[zone];
            const fileRows = state.fileRows.filter(r => failedIds.has(r.__lineId));
            // CIBGLOBALD-5228 - no retry after Process (Start Over): the file rows left are shown as Not Created, the records
            // the load deleted leave the table until it reloads (they show from the copy taken at Process)
            const deletedIds = new Set(this._deletedChildRows(zone).map(r => r.__sfId));
            this._setChildState(zone, { fileRows, sfRows: state.sfRows.filter(r => !deletedIds.has(r.__sfId)), lineIds: null });
        });
        const lineIds = this.linesRows.map(r => r['Line_Id__c']).filter(Boolean);
        try {
            const [terms, items] = await Promise.all([
                getExistingTermsForLinesApex({ lineIds }),
                getExistingProductItemsForLinesApex({ lineIds })
            ]);
            this._setSfChildren('rlt', terms);
            this._setSfChildren('lpi', items);
        } catch (e) {
            console.error('reload children failed', e);
            // CIBGLOBALD-5228 - the products tables cannot show the records the load created
            this._toast('Products not read again', 'The load ended, but the products of the lines could not be read from Salesforce: the products tables do not show the records created. Check them on the lines.', 'warning');
        }
    }

    // ── Platform Events ───────────────────────────────────────────────────────

    _subscribeProgress(jobId, section) {
        subscribe(EVENT_CHANNEL, -1, event => {
            this._handleProgressEvent(event, jobId, section);
        }).then(sub => {
            if (section === 'lines')    this.linesSubscription    = sub;
        });
    }

    /**
     * The load job ended (polled). When its COMPLETED event did not arrive within EVENT_GRACE_MS, the
     * screen ends Process anyway: the job state is shown and the row-by-row result is missing (lost event); the status
     * move of the load is still followed by its job.
     */
    _onLoadJobDone(state) {
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        setTimeout(() => {
            if (this.linesState !== 'processing' || this._finishingLoad) return; // CIBGLOBALD-5228
            this._loadJobCompleted = state.status === 'Completed'; // Update Line Status and Add OU stay available
            const failed = state.status !== 'Completed' || state.errors > 0;
            // an Unknown job (not readable, or without progress for POLL_STALL_MS) says why
            const detail = state.status === 'Unknown' ? `Job status unknown (${state.extendedStatus})`
                : `Job ${state.status}${state.errors ? `, ${state.errors} failed part(s): ${state.extendedStatus}` : ''}`;
            // CIBGLOBALD-5228 - the result comes from the message of each part and from Salesforce (new lines)
            this._toast(failed ? 'The load ended with errors' : 'The load ended',
                `${detail}. The final message of the load did not reach the screen: the result shown comes from the message of each part and, for the new lines, from Salesforce. Check the updated lines in Salesforce.`,
                failed ? 'error' : 'warning');
            this._finishLoad(null, false);
        }, EVENT_GRACE_MS);
    }

    // progress of Process (lines and their products, one unit per line)
    _handleProgressEvent(event, expectedJobId, section) {
        const payload = event.data.payload;
        if (payload.Job_Id__c !== expectedJobId || section !== 'lines') return;
        // the status move after the load reports with the same jobId (Phase STATUS, _watchStatusMoves)
        if (payload.Phase__c !== PHASE_PROCESS) return;

        const status    = payload.Status__c;

        this.linesProcessed    = payload.Processed__c || 0;
        this.linesTotal        = payload.Total__c || 0;
        this.linesSuccessCount = payload.Success_Count__c || 0;
        this.linesErrorCount   = payload.Error_Count__c || 0;
        // CIBGLOBALD-5228 - each part (chunk) sends its own failed rows, the final event all that fit in its field
        this._collectRowErrors(this._parseErrors(payload.Errors_JSON__c));

        if (status === 'COMPLETED' || status === 'FAILED') {
            this._finishLoad(payload.Error_Count__c || 0, true); // CIBGLOBALD-5228
        }
    }

    // CIBGLOBALD-5228 - failed rows of the load, once each (a row comes in its chunk's event and in the final one)
    _collectRowErrors(errors) {
        errors.forEach(e => {
            const key = `${e.row}|${e.id}|${e.message}`;
            if (!this._rowErrors.has(key)) this._rowErrors.set(key, e);
        });
    }

    /**
     * CIBGLOBALD-5228 - the end of Process, from its final event (errorCount = failed rows the load counted) or, when
     * that event is lost, from the job (errorCount null). Failed rows = the ones the events brought. When fewer reached
     * the screen than the load counted, or without the final event, the new lines are looked up in Salesforce: a new line
     * that does not exist failed. Then the table shows the result, the products reload and the status move after the load
     * is followed.
     */
    async _finishLoad(errorCount, finalEvent) {
        if (this._finishingLoad) return;
        this._finishingLoad = true;
        this._unsubscribe(this.linesSubscription);
        const errors = [...this._rowErrors.values()];
        const failedIds = new Set(errors.map(e => e.id).filter(Boolean));
        if (!finalEvent || errorCount > errors.length) {
            (await this._newLinesNotSaved(failedIds)).forEach(row => {
                failedIds.add(row['Line_Id__c']);
                errors.push({ row: row.__rowIndex, id: row['Line_Id__c'], label: row.Name || '', message: RESULT_NOT_RECEIVED });
            });
        }
        errors.sort((a, b) => (a.row || 0) - (b.row || 0));
        const sentFailed = [...failedIds].filter(lineId => this._sentLineIds.has(lineId)).length;
        this.linesErrorCount   = Math.max(errorCount || 0, sentFailed);
        this.linesSuccessCount = Math.max(this._sentLineIds.size - this.linesErrorCount, 0);
        this.linesResultErrors = errors;
        // CIBGLOBALD-5228 - the first batch message of each failed line, shown in its Validation / Status Change cell
        const lineErrorById = new Map();
        errors.forEach(e => { if (e.id && !lineErrorById.has(e.id)) lineErrorById.set(e.id, String(e.message || '').replace(/^Not saved:\s*/i, '')); });
        this._lineErrorById    = lineErrorById;
        this.linesFailedIds    = failedIds;
        this.linesState        = 'done';
        if (errorCount > errors.length) {
            // failed rows of lines that existed: the screen cannot tell which, Salesforce has them as before the load
            this._toast('Some failed rows did not reach the screen',
                `${errorCount - errors.length} failed row(s) of the load are not in the list: their lines may show as Updated. Check the lines in Salesforce or the exception log.`,
                'warning');
        }

        // Update the Status column in the existing preview table — don't replace it
        this._updateSubmissionStatuses('lines', failedIds);

        // CIBGLOBALD-5228 - Salesforce Ids of the lines created now, for their Open link
        const createdIds = this.linesRows
            .filter(r => r.__status === 'Created')
            .map(r => r['Line_Id__c'])
            .filter(Boolean);
        if (createdIds.length > 0) this._backfillCreatedLineUrls(createdIds);
        this._reloadChildrenAfterProcess(failedIds);
        // automatic status change after the load (DMT_BatchSanctionAMIWEB), one line at a time: the
        // lines saved now wait for its result (Phase STATUS); the failed ones were not saved, so they do not move
        const moves = (this._pendingMoves || []).filter(m => !failedIds.has(m.lineId));
        if (moves.length === 0) {
            // no line left to move (every line with a status code failed to save): the wait started at
            // Process ends here, otherwise the screen stays busy (Start Over disabled)
            this._endWatch(PHASE_STATUS);
            this._statusMoves = [];
            this._statusDone = true;
            this.statusProgressText = '';
            // CIBGLOBALD-5228 - the end of the import (the tables show the result); without the final event _onLoadJobDone told it
            if (finalEvent) this._toast('Import finished', 'The result of each row is in the tables.', 'success');
        } else {
            this._startStatusWait(moves, this._statusJobOfLoad(this._loadAsyncJobId));
            // CIBGLOBALD-5228 - one toast: the end of the import and the status move still running in the background
            this._toast(finalEvent ? 'Import finished' : 'Status update running in the background',
                `${finalEvent ? 'The result of each row is in the tables. ' : ''}${moves.length} line(s) still move to their status in the background; the result will show in the Validation / Status Change column.`,
                finalEvent ? 'success' : 'info');
        }
    }

    // CIBGLOBALD-5228 - new lines sent to Process that are not failed but do not exist in Salesforce (their failed row
    // did not reach the screen); none when Salesforce cannot be read
    async _newLinesNotSaved(failedIds) {
        const rows = this.linesRows.filter(r => r.__status === 'New' && this._sentLineIds.has(r['Line_Id__c'])
                                               && !failedIds.has(r['Line_Id__c']));
        if (rows.length === 0) return [];
        try {
            const found = new Set((await queryCreatedLinesApex({ lineIds: rows.map(r => r['Line_Id__c']) })).map(r => r.Line_Id__c));
            return rows.filter(r => !found.has(r['Line_Id__c']));
        } catch (e) {
            console.error('check of the new lines failed', e);
            return [];
        }
    }

    // ── Background results (status move, Update Line Status, Add OU) ──────────────────────────────

    /**
     * Follows one job (key PROCESS / STATUS / OU): every POLL_MS reads its AsyncApexJob (getJobState) and calls onDone
     * with the state once it is Completed, Failed or Aborted. getAsyncId resolves the job Id (null while it does not exist
     * yet). After POLL_MAX_FAILURES failed reads, or when the job never appears, onDone gets status 'Unknown'.
     */
    _pollJob(key, getAsyncId, onDone) {
        this._stopPoll(key);
        // CIBGLOBALD-5228 - lastChange / lastState: when the job's state or progress last changed (POLL_STALL_MS)
        const poll = { timer: null, failures: 0, lastChange: Date.now(), lastState: '' };
        this._polls = this._polls || {};
        this._polls[key] = poll;
        const finish = state => {
            if (this._polls[key] !== poll) return;
            this._stopPoll(key);
            onDone(state);
        };
        const tick = async () => {
            if (this._polls[key] !== poll) return;
            try {
                const asyncJobId = await getAsyncId();
                if (asyncJobId === false) {
                    finish({ status: 'Unknown', errors: 0, extendedStatus: 'the job did not start' });
                    return;
                }
                if (asyncJobId) {
                    const state = await getJobStateApex({ asyncJobId });
                    poll.failures = 0;
                    if (JOB_END_STATES.includes(state.status)) {
                        finish(state);
                        return;
                    }
                    // CIBGLOBALD-5228 - a job that moves on (status or parts done) is followed as long as it runs
                    const progress = `${state.status}|${state.processed}`;
                    if (progress !== poll.lastState) {
                        poll.lastState = progress;
                        poll.lastChange = Date.now();
                    }
                }
            } catch (e) {
                console.error('job state read failed', key, e);
                poll.failures++;
                if (poll.failures >= POLL_MAX_FAILURES) {
                    finish({ status: 'Unknown', errors: 0, extendedStatus: 'the job state could not be read' });
                    return;
                }
            }
            // safety net: the screen does not wait for ever; the onDone handlers read the result from the org
            if (Date.now() - poll.lastChange > POLL_STALL_MS) { // CIBGLOBALD-5228
                finish({ status: 'Unknown', errors: 0, extendedStatus: 'no progress for 10 minutes' });
                return;
            }
            // eslint-disable-next-line @lwc/lwc/no-async-operation
            poll.timer = setTimeout(tick, POLL_MS);
        };
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        poll.timer = setTimeout(tick, POLL_MS);
    }

    _stopPoll(key) {
        const poll = this._polls && this._polls[key];
        if (!poll) return;
        clearTimeout(poll.timer);
        delete this._polls[key];
    }

    // The status job a load started (DMT_BulkImportController.getStatusJobAfterLoad); false when it does not appear
    // within STATUS_JOB_FIND_MS
    _statusJobOfLoad(loadAsyncJobId) {
        const started = Date.now();
        let found = null;
        return async () => {
            if (found) return found;
            found = await getStatusJobAfterLoadApex({ loadAsyncJobId });
            if (!found && Date.now() - started > STATUS_JOB_FIND_MS) return false;
            return found;
        };
    }

    /**
     * Subscribes to the events of one background job (Job_Id__c + Phase__c of DMT_BulkImportProgress__e): progress and
     * row messages. One subscription per phase. Returns false when the subscription fails (the job is still followed by
     * polling).
     */
    async _watchJob(jobId, phase, onEvent) {
        this._endWatch(phase);
        const watch = { jobId, sub: null };
        this._watches = this._watches || {};
        this._watches[phase] = watch;
        try {
            watch.sub = await subscribe(EVENT_CHANNEL, -1, event => {
                const payload = event.data.payload;
                if (payload.Job_Id__c !== jobId || payload.Phase__c !== phase || this._watches[phase] !== watch) return;
                onEvent(payload);
            });
            return true;
        } catch (e) {
            console.error('background result subscription failed', phase, e);
            delete this._watches[phase];
            return false;
        }
    }

    _endWatch(phase) {
        const watch = this._watches && this._watches[phase];
        if (!watch) return;
        this._unsubscribe(watch.sub);
        delete this._watches[phase];
    }

    _endAllWatches() {
        this._endWatch(PHASE_STATUS);
        [PHASE_PROCESS, PHASE_STATUS, 'OU'].forEach(key => this._stopPoll(key));
    }

    /**
     * Events of the status move of the given lines ({ lineId, target }): progress in statusProgressText; the COMPLETED /
     * FAILED event ends it with the row messages (_finishStatusMoves). The job is followed by _startStatusWait.
     */
    async _watchStatusMoves(jobId, moves) {
        // the list can shrink when the load ends (_startStatusWait drops the lines that failed to save)
        this._statusMoves = moves;
        return this._watchJob(jobId, PHASE_STATUS, payload => {
            if (payload.Status__c === 'IN_PROGRESS') {
                this.statusProgressText = `Moving statuses: ${payload.Processed__c || 0} of ${this._statusMoves.length} line(s) done.`;
                return;
            }
            this._finishStatusMoves(this._statusMoves, this._parseErrors(payload.Errors_JSON__c),
                payload.Status__c === 'FAILED' ? { status: 'Failed', errors: 1, extendedStatus: '' } : null);
        });
    }

    // The lines wait for their move (cells 'Moving'); the job (getAsyncId) is polled and, when it ends without the final
    // event, the result is read from Salesforce
    _startStatusWait(moves, getAsyncId) {
        this._statusMoves = moves;
        this._statusDone = false;
        // CIBGLOBALD-5228 - a new map, never edited in place (_buttonPlans keeps its result until the map changes)
        const results = new Map(this._statusResults);
        moves.forEach(m => results.set(m.lineId, { state: 'moving', target: m.target }));
        this._statusResults = results;
        this.statusProgressText = `Moving statuses: 0 of ${moves.length} line(s) done.`;
        this._refreshStatusCells();
        this._pollJob(PHASE_STATUS, getAsyncId, state => {
            // eslint-disable-next-line @lwc/lwc/no-async-operation
            setTimeout(() => this._finishStatusMoves(this._statusMoves, [], state), EVENT_GRACE_MS);
        });
    }

    /**
     * The end of a status move (event or job), once: the status of each line is read from Salesforce, so the cell shows
     * what really happened (moved, or not moved with the row message, the job's error, or the line's current status). One
     * final toast: success when every line moved, error otherwise.
     */
    async _finishStatusMoves(moves, errors, jobState) {
        if (this._statusDone) return;
        this._statusDone = true;
        this._endWatch(PHASE_STATUS);
        this._stopPoll(PHASE_STATUS);
        const messageById = new Map(errors.filter(e => e.id).map(e => [e.id, e.message]));
        const general = [...errors.filter(e => !e.id).map(e => e.message),
                         jobState && jobState.extendedStatus ? jobState.extendedStatus : ''].filter(Boolean).join(' ');
        const statusById = new Map();
        let readFailed = false;
        try {
            const records = await getExistingLinesApex({ lineIds: moves.map(m => m.lineId) });
            records.forEach(r => statusById.set(r.Line_Id__c, r.Status__c));
            // the screen keeps the lines as they are now (a moved line is no longer a Draft line to move)
            // CIBGLOBALD-5228 - a new map, never edited in place (the status plans are kept until it changes)
            if (this._sfLinesById) {
                const sfLinesById = new Map(this._sfLinesById);
                records.forEach(r => sfLinesById.set(r.Line_Id__c, r));
                this._sfLinesById = sfLinesById;
            }
        } catch (e) {
            console.error('status result read failed', e);
            readFailed = true;
        }
        const notMoved = [];
        const results = new Map(this._statusResults); // CIBGLOBALD-5228 - assigned once filled
        moves.forEach(m => {
            const now = statusById.get(m.lineId);
            if (!readFailed && now === m.target) {
                results.set(m.lineId, { state: 'moved', target: m.target }); // CIBGLOBALD-5228
                return;
            }
            const message = messageById.get(m.lineId)
                || general
                || (readFailed ? 'the status could not be read; check the email'
                    : now && now !== 'Draft' ? `the line is in ${now} (only Draft lines are moved)` : `the line is in ${now || 'an unknown status'}`);
            results.set(m.lineId, { state: 'failed', target: m.target, message }); // CIBGLOBALD-5228
            notMoved.push(`${m.lineId}: ${message}`);
        });
        this._statusResults = results; // CIBGLOBALD-5228
        this.statusProgressText = '';
        this._refreshStatusCells();
        // the button is free again; it enables when some line can move and nothing is left to save
        if (this.lineStatusUpdateState === 'launched') this.lineStatusUpdateState = 'idle';
        const moved = moves.length - notMoved.length;
        if (notMoved.length === 0) {
            this._toast('Status update finished', `${moved} line(s) moved to their status.`, 'success');
        } else {
            this._toast(jobState && jobState.status !== 'Completed' ? 'Status update failed' : 'Status update finished with errors',
                `${moved} moved, ${notMoved.length} not moved: ${notMoved.slice(0, 5).join(' | ')}${notMoved.length > 5 ? ' | ...' : ''}`, 'error');
        }
    }

    _parseErrors(errorsJson) {
        try { return JSON.parse(errorsJson || '[]'); } catch (e) { return []; }
    }

    // ── Error log download ────────────────────────────────────────────────────

    /**
     * CIBGLOBALD-5228 - every row of the three tables with a problem, before or after Process, with its type: Error = the
     * lines that will not be (or were not) saved, the product rows that will not be (or were not) created and the load
     * errors without a line; Warning = the lines saved with a warning (orange cell: owner, Name cut, status not moved).
     * Empty = no download button.
     */
    _errorRows() {
        const zones = Object.keys(CHILD_ZONES).filter(zone => zone !== 'lpi' || this.isTreasury);
        const tables = zones.map(zone => this._childTable(zone));
        return this._memo('error-rows', [this.linesPreviewRows, this.refusedLineRows, this.linesState, this.linesResultErrors, ...tables], () => {
            const nameKey = this._safeKey('Name');
            const rows = [];
            // every row of the tables, whatever their pill and search box show
            [...this.linesPreviewRows, ...this._refusedLineFlatRows()]
                .map(row => ({ row, label: this._lineLabel(row, this.linesIsDone) }))
                .map(({ row, label }) => ({ row, label, type: NOT_SAVED_LABELS.has(label) ? 'Error' : (row.__warning ? 'Warning' : '') }))
                .filter(({ type }) => type)
                .forEach(({ row, label, type }) => rows.push(['Lines', row.__row, row['Line_Id__c'], row[nameKey] || '', label, type, row.__statusPlan]));
            (this.linesIsDone ? this.linesResultErrors : []).filter(e => !e.id)
                .forEach(e => rows.push(['Lines', e.row, '', e.label || '', '', 'Error', e.message]));
            zones.forEach((zone, i) => tables[i].rows.filter(r => NOT_SAVED_LABELS.has(r.__statusLabel))
                .forEach(r => rows.push([CHILD_ZONES[zone].label, r.__row, r.__lineId, '', r.__statusLabel, 'Error', r.__reason])));
            return rows;
        });
    }

    get hasErrorRows() { return this._errorRows().length > 0; } // CIBGLOBALD-5228

    // CIBGLOBALD-5228 - the download button names what the file has
    get downloadErrorsLabel() {
        const types = new Set(this._errorRows().map(r => r[5]));
        if (types.has('Error') && types.has('Warning')) return 'Download errors and warnings';
        return types.has('Warning') ? 'Download warnings' : 'Download errors';
    }

    // CIBGLOBALD-5228 - one file with the errors and warnings of the three tables
    downloadErrors() {
        this._downloadCSV(this._errorRows(), 'bulk_import_errors.csv', ['Table', 'Row', 'Line_Id__c', 'Name', 'Status', 'Type', 'Reason'], r => r);
    }

    _downloadCSV(data, filename, headers, rowMapper) {
        const csvContent = [headers, ...data.map(rowMapper)]
            // CIBGLOBALD-5228 - a value starting with = + @ (or - and not a number) is written as text, never as a formula
            .map(r => r.map(v => `"${String(v || '').replace(/^([=+@]|-(?!\d))/, "'$1").replace(/"/g, '""')}"`).join(','))
            .join('\n');

        const url  = 'data:text/csv;charset=utf-8,' + encodeURIComponent(csvContent);
        const link = document.createElement('a');
        link.href  = url;
        link.setAttribute('download', filename);
        document.body.appendChild(link);
        link.click();
        document.body.removeChild(link);
    }

    // ── Utilities ─────────────────────────────────────────────────────────────

    _toast(title, message, variant = 'error') {
        // errors and warnings stay until closed; success and info close by themselves, so they do not
        // pile up (Lightning shows only a few toasts at a time and hides the newest)
        const mode = variant === 'error' || variant === 'warning' ? 'sticky' : 'dismissible';
        this.dispatchEvent(new ShowToastEvent({ title, message, variant, mode }));
    }

    _newJobId() {
        return `bulk-${Date.now()}-${Math.random().toString(36).substring(2, 8)}`;
    }

    _cleanRow(row) {
        const clean = {};
        Object.keys(row).forEach(k => { if (!k.startsWith('__')) clean[k] = row[k]; });
        return clean;
    }

    _unsubscribe(subscription) {
        if (subscription) {
            // Enhancement fix to existing process: empApi unsubscribe needs a callback
            // ('Invalid or missing callback' in the console after every load)
            unsubscribe(subscription, () => {});
        }
    }
}