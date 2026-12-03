import { LightningElement, api, track } from 'lwc';

const POPOVER_WIDTH = 300;
const POPOVER_MAX_HEIGHT = 420;
const MARGIN = 8;

/**
 * CIBGLOBALD-5139 - Excel-like filter of one column of the Case Tasks table (dmt_case_tasks_alternative).
 * Shows the distinct values (with their row count) the parent computed, lets the user pick one or several and
 * dispatches apply (values) / clear / close. Positioned fixed next to the header button so the table scroll does not clip it.
 */
export default class Dmt_column_filter extends LightningElement {
    @api label;
    @api anchorRect;
    @track draftKeys = new Set();
    searchTerm = '';
    _options = [];
    _boundOutsideClick;
    _boundKeyDown;

    /** [{ key, label, count }] */
    @api
    get options() {
        return this._options;
    }
    set options(value) {
        this._options = Array.isArray(value) ? value : [];
    }

    /** Keys currently filtered (empty = no filter on the column). */
    @api
    get selectedKeys() {
        return this._initialKeys;
    }
    set selectedKeys(value) {
        this._initialKeys = Array.isArray(value) ? value : [];
    }
    _initialKeys = [];

    connectedCallback() {
        // No active filter means every value is ticked, as in Excel
        this.draftKeys = new Set(this._initialKeys.length ? this._initialKeys : this._options.map(option => option.key));
        this._boundOutsideClick = this.handleOutsideClick.bind(this);
        this._boundKeyDown = this.handleKeyDown.bind(this);
        // Registered on the next tick so the click that opened the popover does not close it
        setTimeout(() => {
            window.addEventListener('click', this._boundOutsideClick);
            window.addEventListener('keydown', this._boundKeyDown);
        }, 0);
    }

    renderedCallback() {
        if (!this._focused) {
            const input = this.template.querySelector('lightning-input[data-id="search"]');
            if (input) {
                input.focus();
                this._focused = true;
            }
        }
    }

    disconnectedCallback() {
        window.removeEventListener('click', this._boundOutsideClick);
        window.removeEventListener('keydown', this._boundKeyDown);
    }

    get popoverStyle() {
        const rect = this.anchorRect || { left: 0, bottom: 0, right: 0, top: 0 };
        const viewportWidth = window.innerWidth || 1280;
        const viewportHeight = window.innerHeight || 800;
        let left = Math.min(rect.left, viewportWidth - POPOVER_WIDTH - MARGIN);
        left = Math.max(MARGIN, left);
        let top = rect.bottom + 4;
        if (top + POPOVER_MAX_HEIGHT > viewportHeight - MARGIN) {
            top = Math.max(MARGIN, rect.top - POPOVER_MAX_HEIGHT - 4);
        }
        return `position: fixed; top: ${top}px; left: ${left}px; width: ${POPOVER_WIDTH}px; z-index: 9100;`;
    }

    get visibleOptions() {
        const term = this.searchTerm.trim().toLowerCase();
        return this._options
            .filter(option => !term || String(option.label).toLowerCase().includes(term))
            .map(option => ({ ...option, checked: this.draftKeys.has(option.key) }));
    }

    get hasVisibleOptions() {
        return this.visibleOptions.length > 0;
    }

    get allVisibleChecked() {
        const visible = this.visibleOptions;
        return visible.length > 0 && visible.every(option => option.checked);
    }

    get selectAllLabel() {
        return this.searchTerm.trim() ? 'Select all search results' : 'Select all';
    }

    get selectionSummary() {
        return `${this.draftKeys.size} of ${this._options.length} selected`;
    }

    get isApplyDisabled() {
        return this.draftKeys.size === 0;
    }

    stopClick(event) {
        event.stopPropagation();
    }

    handleOutsideClick() {
        this.dispatchEvent(new CustomEvent('close'));
    }

    handleKeyDown(event) {
        if (event.key === 'Escape') {
            this.dispatchEvent(new CustomEvent('close'));
        }
    }

    handleSearch(event) {
        this.searchTerm = event.target.value || '';
    }

    handleSelectAll(event) {
        const next = new Set(this.draftKeys);
        this.visibleOptions.forEach(option => {
            if (event.target.checked) {
                next.add(option.key);
            } else {
                next.delete(option.key);
            }
        });
        this.draftKeys = next;
    }

    handleOptionChange(event) {
        const key = event.target.dataset.key;
        const next = new Set(this.draftKeys);
        if (event.target.checked) {
            next.add(key);
        } else {
            next.delete(key);
        }
        this.draftKeys = next;
    }

    handleApply() {
        const keys = Array.from(this.draftKeys);
        // Every value ticked = no filter on the column
        if (keys.length === this._options.length) {
            this.dispatchEvent(new CustomEvent('clear'));
            return;
        }
        this.dispatchEvent(new CustomEvent('apply', { detail: { keys } }));
    }

    handleClear() {
        this.dispatchEvent(new CustomEvent('clear'));
    }

    handleCancel() {
        this.dispatchEvent(new CustomEvent('close'));
    }
}
