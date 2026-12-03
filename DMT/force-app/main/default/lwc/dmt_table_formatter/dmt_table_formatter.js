/**
 * CIBGLOBALD-5139 - Display formats of the personalised DMT tables (Case Tasks: dmt_case_tasks_alternative).
 * Only the representation changes; the stored value never does. Dates use the user's time zone and the user's language for
 * month names (as the server text of the original columns, Apex Datetime.format); numbers use the user's locale separators.
 * Format codes are the ones listed in the column definitions (dmt_case_tasks_alternative_columns.js, allowedFormats).
 */
import LOCALE from '@salesforce/i18n/locale';
import LANG from '@salesforce/i18n/lang';
import TIME_ZONE from '@salesforce/i18n/timeZone';

export const BLANK_KEY = '__blank__';
export const BLANK_LABEL = '(Blanks)';

const FORMAT_LABELS = {
    datetime_full: 'Date and time with seconds',
    datetime_short: 'Date and time without seconds',
    date: 'Date only',
    datetime_numeric: 'Numeric date and time',
    date_numeric: 'Numeric date only',
    date_long: 'Long date',
    number_auto: 'As stored',
    number_0: 'No decimals',
    number_2: 'Two decimals',
    number_compact: 'Compact (1.2M)',
    currency_code: 'Currency code, two decimals',
    currency_0: 'Currency code, no decimals',
    currency_compact: 'Currency code, compact (EUR 1.2M)',
    percent_0: 'Percentage, no decimals',
    percent_2: 'Percentage, two decimals',
    text_truncate: 'One line (long text cut with ...)',
    text_wrap: 'Full text (row grows)',
    boolean_yesno: 'Yes / No',
    boolean_icon: 'Check mark',
    link: 'Link'
};

const DATE_TYPES = new Set(['DateTime', 'Date']);
const NUMBER_TYPES = new Set(['Number', 'Currency', 'Percent']);
const formatterCache = new Map();

function cached(key, factory) {
    if (!formatterCache.has(key)) {
        formatterCache.set(key, factory());
    }
    return formatterCache.get(key);
}

export function isBlank(value) {
    return value === null || value === undefined || value === '';
}

export function formatLabel(format) {
    return FORMAT_LABELS[format] || format;
}

/** Parses an Apex Datetime (ISO string) or Date (yyyy-MM-dd) into a JS Date. Dates are built as local midnight. */
export function toDate(value, dataType) {
    if (isBlank(value)) {
        return null;
    }
    if (dataType === 'Date' && typeof value === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(value)) {
        const [year, month, day] = value.split('-').map(Number);
        return new Date(year, month - 1, day);
    }
    const parsed = new Date(value);
    return Number.isNaN(parsed.getTime()) ? null : parsed;
}

function dateParts(date, withZone, monthStyle, withTime, withSeconds) {
    const key = ['dp', withZone, monthStyle, withTime, withSeconds].join('|');
    const options = { day: '2-digit', month: monthStyle, year: 'numeric' };
    if (withZone) {
        options.timeZone = TIME_ZONE;
    }
    if (withTime) {
        options.hour = '2-digit';
        options.minute = '2-digit';
        options.hourCycle = 'h23';
        if (withSeconds) {
            options.second = '2-digit';
        }
    }
    const parts = {};
    cached(key, () => new Intl.DateTimeFormat(LANG, options)).formatToParts(date).forEach(part => {
        parts[part.type] = part.value;
    });
    return parts;
}

function formatDate(value, dataType, format) {
    const date = toDate(value, dataType);
    if (!date) {
        return '';
    }
    const withZone = dataType === 'DateTime';
    if (format === 'date_long') {
        const options = { day: 'numeric', month: 'long', year: 'numeric' };
        if (withZone) {
            options.timeZone = TIME_ZONE;
        }
        return cached('long|' + withZone, () => new Intl.DateTimeFormat(LANG, options)).format(date);
    }
    const numeric = format === 'date_numeric' || format === 'datetime_numeric';
    const withTime = withZone && (format === 'datetime_full' || format === 'datetime_short' || format === 'datetime_numeric');
    const withSeconds = format === 'datetime_full';
    const p = dateParts(date, withZone, numeric ? '2-digit' : 'short', withTime, withSeconds);
    // Same layout as the server text of the original columns: dd/MMM/yyyy HH:mm:ss
    let text = `${p.day}/${(p.month || '').replace('.', '')}/${p.year}`;
    if (withTime) {
        text += ` ${p.hour}:${p.minute}` + (withSeconds ? `:${p.second}` : '');
    }
    return text;
}

