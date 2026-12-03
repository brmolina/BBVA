/*
 * CIBGLOBALD-5139 - Columns of the Case Tasks table (dmt_case_tasks_alternative) and the rules that turn a user's saved
 * view (DMT_User_Table_Preference__c, read and saved by DMT_CaseTasksTable_Controller: columns and column filters) into
 * the view on screen.
 * No saved view = the defaults below. A new column = one entry here (plus its value in DMT_Case_Steps_Controller.WRAPPER_Step).
 *
 * Column properties:
 *   key               id of the column in the saved view (never change it once released)
 *   label             header text
 *   wrapperProperty   WRAPPER_Step property with the text built by the server (the 17 original columns)
 *   rawValueProperty  WRAPPER_Step property with the raw value (dates, numbers, Line/Opportunity fields), formatted here
 *   dataType          Text, Link, DateTime, Date or Currency (dmt_table_formatter)
 *   allowedFormats    formats the user can choose; the first one is the default
 *   currencyColumn    key of the column that holds the currency code of an amount
 *   defaultVisible    shown when the user has no saved view
 *   mandatory         always visible (TASK)
 */

export const PREFERENCES_VERSION = 1;
export const MIN_COLUMN_WIDTH = 45;
export const MAX_COLUMN_WIDTH = 1200;

const TEXT = ['text_truncate', 'text_wrap'];
const LINK = ['link'];
const DATETIME = ['datetime_full', 'datetime_short', 'date', 'datetime_numeric', 'date_numeric'];
const DATE = ['date', 'date_numeric', 'date_long'];
const CURRENCY = ['currency_code', 'currency_0', 'currency_compact', 'number_2', 'number_0'];

const column = (key, label, dataType, allowedFormats, properties) => ({
    key,
    label,
    dataType,
    allowedFormats,
    defaultFormat: allowedFormats[0],
    wrapperProperty: null,
    rawValueProperty: null,
    currencyColumn: null,
    defaultVisible: false,
    defaultWidth: null,
    mandatory: false,
    filterable: true,
    sortable: true,
    ...properties
});

// The 17 columns of the table before CIBGLOBALD-5139 (visible, same order and labels), then Line/Opportunity fields hidden by default
export const CASE_TASKS_COLUMNS = [
    column('Task', 'TASK', 'Link', LINK, { wrapperProperty: 'step', defaultVisible: true, mandatory: true }),
    column('Task_Status', 'TASK STATUS', 'Text', TEXT, { wrapperProperty: 'status', defaultVisible: true }),
    column('Line_Opp_Status', 'LINE/OPP STATUS', 'Text', TEXT, { wrapperProperty: 'lineOppStatus', defaultVisible: true }),
    column('Result', 'RESULT', 'Text', TEXT, { wrapperProperty: 'result', defaultVisible: true }),
    column('Start_Date', 'START DATE', 'DateTime', DATETIME, { wrapperProperty: 'startDate', rawValueProperty: 'startDateValue', defaultVisible: true }),
    column('End_Date', 'END DATE', 'DateTime', DATETIME, { wrapperProperty: 'endDate', rawValueProperty: 'endDateValue', defaultVisible: true }),
    column('Line_Opp_Id', 'LINE/OPP ID', 'Text', TEXT, { wrapperProperty: 'lineOppId', defaultVisible: true }),
    column('Group_Name', 'GROUP NAME', 'Text', TEXT, { wrapperProperty: 'groupClientName', defaultVisible: true }),
    column('Client', 'CLIENT', 'Text', TEXT, { wrapperProperty: 'client', defaultVisible: true }),
    column('Approver', 'APPROVER', 'Text', TEXT, { wrapperProperty: 'approver', defaultVisible: true }),
    column('User', 'USER', 'Text', TEXT, { wrapperProperty: 'user', defaultVisible: true }),
    column('Functional_Type', 'FUNCTIONAL TYPE OPERATION/PRODUCT', 'Text', TEXT, { wrapperProperty: 'tipoFuncOperacionProd', defaultVisible: true }),
    column('Line_Details', 'LINE DETAILS', 'Text', TEXT, { wrapperProperty: 'lineDetails', defaultVisible: true }),
    column('Additional_Details', 'ADDITIONAL DETAILS', 'Text', TEXT, { wrapperProperty: 'taskDetails', defaultVisible: true }),
    column('Approver_Label', 'APPROVER LABEL', 'Text', TEXT, { wrapperProperty: 'committeeLabel', defaultVisible: true }),
    column('Case_Feature', 'CASE FEATURE', 'Text', TEXT, { wrapperProperty: 'featureName', defaultVisible: true }),
    column('Line_Opp_Name', 'LINE/OPP NAME', 'Link', LINK, { wrapperProperty: 'oppLineName', defaultVisible: true }),
    column('Booking_Geography', 'BOOKING GEOGRAPHY', 'Text', TEXT, { rawValueProperty: 'bookingGeography' }),
    column('Currency', 'CURRENCY', 'Text', TEXT, { rawValueProperty: 'currencyCode' }),
    column('Amount', 'AMOUNT', 'Currency', CURRENCY, { rawValueProperty: 'amount', currencyColumn: 'Currency' }),
    column('Line_Term', 'LINE TERM', 'Text', TEXT, { rawValueProperty: 'lineTerm' }),
    column('Line_Start_Date', 'LINE START DATE', 'Date', DATE, { rawValueProperty: 'lineStartDate' }),
    column('Line_End_Date', 'LINE END DATE', 'Date', DATE, { rawValueProperty: 'lineEndDate' }),
    column('Product_Area', 'PRODUCT AREA', 'Text', TEXT, { rawValueProperty: 'productArea' }),
    column('Date_To_Proposal', 'LINE/OPP DATE TO PROPOSAL', 'DateTime', DATETIME, { rawValueProperty: 'dateToProposalValue' })
];

