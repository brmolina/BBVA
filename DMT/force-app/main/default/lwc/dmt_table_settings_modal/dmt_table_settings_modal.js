import { api, track } from 'lwc';
import LightningModal from 'lightning/modal';
import { formatValue, formatLabel } from 'c/dmt_table_formatter';

/**
 * CIBGLOBALD-5139 - Table settings of the Case Tasks table (dmt_case_tasks_alternative): visible columns and their order,
 * display format per column, width reset and restore of the default view. Closes with
 * { action: 'save', preferences } | { action: 'reset' } | undefined (cancel). Saving is done by the caller.
 */
export default class Dmt_table_settings_modal extends LightningModal {
    /** Column definitions (dmt_case_tasks_alternative_columns.js). */
    @api columns = [];
    /** Current preferences, in column order: [{ key, visible, width, format }]. */
    @api preferences = [];
    /** Sample value per column key for the format preview: { key: { value, currencyCode } }. */
    @api samples = {};
    @api hasSavedPreferences = false;

    @track visibleKeys = [];
    @track formats = {};
    resetWidths = false;
    // Restore default view puts the defaults in the window; Save applies them (deletes the saved view), Cancel discards
    restorePending = false;

    connectedCallback() {
        this.visibleKeys = (this.preferences || []).filter(p => p.visible).map(p => p.key);
        const formats = {};
        (this.preferences || []).forEach(p => {
            formats[p.key] = p.format;
        });
        this.formats = formats;
    }

    get columnByKey() {
        const map = {};
        (this.columns || []).forEach(column => {
            map[column.key] = column;
        });
        return map;
    }

    get columnOptions() {
        // Options in the user's current order so the 'Available' list keeps a stable, familiar order
        const byKey = this.columnByKey;
        return (this.preferences || [])
            .filter(p => byKey[p.key])
            .map(p => ({ label: byKey[p.key].label, value: p.key }));
    }

    get requiredKeys() {
        return (this.columns || []).filter(column => column.mandatory).map(column => column.key);
    }

    get mandatoryLabels() {
        return (this.columns || []).filter(column => column.mandatory).map(column => column.label).join(', ');
    }

    get formatRows() {
        const byKey = this.columnByKey;
        // Dates first (the formats users change most), then numbers, then text; table order inside each group
        const groupOrder = { DateTime: 0, Date: 0, Number: 1, Currency: 1, Percent: 1 };
        const group = column => (groupOrder[column.dataType] === undefined ? 2 : groupOrder[column.dataType]);
        return this.visibleKeys
            .map(key => byKey[key])
            .filter(column => column && column.allowedFormats && column.allowedFormats.length > 1)
            .sort((a, b) => group(a) - group(b))
            .map(column => {
                const format = this.formats[column.key] || column.defaultFormat;
                const sample = (this.samples || {})[column.key];
                const preview = sample ? formatValue(sample.value, column.dataType, format, sample.currencyCode) : '';
                return {
                    key: column.key,
                    label: column.label,
                    value: format,
                    options: column.allowedFormats.map(code => ({ label: formatLabel(code), value: code })),
                    preview: preview ? `Example: ${preview}` : 'No value to preview in your tasks'
                };
            });
    }

    get hasFormatRows() {
        return this.formatRows.length > 0;
    }

    get isSaveDisabled() {
        return this.visibleKeys.length === 0;
    }

    get isRestoreDisabled() {
        return !this.hasSavedPreferences;
    }

    /**
     * Mandatory columns (TASK) can move but not be hidden: required-options of the dual listbox would also lock their
     * position, so a mandatory column moved to the hidden list is put back where it was.
     */
    handleColumnsChange(event) {
        const next = [...event.detail.value];
        const restored = [];
        this.requiredKeys.forEach(key => {
            if (!next.includes(key)) {
                const previousIndex = this.visibleKeys.indexOf(key);
                next.splice(previousIndex < 0 ? 0 : Math.min(previousIndex, next.length), 0, key);
                restored.push((this.columnByKey[key] || {}).label || key);
            }
        });
        this.visibleKeys = next;
        this.restorePending = false;
        this.mandatoryNotice = restored.length ? `${restored.join(', ')} is always visible; you can change its position.` : '';
    }

    mandatoryNotice = '';

    handleFormatChange(event) {
        this.formats = { ...this.formats, [event.target.dataset.key]: event.detail.value };
        this.restorePending = false;
    }

    handleResetWidths(event) {
        this.resetWidths = event.target.checked;
        this.restorePending = false;
    }

    handleCancel() {
        this.close();
    }

    /** Shows the default columns, order, formats and widths in the window; nothing changes until Save. */
    handleRestoreDefaults() {
        const columns = this.columns || [];
        this.visibleKeys = columns.filter(column => column.mandatory || column.defaultVisible).map(column => column.key);
        const formats = {};
        columns.forEach(column => {
            formats[column.key] = column.defaultFormat;
        });
        this.formats = formats;
        this.resetWidths = true;
        this.mandatoryNotice = '';
        this.restorePending = true;
    }

    handleSave() {
        if (this.restorePending) {
            this.close({ action: 'reset' });
            return;
        }
        const visible = new Set(this.visibleKeys);
        const byKey = {};
        (this.preferences || []).forEach(p => {
            byKey[p.key] = p;
        });
        const toPreference = (key, isVisible) => ({
            key,
            visible: isVisible,
            width: this.resetWidths ? null : (byKey[key] ? byKey[key].width : null),
            format: this.formats[key] || (this.columnByKey[key] || {}).defaultFormat
        });
        // Visible columns in the chosen order, then the hidden ones in their previous order
        const preferences = [
            ...this.visibleKeys.map(key => toPreference(key, true)),
            ...(this.preferences || []).filter(p => !visible.has(p.key)).map(p => toPreference(p.key, false))
        ];
        this.close({ action: 'save', preferences });
    }
}