function formatNumber(value, dataType, format, currencyCode) {
    const number = Number(value);
    if (isBlank(value) || Number.isNaN(number)) {
        return isBlank(value) ? '' : String(value);
    }
    if (dataType === 'Percent' || format === 'percent_0' || format === 'percent_2') {
        const digits = format === 'percent_0' ? 0 : 2;
        return cached('pct|' + digits, () => new Intl.NumberFormat(LOCALE, {
            style: 'percent', minimumFractionDigits: digits, maximumFractionDigits: digits
        })).format(number / 100);
    }
    const useCurrency = dataType === 'Currency' && currencyCode && format && format.startsWith('currency');
    const options = {};
    if (useCurrency) {
        options.style = 'currency';
        options.currency = currencyCode;
        options.currencyDisplay = 'code';
    }
    if (format === 'number_0' || format === 'currency_0') {
        options.minimumFractionDigits = 0;
        options.maximumFractionDigits = 0;
    } else if (format === 'number_2' || format === 'currency_code') {
        options.minimumFractionDigits = 2;
        options.maximumFractionDigits = 2;
    } else if (format === 'number_compact' || format === 'currency_compact') {
        options.notation = 'compact';
        options.maximumFractionDigits = 2;
    } else {
        options.maximumFractionDigits = 10;
    }
    try {
        return cached('num|' + JSON.stringify(options), () => new Intl.NumberFormat(LOCALE, options)).format(number);
    } catch (e) {
        // Unknown currency code: show the number without it
        return new Intl.NumberFormat(LOCALE, { maximumFractionDigits: 2 }).format(number);
    }
}

/**
 * Text shown in the cell.
 * @param {*} value raw value
 * @param {string} dataType Text | Link | DateTime | Date | Number | Currency | Percent | Boolean
 * @param {string} format format code
 * @param {string} currencyCode ISO code for Currency columns
 */
export function formatValue(value, dataType, format, currencyCode) {
    if (isBlank(value)) {
        return '';
    }
    if (dataType === 'Link') {
        return typeof value === 'object' ? (value.urlLabel || '') : String(value);
    }
    if (DATE_TYPES.has(dataType)) {
        return formatDate(value, dataType, format);
    }
    if (NUMBER_TYPES.has(dataType)) {
        return formatNumber(value, dataType, format, currencyCode);
    }
    if (dataType === 'Boolean') {
        const truthy = value === true || value === 'true';
        if (format === 'boolean_icon') {
            return truthy ? '✓' : '';
        }
        return truthy ? 'Yes' : 'No';
    }
    return String(value);
}

/** Value used to sort: ISO date text, number or lower-case text. */
export function sortValue(value, dataType) {
    if (isBlank(value)) {
        return '';
    }
    if (dataType === 'Link') {
        return typeof value === 'object' ? (value.urlLabel || value.urlValue || '') : String(value);
    }
    if (DATE_TYPES.has(dataType)) {
        const date = toDate(value, dataType);
        return date ? date.toISOString() : '';
    }
    if (NUMBER_TYPES.has(dataType)) {
        const number = Number(value);
        return Number.isNaN(number) ? String(value) : number;
    }
    return String(value);
}

/**
 * Key and label of the value in the column filter list. Dates are grouped by day (in the user's time zone),
 * labelled with the date part of the chosen format.
 */
export function filterEntry(value, dataType, format, currencyCode) {
    if (isBlank(value) || (dataType === 'Link' && typeof value === 'object' && !value.urlLabel)) {
        return { key: BLANK_KEY, label: BLANK_LABEL, sort: '' };
    }
    if (DATE_TYPES.has(dataType)) {
        const date = toDate(value, dataType);
        if (!date) {
            return { key: BLANK_KEY, label: BLANK_LABEL, sort: '' };
        }
        const p = dateParts(date, dataType === 'DateTime', '2-digit', false, false);
        const dayKey = `${p.year}-${p.month}-${p.day}`;
        const dayFormat = format === 'date_numeric' || format === 'datetime_numeric' ? 'date_numeric' : (format === 'date_long' ? 'date_long' : 'date');
        return { key: dayKey, label: formatDate(value, dataType, dayFormat), sort: dayKey };
    }
    if (NUMBER_TYPES.has(dataType)) {
        const number = Number(value);
        return { key: String(value), label: formatValue(value, dataType, format, currencyCode), sort: Number.isNaN(number) ? 0 : number };
    }
    const label = formatValue(value, dataType, format, currencyCode);
    return { key: label, label, sort: label.toLowerCase() };
}

/** Sort direction of the values in the filter list: newest dates first, numbers and text ascending. */
export function compareFilterEntries(a, b, dataType) {
    if (a.key === BLANK_KEY) {
        return 1;
    }
    if (b.key === BLANK_KEY) {
        return -1;
    }
    if (DATE_TYPES.has(dataType)) {
        return a.sort < b.sort ? 1 : (a.sort > b.sort ? -1 : 0);
    }
    if (NUMBER_TYPES.has(dataType)) {
        return a.sort - b.sort;
    }
    return String(a.sort).localeCompare(String(b.sort), undefined, { numeric: true, sensitivity: 'base' });
}