/** Default view: every column in the order above, with its default visibility, width and format. */
export function defaultPreferences(columns = CASE_TASKS_COLUMNS) {
    return columns.map(definition => ({
        key: definition.key,
        visible: definition.mandatory || definition.defaultVisible,
        width: definition.defaultWidth,
        format: definition.defaultFormat
    }));
}

/**
 * View on screen from the saved JSON (null, empty or unreadable = default view). Saved columns keep their order;
 * unknown or repeated keys are dropped, columns added after the save are appended with their defaults, TASK is always
 * visible, widths stay between MIN_COLUMN_WIDTH and MAX_COLUMN_WIDTH and a format that is no longer allowed falls back
 * to the default one.
 */
export function buildPreferences(savedJson, columns = CASE_TASKS_COLUMNS) {
    let saved = [];
    try {
        const parsed = savedJson ? JSON.parse(savedJson) : null;
        saved = parsed && Array.isArray(parsed.columns) ? parsed.columns : [];
    } catch (error) {
        saved = [];
    }
    const byKey = new Map(columns.map(definition => [definition.key, definition]));
    const result = [];
    const seen = new Set();
    saved.forEach(preference => {
        const definition = preference && byKey.get(preference.key);
        if (!definition || seen.has(preference.key)) {
            return;
        }
        seen.add(preference.key);
        const width = Number.isFinite(preference.width)
            ? Math.min(MAX_COLUMN_WIDTH, Math.max(MIN_COLUMN_WIDTH, Math.round(preference.width)))
            : null;
        result.push({
            key: definition.key,
            visible: definition.mandatory || preference.visible === true,
            width,
            format: definition.allowedFormats.includes(preference.format) ? preference.format : definition.defaultFormat
        });
    });
    defaultPreferences(columns.filter(definition => !seen.has(definition.key))).forEach(preference => result.push(preference));
    return result;
}

/**
 * Column filters from the saved JSON ({"filters":{"Task_Status":["Pending"]}}): only filterable columns that are visible
 * in the view, with at least one text value. Anything else (no filters, unreadable JSON) = no filter.
 */
export function buildFilters(savedJson, preferences, columns = CASE_TASKS_COLUMNS) {
    let saved = null;
    try {
        const parsed = savedJson ? JSON.parse(savedJson) : null;
        saved = parsed && parsed.filters && typeof parsed.filters === 'object' && !Array.isArray(parsed.filters) ? parsed.filters : null;
    } catch (error) {
        saved = null;
    }
    const filters = {};
    if (!saved) {
        return filters;
    }
    const visible = new Set((preferences || []).filter(preference => preference.visible).map(preference => preference.key));
    columns.forEach(definition => {
        const values = saved[definition.key];
        if (definition.filterable === true && visible.has(definition.key) && Array.isArray(values)) {
            const keys = values.filter(value => typeof value === 'string');
            if (keys.length) {
                filters[definition.key] = keys;
            }
        }
    });
    return filters;
}

/** JSON saved in DMT_User_Table_Preference__c.DMT_Preferences__c: the columns and the column filters. */
export function toPreferencesJson(preferences, filters) {
    return JSON.stringify({ version: PREFERENCES_VERSION, columns: preferences, filters: filters || {} });
}
