import { LightningElement, api, track } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getStepsFromUser from '@salesforce/apex/DMT_Case_Steps_Controller.getStepsFromUser';
import getTasksForMassiveClosure from '@salesforce/apex/DMT_Massive_Task_Closure_Controller.getTasksForMassiveClosure';
import DMT_No_Records from '@salesforce/label/c.DMT_No_Records';
import DMT_TaskInProgress from '@salesforce/label/c.DMT_TaskInProgress';
import DMT_ReturnedToRequester from '@salesforce/label/c.DMT_ReturnedToRequester';
import dmt_cl_ClosedTasks from '@salesforce/label/c.dmt_cl_ClosedTasks';
import DMT_ClosedLines_Opportunities from '@salesforce/label/c.DMT_ClosedLines_Opportunities';
// CIBGLOBALD-5139 - Per-user table personalization: columns in dmt_case_tasks_alternative_columns.js, the user's saved view through DMT_CaseTasksTable_Controller
import getCaseTasksTablePreferences from '@salesforce/apex/DMT_CaseTasksTable_Controller.getCaseTasksTablePreferences';
import saveCaseTasksTablePreferences from '@salesforce/apex/DMT_CaseTasksTable_Controller.saveCaseTasksTablePreferences';
import resetCaseTasksTablePreferences from '@salesforce/apex/DMT_CaseTasksTable_Controller.resetCaseTasksTablePreferences';
import DmtTableSettingsModal from 'c/dmt_table_settings_modal';
import { formatValue, sortValue, filterEntry, compareFilterEntries, isBlank, BLANK_KEY } from 'c/dmt_table_formatter';
import { CASE_TASKS_COLUMNS, buildFilters, buildPreferences, defaultPreferences, toPreferencesJson } from './dmt_case_tasks_alternative_columns';

// CIBGLOBALD-5139 - Column keys and prefixes of the personalised table
const TASK_COLUMN_KEY = 'Task';
const DISPLAY_PREFIX = 'cv_';
const WIDTH_SAVE_DELAY = 1000;

export default class Dmt_case_tasks_alternative extends LightningElement {
    @api taskCategory;
    _currentSearchList = null;
    activeTab = 'inProgress';
    isFiltering = false;
    //DESARROLLO ACCIONES MASIVAS
    @track isSelectionActive = false;
    @track selectedRecordsToClose = [];
    // NUEVO: Variable para controlar si el modal está abierto
    @track isModalOpen = false;
    @track massiveActionMode = 'closeApproval';
    showScheduleSummaryModal = false; 
    closeForReviewEligibleTaskIds = new Set();

    columns = [
        {label: "TASK", fieldName: 'step', type: 'url'},
        {label: "TASK STATUS", fieldName: 'status', type: 'text'},
        {label: "LINE/OPP STATUS", fieldName: 'lineOppStatus', type: 'text'},
        {label: "RESULT", fieldName: 'result', type: 'text'},
        {label: "START DATE", fieldName: 'startDate', type: 'text'},
        {label: "END DATE", fieldName: 'endDate', type: 'text'},
        {label: "LINE/OPP ID", fieldName: 'lineOppId', type: 'text'},
        {label: "GROUP NAME", fieldName: 'groupClientName', type: 'text'},
        {label: "CLIENT", fieldName: 'client', type: 'text'},
        {label: "APPROVER", fieldName: 'approver', type: 'text'},
        {label: "USER", fieldName: 'user', type: 'text'},
        {label: "FUNCTIONAL TYPE OPERATION/PRODUCT", fieldName: 'tipoFuncOperacionProd', type: 'text'},
        {label: "LINE DETAILS", fieldName: 'lineDetails', type: 'text'},
        {label: "ADDITIONAL DETAILS", fieldName: 'taskDetails', type: 'text'},
        {label: "APPROVER LABEL", fieldName: 'committeeLabel', type: 'text'},
        {label: "CASE FEATURE", fieldName: 'featureName', type: 'text'},
        {label: "LINE/OPP NAME", fieldName: 'oppLineName', type: 'url'}
    ];

    filters = [
        {label: 'Select one or several clients', fieldName: 'client', computedOptions: []},
        {label: 'Select one or several tasks status', fieldName: 'status', computedOptions: []},
        {label: 'Select if line or opportunity', fieldName: 'lineOrOpportunity', computedOptions: []},
    ];

    allData = [];
    rawInProgress = [];
    rawClosedTasks = [];
    rawReturned = [];
    rawClosed = [];
    inProgressData = [];
    closedTasksData = [];
    returnedData = [];
    closedData = [];
    allFlatDataForSearch = [];

    selectedFilters = {};
    isDataReceived = false;

    pageSize = 30;
    currentInProgressPage = 1;
    currentClosedTasksPage = 1;
    currentReturnedPage = 1;
    currentClosedPage = 1;

    filteredInProgress = [];
    filteredClosedTasks = [];
    filteredReturned = [];
    filteredClosed = [];

    //DESARROLLO ACCIONES MASIVAS
    closeApprovalButtonLabel = 'Close the approval';
    buttonCloseApprovalVariant = 'neutral'; // Botón blanco/gris estándar
    isClickedCloseApproval = false;

    //busqueda por fecha
    _currentDateList = null;

    sortedField = null;
    sortDirection = 'asc';

    // CIBGLOBALD-5139 - Personalization state. isPersonalized stays false (columns above) when the saved view cannot be read (user without the permission set)
    isPersonalized = false;
    tableCatalog = CASE_TASKS_COLUMNS;
    tablePreferences = [];
    hasSavedPreferences = false;
    columnWidthsByField = {};
    @track columnFilters = {};
    columnFilterLabels = {};
    openFilter = null;
    _configRequested = false;
    _sortValues = new Map();
    _filterKeys = new Map();
    _widthSaveTimer;

    labels = {
        DMT_No_Records,
        DMT_TaskInProgress,
        dmt_cl_ClosedTasks,
        DMT_ReturnedToRequester,
        DMT_ClosedLines_Opportunities
    };

    get hasInProgress() { return this.inProgressData.length > 0; }
    get hasClosedTasks() { return this.closedTasksData.length > 0; }
    get hasReturned() { return this.returnedData.length > 0; }
    get hasClosed() { return this.closedData.length > 0; }
    get inProgressTabClass() {
        return 'slds-tabs_default__item' + (this.activeTab === 'inProgress' ? ' slds-is-active' : '');
    }
    get closedTasksTabClass() {
        return 'slds-tabs_default__item' + (this.activeTab === 'closedTasks' ? ' slds-is-active' : '');
    }
    get returnedTabClass() {
        return 'slds-tabs_default__item' + (this.activeTab === 'returned' ? ' slds-is-active' : '');
    }
    get closedTabClass() {
        return 'slds-tabs_default__item' + (this.activeTab === 'closed' ? ' slds-is-active' : '');
    }

    get inProgressPanelClass() {
        return this.activeTab === 'inProgress' ? 'tab-panel tab-show' : 'tab-panel tab-hide';
    }
    get closedTasksPanelClass() {
        return this.activeTab === 'closedTasks' ? 'tab-panel tab-show' : 'tab-panel tab-hide';
    }
    get returnedPanelClass() {
        return this.activeTab === 'returned' ? 'tab-panel tab-show' : 'tab-panel tab-hide';
    }
    get closedPanelClass() {
        return this.activeTab === 'closed' ? 'tab-panel tab-show' : 'tab-panel tab-hide';
    }

    connectedCallback() {
        this.loadData();
    }

    handleDateFilter(event){
        const filteredList = event.detail.dataFind;
        const hasDateFilter = event.detail.startDate || event.detail.endDate;

        if (!hasDateFilter) {
            this._currentDateList = null;
        } else if (filteredList.length === 0) {
            this._currentDateList = [];
        } else {
            this._currentDateList = filteredList;
        }

        this.isFiltering = true;
        setTimeout(() => {
            this.applyFilters();
            this.isFiltering = false;
        }, 50);
    }
    loadData() {
        // CIBGLOBALD-5139 - The table configuration is loaded once, together with the first data load
        const configPromise = this._configRequested ? Promise.resolve() : this.loadTableConfig();
        Promise.all([getStepsFromUser(), configPromise])
            .then(([data]) => {
                // CIBGLOBALD-5139 - Formatted values of the personalised columns (copy: Apex results are read-only)
                if (this.isPersonalized) {
                    data = JSON.parse(JSON.stringify(data));
                    this.enrichNodes(data);
                }
                this.allData = data;
                this.separateByCategory(data);
                this.buildFilterOptions();
                this.applyFilters();
                // CIBGLOBALD-5139 - Pill labels of the saved column filters, from the loaded rows
                this.loadColumnFilterLabels();
                this.isDataReceived = true;
            })
            .catch(error => {
                this.error = error;
                this.isDataReceived = true;
            });
    }

    handleTabClick(event) {
        this.activeTab = event.currentTarget.dataset.tab;
    }


    separateByCategory(data) {
        const finishedNode = data.find(item => item.itemKey === 'Finished');
        const closedNode = data.find(item => item.itemKey === 'Closed');
        const closedTasksNode = data.find(item => item.itemKey === 'ClosedTasks');

        this.rawInProgress = data.filter(
            item => item.itemKey !== 'Finished' && item.itemKey !== 'Closed' && item.itemKey !== 'ClosedTasks'
        );
        this.rawClosedTasks = closedTasksNode && closedTasksNode.subitems ? closedTasksNode.subitems : [];
        this.rawReturned = finishedNode && finishedNode.subitems ? finishedNode.subitems : [];
        this.rawClosed = closedNode && closedNode.subitems ? closedNode.subitems : [];

        this.allFlatDataForSearch = this.flattenData([
            ...this.rawInProgress,
            ...this.rawClosedTasks,
            ...this.rawReturned,
            ...this.rawClosed
        ]);

        this._flatDataMap = new Map();
        this.allFlatDataForSearch.forEach(item => {
            this._flatDataMap.set(item.itemKey, item);
        });
    }

    flattenData(items) {
        let result = [];
        items.forEach(item => {
            let itemCopy = JSON.parse(JSON.stringify(item));
            delete itemCopy.subitems;
            result.push(itemCopy);
            if (item.subitems && item.subitems.length > 0) {
                result = result.concat(this.flattenData(item.subitems));
            }
        });
        return result;
    }

    buildFilterOptions() {
        const allFlat = this.allFlatDataForSearch;
        this.filters = this.filters.map(filter => {
            const values = new Set();
            allFlat.forEach(item => {
                if (item[filter.fieldName]) {
                    values.add(item[filter.fieldName]);
                }
            });
            return {
                ...filter,
                computedOptions: Array.from(values).map(val => ({ label: val, value: val }))
            };
        });
    }

    handlePicklistChange(event) {
        const fieldsFromLWC = event.detail.data;
        const picklistName = event.detail.picklist;

        this.selectedFilters = {
            ...this.selectedFilters,
            [picklistName]: fieldsFromLWC.map(item => item.value)
        };

        this.isFiltering = true;
        setTimeout(() => {
            this.applyFilters();
            this.isFiltering = false;
        }, 50);
    }

        handleSearch(event) {
            const filteredFlatList = event.detail.dataFind;

            if (filteredFlatList.length === 0) {
                this._currentSearchList = [];
            } else {
                this._currentSearchList = filteredFlatList;
            }

            this.isFiltering = true;
            setTimeout(() => {
                this.applyFilters();
                this.isFiltering = false;
            }, 50);
        }

    filterTree(nodes, matchFn) {
        return nodes
            .map(node => {
                let filteredSubitems = node.subitems ? this.filterTree(node.subitems, matchFn) : [];
                if (matchFn(node) || filteredSubitems.length > 0) {
                    return { ...node, subitems: filteredSubitems };
                }
                return null;
            })
            .filter(Boolean);
    }

    filterTreeStrict(nodes, matchFn) {
        let result = [];
        for (const node of nodes) {
            const matchingSubs = node.subitems ? this.filterTreeStrict(node.subitems, matchFn) : [];
            if (matchFn(node)) {
                result.push({ ...node, subitems: matchingSubs });
            } else if (matchingSubs.length > 0) {
                result.push(...matchingSubs);
            }
        }
        return result;
    }

    applyFilters() {
        // CIBGLOBALD-5139 - Filter pipeline moved to computeFilteredLists (also used for the column filter values)
        const lists = this.computeFilteredLists(null);
        if (!lists) {
            this.inProgressData = [];
            this.closedTasksData = [];
            this.returnedData = [];
            this.closedData = [];
            return;
        }
        this.filteredInProgress = lists.inProgress;
        this.filteredClosedTasks = lists.closedTasks;
        this.filteredReturned = lists.returned;
        this.filteredClosed = lists.closed;

        if (this.sortedField) {
            this.filteredInProgress = this.sortTree(this.filteredInProgress);
            this.filteredClosedTasks = this.sortTree(this.filteredClosedTasks);
            this.filteredReturned = this.sortTree(this.filteredReturned);
            this.filteredClosed = this.sortTree(this.filteredClosed);
        }
        this.currentInProgressPage = 1;
        this.currentClosedTasksPage = 1;
        this.currentReturnedPage = 1;
        this.currentClosedPage = 1;

        this.inProgressData = this.filteredInProgress.slice(0, this.pageSize);
        this.closedTasksData = this.filteredClosedTasks.slice(0, this.pageSize);
        this.returnedData = this.filteredReturned.slice(0, this.pageSize);
        this.closedData = this.filteredClosed.slice(0, this.pageSize);
    }

    /**
     * CIBGLOBALD-5139 - Rows of the 4 tabs after the general search, the date range, the header multi-selects and the
     * column filters (all combined). excludeColumnKey leaves one column filter out (values offered in that column's filter).
     * @returns {object|null} { inProgress, closedTasks, returned, closed }, or null when the search or the date range match nothing
     */
    computeFilteredLists(excludeColumnKey) {
        let baseInProgress = this.rawInProgress;
        let baseClosedTasks = this.rawClosedTasks;
        let baseReturned = this.rawReturned;
        let baseClosed = this.rawClosed;

        let isSearchActive =
            this._currentSearchList !== null &&
            this._currentSearchList.length < this.allFlatDataForSearch.length;

        if (this._currentSearchList !== null) {
            if (this._currentSearchList.length === 0) {
                return null; // CIBGLOBALD-5139
            }

            if (isSearchActive) {
                const searchKeysSet = new Set(this._currentSearchList.map(item => item.itemKey));
                const matchFn = node => searchKeysSet.has(node.itemKey);

                baseInProgress = this.filterTree(baseInProgress, matchFn);
                baseClosedTasks = this.filterTree(baseClosedTasks, matchFn);
                baseReturned = this.filterTree(baseReturned, matchFn);
                baseClosed = this.filterTree(baseClosed, matchFn);
            }
        }

        // Date interval filter
        if (this._currentDateList !== null) {
            if (this._currentDateList.length === 0) {
                return null; // CIBGLOBALD-5139
            }

            const dateKeysSet = new Set(this._currentDateList.map(item => item.itemKey));
            const dateFn = node => dateKeysSet.has(node.itemKey);

            baseInProgress = this.filterTreeStrict(baseInProgress, dateFn);
            baseClosedTasks = this.filterTreeStrict(baseClosedTasks, dateFn);
            baseReturned = this.filterTreeStrict(baseReturned, dateFn);
            baseClosed = this.filterTreeStrict(baseClosed, dateFn);
        }

        const activeFilters = Object.keys(this.selectedFilters).filter(
            field => this.selectedFilters[field] && this.selectedFilters[field].length > 0
        );

        // CIBGLOBALD-5139 - Same picklist step as before, returned instead of stored
        let lists = { inProgress: baseInProgress, closedTasks: baseClosedTasks, returned: baseReturned, closed: baseClosed };
        if (activeFilters.length > 0) {
            lists = {
                inProgress: this.filterByPicklists(baseInProgress, activeFilters),
                closedTasks: this.filterByPicklists(baseClosedTasks, activeFilters),
                returned: this.filterByPicklists(baseReturned, activeFilters),
                closed: this.filterByPicklists(baseClosed, activeFilters)
            };
        }

        // CIBGLOBALD-5139 - Column filters (Excel-like), combined with all the filters above
        const columnFilters = this.getActiveColumnFilters(excludeColumnKey);
        if (columnFilters.length > 0) {
            lists = {
                inProgress: this.filterByColumns(lists.inProgress, columnFilters),
                closedTasks: this.filterByColumns(lists.closedTasks, columnFilters),
                returned: this.filterByColumns(lists.returned, columnFilters),
                closed: this.filterByColumns(lists.closed, columnFilters)
            };
        }
        return lists;
    }

    handleScroll() {
        if (this.activeTab === 'inProgress' && this.inProgressData.length < this.filteredInProgress.length) {
            this.currentInProgressPage++;
            this.inProgressData = [...this.filteredInProgress.slice(0, this.currentInProgressPage * this.pageSize)];
        } else if (this.activeTab === 'closedTasks' && this.closedTasksData.length < this.filteredClosedTasks.length) {
            this.currentClosedTasksPage++;
            this.closedTasksData = [...this.filteredClosedTasks.slice(0, this.currentClosedTasksPage * this.pageSize)];
        } else if (this.activeTab === 'returned' && this.returnedData.length < this.filteredReturned.length) {
            this.currentReturnedPage++;
            this.returnedData = [...this.filteredReturned.slice(0, this.currentReturnedPage * this.pageSize)];
        } else if (this.activeTab === 'closed' && this.closedData.length < this.filteredClosed.length) {
            this.currentClosedPage++;
            this.closedData = [...this.filteredClosed.slice(0, this.currentClosedPage * this.pageSize)];
        }
    }

    filterByPicklists(data, activeFilters) {
        return data.filter(record => {
            const flat = this._flatDataMap.get(record.itemKey);
            if (flat) {
                const passes = activeFilters.every(field => this.selectedFilters[field].includes(flat[field]));
                if (passes) return true;
            }
            if (record.subitems && record.subitems.length > 0) {
                return record.subitems.some(sub => {
                    const subFlat = this._flatDataMap.get(sub.itemKey);
                    if (!subFlat) return false;
                    return activeFilters.every(field => this.selectedFilters[field].includes(subFlat[field]));
                });
            }

            return false;
        });
    }

    //DESARROLLO ACCIONES MASIVAS

    get containerStyle() {
    // Si está activo, creamos una variable con 80px. Si no, 0px.
    return this.isSelectionActive ? '--footer-height: 110px;' : '--footer-height: 0px;';
}

    extractTaskIdFromSelectionKey(selectionKey) {
        if (!selectionKey) {
            return null;
        }
        const keyAsString = String(selectionKey);
        return keyAsString.includes('_') ? keyAsString.substring(keyAsString.lastIndexOf('_') + 1) : keyAsString;
    }

    getRootSelectionKeys(records) {
        return (records || [])
            .map(record => record?.itemKey)
            .filter(key => !!key);
    }

    showSelectionWarning(message) {
        this.dispatchEvent(new ShowToastEvent({
            title: 'Information',
            message,
            variant: 'info'
        }));
    }

    async activateCloseForReviewSelection() {
        this.selectedRecordsToClose = [];
        this.closeForReviewEligibleTaskIds = new Set();

        const candidateKeys = [
            ...this.getRootSelectionKeys(this.filteredInProgress),
            ...this.getRootSelectionKeys(this.filteredClosedTasks),
            ...this.getRootSelectionKeys(this.filteredReturned),
            ...this.getRootSelectionKeys(this.filteredClosed)
        ];

        if (candidateKeys.length === 0) {
            this.isSelectionActive = false;
            this.showSelectionWarning('None of the selected tasks are available to be closed for review.');
            return;
        }

        try {
            const tasks = await getTasksForMassiveClosure({ selectionKeys: candidateKeys });
            const eligibleTaskIds = new Set(
                (tasks || [])
                    .filter(task => task.returnToProposalDisabled !== true)
                    .map(task => String(task.taskId))
            );

            if (eligibleTaskIds.size === 0) {
                this.isSelectionActive = false;
                this.showSelectionWarning('None of the selected tasks are available to be closed for review.');
                return;
            }

            this.closeForReviewEligibleTaskIds = eligibleTaskIds;
            this.isSelectionActive = true;
        } catch {
            this.isSelectionActive = false;
            this.dispatchEvent(new ShowToastEvent({
                title: 'Error',
                message: 'Unable to load eligible tasks for close for review.',
                variant: 'error'
            }));
        }
    }

    handleToggleClickCloseApproval() {
        if (this.massiveActionMode === 'closeForReview') {
            this.applyFilters();
            this.selectionWarningMessage = '';
        }

        this.massiveActionMode = 'closeApproval';

        // Si estamos abriendo la selección (isClickedCloseApproval es false)
        if (!this.isClickedCloseApproval) {
            // Obtener datos filtrados según el tab activo
            let currentFilteredData = [];
            if (this.activeTab === 'inProgress') {
                currentFilteredData = this.filteredInProgress;
            } else if (this.activeTab === 'closedTasks') {
                currentFilteredData = this.filteredClosedTasks;
            } else if (this.activeTab === 'returned') {
                currentFilteredData = this.filteredReturned;
            } else if (this.activeTab === 'closed') {
                currentFilteredData = this.filteredClosed;
            }

            // Si no hay datos disponibles, mostrar mensaje y no activar selección
            if (currentFilteredData.length === 0) {
                this.showSelectionWarning('There is no task available to be closed for approval.');
                return;
            }
        }

        // Invierte el estado (de false a true, y viceversa si se vuelve a clicar)
        this.isClickedCloseApproval = !this.isClickedCloseApproval;

        if (this.isClickedCloseApproval) {
            this.closeApprovalButtonLabel = 'Select tasks to close';
            this.buttonCloseApprovalVariant = 'brand';
            this.isSelectionActive = true;
        } else {
            this.closeApprovalButtonLabel = 'Close the approval';
            this.buttonCloseApprovalVariant = 'neutral';
            this.isSelectionActive = false;
        }
    }

    async handleClickCloseForReview() {
        this.massiveActionMode = 'closeForReview';
        this.isClickedCloseApproval = false;
        this.closeApprovalButtonLabel = 'Close the approval';
        this.buttonCloseApprovalVariant = 'neutral';
        await this.activateCloseForReviewSelection();
    }

    get closeForReviewButtonVariant() {
        return this.isSelectionActive && this.massiveActionMode === 'closeForReview' ? 'brand' : 'neutral';
    }

    get isCloseForReviewMode() {
        return this.massiveActionMode === 'closeForReview';
    }

    handleSelectionChange(event) {
        this.selectedRecordsToClose = event.detail.selectedRows;
    }

    // NUEVO: Al pulsar Cancelar
    handleCancelSelection() {
        this.isSelectionActive = false; // Oculta los checkboxes y el footer
        this.selectedRecordsToClose = []; // Limpiamos la memoria por si acaso
        this.closeForReviewEligibleTaskIds = new Set();
        this.closeApprovalButtonLabel = 'Close the approval';
        this.buttonCloseApprovalVariant = 'neutral';
        this.isClickedCloseApproval = false;
        this.massiveActionMode = 'closeApproval';
        this.applyFilters();
    }

    handleCloseModal() {
        this.isModalOpen = false;
        this.isSelectionActive = false;
        this.selectedRecordsToClose = [];
        this.closeForReviewEligibleTaskIds = new Set();
        this.closeApprovalButtonLabel = 'Close the approval';
        this.buttonCloseApprovalVariant = 'neutral';
        this.isClickedCloseApproval = false;
        this.massiveActionMode = 'closeApproval';
    }

    // NUEVO: Al pulsar Apply
    handleApplySelection() {
        // Validación de seguridad: Comprobar que hayan seleccionado algo
        if (this.selectedRecordsToClose.length === 0) {
            const isCloseForReview = this.massiveActionMode === 'closeForReview';
            const message = isCloseForReview
                ? 'None of the selected tasks are available to be closed for review.'
                : 'You have not selected any task to be closed for approval.';

            this.dispatchEvent(new ShowToastEvent({
                title: 'Information',
                message,
                variant: 'info'
            }));
            return; // Detenemos la ejecución para que no se abra el modal
        }

        if (this.massiveActionMode === 'closeForReview') {
            const eligibleSelections = this.selectedRecordsToClose.filter(selectionKey => {
                const taskId = this.extractTaskIdFromSelectionKey(selectionKey);
                return taskId && this.closeForReviewEligibleTaskIds.has(taskId);
            });

            if (eligibleSelections.length === 0) {
                this.dispatchEvent(new ShowToastEvent({
                    title: 'Information',
                    message: 'None of the selected tasks are available to be closed for review.',
                    variant: 'info'
                }));
                return;
            }

            this.selectedRecordsToClose = eligibleSelections;
        }

        // Si todo está bien, abrimos el modal
        this.isModalOpen = true;
    }

    handleApplyClosure(event) {
        const dataFromModal = event.detail;
        console.log('Datos listos para procesar en Apex:', JSON.stringify(dataFromModal));

        this.isModalOpen = false;
        this.isSelectionActive = false;
        this.selectedRecordsToClose = [];
        this.closeForReviewEligibleTaskIds = new Set();
        this.closeApprovalButtonLabel = 'Close the approval';
        this.buttonCloseApprovalVariant = 'neutral';
        this.isClickedCloseApproval = false;
        this.massiveActionMode = 'closeApproval';

        this.isDataReceived = false;
        this.loadData();
    }

        
    handleOpenScheduleSummaryModal() {
        this.showScheduleSummaryModal = true;
    }

    handleCloseScheduleSummaryModal() {
        this.showScheduleSummaryModal = false;
    }
    

    handleSort(event) {
    const { fieldName } = event.detail;
    if (!fieldName) return;

    if (this.sortedField === fieldName) {
        this.sortDirection = this.sortDirection === 'asc' ? 'desc' : 'asc';
    } else {
        this.sortedField = fieldName;
        this.sortDirection = 'asc';
    }

    // Marcamos qué columna está activa y en qué dirección, para que el hijo pinte el icono
    this.columns = this.columns.map(col => ({
        ...col,
        isSorted: col.fieldName === this.sortedField,
        sortDirection: col.fieldName === this.sortedField ? this.sortDirection : undefined
    }));

    this.isFiltering = true;
    setTimeout(() => {
        this.applySort();
        this.isFiltering = false;
    }, 50);
    }

    applySort() {
        if (!this.sortedField) return;

        this.filteredInProgress = this.sortTree(this.filteredInProgress);
        this.filteredClosedTasks = this.sortTree(this.filteredClosedTasks);
        this.filteredReturned = this.sortTree(this.filteredReturned);
        this.filteredClosed = this.sortTree(this.filteredClosed);

        this.currentInProgressPage = 1;
        this.currentClosedTasksPage = 1;
        this.currentReturnedPage = 1;
        this.currentClosedPage = 1;

        this.inProgressData = this.filteredInProgress.slice(0, this.pageSize);
        this.closedTasksData = this.filteredClosedTasks.slice(0, this.pageSize);
        this.returnedData = this.filteredReturned.slice(0, this.pageSize);
        this.closedData = this.filteredClosed.slice(0, this.pageSize);
    }

    sortTree(nodes) {
        const sorted = [...(nodes || [])].sort((a, b) => this.compareRecords(a, b));
        return sorted.map(node => {
            if (node.subitems && node.subitems.length > 0) {
                return { ...node, subitems: this.sortTree(node.subitems) };
            }
            return node;
        });
    }

    getSortValue(node, field) {
        // CIBGLOBALD-5139 - Personalised columns sort by the raw value (dates, numbers), not by the formatted text
        if (field && field.startsWith(DISPLAY_PREFIX)) {
            const values = this._sortValues.get(node.itemKey);
            return values ? values[field.substring(DISPLAY_PREFIX.length)] : '';
        }
        const column = (this.columns || []).find(col => col.fieldName === field);
        let raw = node[field];

        // Columnas tipo 'url' (ej. step, oppLineName) guardan un objeto {urlLabel, urlValue}
        if (column && column.type === 'url' && raw && typeof raw === 'object') {
            return raw.urlLabel || raw.urlValue || '';
        }
        return raw;
    }

    parseDate(dateStr) {
        // Formato: 27/May/2026 13:15:57
        if (!dateStr || typeof dateStr !== 'string') return null;

        const datePattern = /(\d{1,2})\/(\w+)\/(\d{4})\s+(\d{2}):(\d{2}):(\d{2})/;
        const match = dateStr.match(datePattern);

        if (!match) return null;

        const [, day, monthStr, year, hour, minute, second] = match;

        // Mapa de meses
        const monthMap = {
            'Jan': 0, 'Feb': 1, 'Mar': 2, 'Apr': 3, 'May': 4, 'Jun': 5,
            'Jul': 6, 'Aug': 7, 'Sep': 8, 'Oct': 9, 'Nov': 10, 'Dec': 11
        };

        const month = monthMap[monthStr];
        if (month === undefined) return null;

        // Retorna timestamp para poder comparar numéricamente
        return new Date(year, month, day, hour, minute, second).getTime();
    }

    compareRecords(a, b) {
        const field = this.sortedField;
        const valA = this.getSortValue(a, field);
        const valB = this.getSortValue(b, field);

        const aEmpty = valA === null || valA === undefined || valA === '';
        const bEmpty = valB === null || valB === undefined || valB === '';
        if (aEmpty && bEmpty) return 0;
        if (aEmpty) return 1;  // vacíos siempre al final
        if (bEmpty) return -1;

        // Detectar si es una fecha (por el nombre del campo)
        const dateFields = ['startDate', 'endDate'];
        if (dateFields.includes(field)) {
            const dateA = this.parseDate(String(valA));
            const dateB = this.parseDate(String(valB));

            if (dateA !== null && dateB !== null) {
                const result = dateA - dateB;
                return this.sortDirection === 'asc' ? -result : result;
            }
        }

        const numA = Number(valA);
        const numB = Number(valB);
        const bothNumeric = valA !== '' && valB !== '' && !isNaN(numA) && !isNaN(numB);

        const result = bothNumeric
            ? numA - numB
            : String(valA).localeCompare(String(valB), undefined, { sensitivity: 'base', numeric: true });

        return this.sortDirection === 'asc' ? -result : result;
    }

    // ---------------------------------------------------------------------------------------------------------------
    // CIBGLOBALD-5139 - Per-user personalization: columns, order, widths and formats (columns in
    // dmt_case_tasks_alternative_columns.js, saved view in DMT_User_Table_Preference__c through DMT_CaseTasksTable_Controller)
    // and Excel-like column filters (saved in the same record).
    // ---------------------------------------------------------------------------------------------------------------

    /** CIBGLOBALD-5139 - Loads the user's saved view (none = defaults). Any problem keeps the original 17 columns without personalization. */
    async loadTableConfig() {
        this._configRequested = true;
        try {
            const result = await getCaseTasksTablePreferences();
            if (result && result.success) {
                this.tablePreferences = buildPreferences(result.preferencesJson, this.tableCatalog);
                this.columnFilters = buildFilters(result.preferencesJson, this.tablePreferences, this.tableCatalog);
                this.hasSavedPreferences = !isBlank(result.preferencesJson);
                this.isPersonalized = true;
                this.buildColumns();
            } else if (result && !result.success) {
                this.showToast('Information', 'Your table settings could not be loaded; the default columns are shown.', 'info');
            }
        } catch (error) {
            this.showToast('Information', 'Your table settings could not be loaded; the default columns are shown.', 'info');
        }
    }

    get catalogByKey() {
        const map = {};
        (this.tableCatalog || []).forEach(column => {
            map[column.key] = column;
        });
        return map;
    }

    get preferenceByKey() {
        const map = {};
        (this.tablePreferences || []).forEach(preference => {
            map[preference.key] = preference;
        });
        return map;
    }

    /** CIBGLOBALD-5139 - Grid columns from the visible preferences, in the user's order. */
    buildColumns() {
        const catalog = this.catalogByKey;
        const columns = [];
        const widths = {};
        (this.tablePreferences || []).forEach(preference => {
            const definition = catalog[preference.key];
            if (!definition || !preference.visible) {
                return;
            }
            const isLink = definition.dataType === 'Link';
            const fieldName = isLink ? definition.wrapperProperty : DISPLAY_PREFIX + definition.key;
            columns.push({
                label: definition.label,
                fieldName,
                type: isLink ? 'url' : 'text',
                key: definition.key,
                filterable: definition.filterable === true,
                isFiltered: this.isColumnFiltered(definition.key),
                wrap: preference.format === 'text_wrap',
                // TASK keeps its original behaviour wherever it is: Case in a new browser tab, closed task in the modal
                urlTarget: isLink ? (definition.key === TASK_COLUMN_KEY ? '_blank' : '_self') : undefined,
                // TASK keeps the width it had as first column (no 130px cap) in any position
                fullWidth: definition.key === TASK_COLUMN_KEY,
                isSorted: fieldName === this.sortedField,
                sortDirection: fieldName === this.sortedField ? this.sortDirection : undefined
            });
            if (preference.width) {
                widths[fieldName] = preference.width;
            }
        });
        this.columnWidthsByField = widths;
        this.columns = columns;
    }

    /** CIBGLOBALD-5139 - Raw value of a catalog column for one row. */
    getRawValue(node, definition) {
        if (!node || !definition) {
            return null;
        }
        if (definition.rawValueProperty && !isBlank(node[definition.rawValueProperty])) {
            return node[definition.rawValueProperty];
        }
        if (definition.wrapperProperty) {
            return node[definition.wrapperProperty];
        }
        return null;
    }

    /** CIBGLOBALD-5139 - Displayed text, sort value and filter key of every catalog column, for every row of the tree. */
    enrichNodes(nodes) {
        const catalog = this.tableCatalog || [];
        const catalogByKey = this.catalogByKey;
        const preferences = this.preferenceByKey;
        const visit = list => {
            (list || []).forEach(node => {
                const sortValues = {};
                const filterKeys = {};
                catalog.forEach(definition => {
                    const format = (preferences[definition.key] || {}).format || definition.defaultFormat;
                    const raw = this.getRawValue(node, definition);
                    const currencyCode = definition.currencyColumn ? this.getRawValue(node, catalogByKey[definition.currencyColumn]) : null;
                    if (definition.dataType !== 'Link') {
                        // Original columns in their default format show exactly the server text they showed before
                        const keepServerText = definition.wrapperProperty && format === definition.defaultFormat;
                        node[DISPLAY_PREFIX + definition.key] = keepServerText
                            ? (isBlank(node[definition.wrapperProperty]) ? '' : node[definition.wrapperProperty])
                            : formatValue(raw, definition.dataType, format, currencyCode);
                    }
                    sortValues[definition.key] = sortValue(raw, definition.dataType);
                    filterKeys[definition.key] = filterEntry(raw, definition.dataType, format, currencyCode).key;
                });
                this._sortValues.set(node.itemKey, sortValues);
                this._filterKeys.set(node.itemKey, filterKeys);
                visit(node.subitems);
            });
        };
        visit(nodes);
    }

    /** CIBGLOBALD-5139 - Re-renders the rows after a format change (display text, search text, filters, paging). */
    refreshTableData() {
        this.enrichNodes(this.allData);
        this.separateByCategory(this.allData);
        this.buildFilterOptions();
        this.applyFilters();
    }

    isColumnFiltered(key) {
        return Array.isArray(this.columnFilters[key]) && this.columnFilters[key].length > 0;
    }

    getActiveColumnFilters(excludeColumnKey) {
        return Object.keys(this.columnFilters)
            .filter(key => key !== excludeColumnKey && this.isColumnFiltered(key))
            .map(key => ({ key, values: new Set(this.columnFilters[key]) }));
    }

    /** CIBGLOBALD-5139 - Same tree rule as the header multi-selects: a case stays when it or one of its tasks matches. */
    filterByColumns(data, columnFilters) {
        const matches = node => {
            const keys = this._filterKeys.get(node.itemKey) || {};
            return columnFilters.every(filter => filter.values.has(keys[filter.key] === undefined ? BLANK_KEY : keys[filter.key]));
        };
        return (data || []).filter(record => matches(record) || (record.subitems || []).some(sub => matches(sub)));
    }

    /** CIBGLOBALD-5139 - Distinct values (with row count) of a column among the rows that pass every other filter. */
    computeColumnFilterOptions(key) {
        const definition = this.catalogByKey[key];
        const lists = this.computeFilteredLists(key);
        if (!definition || !lists) {
            return [];
        }
        const format = (this.preferenceByKey[key] || {}).format || definition.defaultFormat;
        const catalogByKey = this.catalogByKey;
        const entries = new Map();
        const visit = nodes => {
            (nodes || []).forEach(node => {
                if (node.taskId) {
                    const currencyCode = definition.currencyColumn ? this.getRawValue(node, catalogByKey[definition.currencyColumn]) : null;
                    const entry = filterEntry(this.getRawValue(node, definition), definition.dataType, format, currencyCode);
                    const current = entries.get(entry.key) || { ...entry, count: 0 };
                    current.count++;
                    entries.set(entry.key, current);
                }
                visit(node.subitems);
            });
        };
        visit([...lists.inProgress, ...lists.closedTasks, ...lists.returned, ...lists.closed]);
        // Values already filtered stay in the list even when no row has them any more, so they can be unticked
        (this.columnFilters[key] || []).forEach(filteredKey => {
            if (!entries.has(filteredKey)) {
                entries.set(filteredKey, { key: filteredKey, label: (this.columnFilterLabels[key] || {})[filteredKey] || filteredKey, sort: '', count: 0 });
            }
        });
        return Array.from(entries.values()).sort((a, b) => compareFilterEntries(a, b, definition.dataType));
    }

    handleColumnFilterOpen(event) {
        const { fieldName, rect } = event.detail;
        const column = (this.columns || []).find(col => col.fieldName === fieldName);
        if (!column || !column.key) {
            return;
        }
        if (this.openFilter && this.openFilter.key === column.key) {
            this.openFilter = null;
            return;
        }
        this.openFilter = {
            key: column.key,
            label: column.label,
            rect,
            options: this.computeColumnFilterOptions(column.key),
            selectedKeys: this.columnFilters[column.key] || []
        };
    }

    handleColumnFilterApply(event) {
        const key = this.openFilter.key;
        const keys = event.detail.keys || [];
        const labels = {};
        this.openFilter.options.forEach(option => {
            labels[option.key] = option.label;
        });
        this.columnFilterLabels = { ...this.columnFilterLabels, [key]: labels };
        this.columnFilters = { ...this.columnFilters, [key]: keys };
        this.openFilter = null;
        this.afterColumnFilterChange();
        this.saveColumnFilters();
    }

    handleColumnFilterClear() {
        const key = this.openFilter.key;
        this.openFilter = null;
        this.removeColumnFilter(key);
    }

    /** CIBGLOBALD-5139 - Saves the column filters with the view, in the background (error toast only). */
    saveColumnFilters() {
        if (this.isPersonalized) {
            this.saveTablePreferences(this.tablePreferences, true);
        }
    }

    /** CIBGLOBALD-5139 - Pill labels of the saved filters (a value no longer in the rows shows its saved key). */
    loadColumnFilterLabels() {
        const labels = {};
        Object.keys(this.columnFilters).forEach(key => {
            labels[key] = {};
            this.computeColumnFilterOptions(key).forEach(option => {
                labels[key][option.key] = option.label;
            });
        });
        this.columnFilterLabels = labels;
    }

    handleColumnFilterClose() {
        this.openFilter = null;
    }

    handleRemoveFilterPill(event) {
        this.removeColumnFilter(event.target.name);
    }

    handleClearAllColumnFilters() {
        this.columnFilters = {};
        this.afterColumnFilterChange();
        this.saveColumnFilters();
    }

    removeColumnFilter(key) {
        const next = { ...this.columnFilters };
        delete next[key];
        this.columnFilters = next;
        this.afterColumnFilterChange();
        this.saveColumnFilters();
    }

    afterColumnFilterChange() {
        this.buildColumns();
        this.isFiltering = true;
        setTimeout(() => {
            this.applyFilters();
            this.isFiltering = false;
        }, 50);
    }

    get hasColumnFilters() {
        return Object.keys(this.columnFilters).some(key => this.isColumnFiltered(key));
    }

    /** CIBGLOBALD-5139 - One pill per filtered column: 'Task status: Pending, Approval +2'. */
    get columnFilterPills() {
        const catalog = this.catalogByKey;
        return Object.keys(this.columnFilters)
            .filter(key => this.isColumnFiltered(key))
            .map(key => {
                const labels = this.columnFilters[key].map(value => (this.columnFilterLabels[key] || {})[value] || value);
                const shown = labels.slice(0, 3).join(', ') + (labels.length > 3 ? ` +${labels.length - 3}` : '');
                const columnLabel = catalog[key] ? catalog[key].label : key;
                return { key, label: `${columnLabel}: ${shown}`, title: `${columnLabel}: ${labels.join(', ')}` };
            });
    }

    /** CIBGLOBALD-5139 - List of 0 or 1 popover, keyed by column so it is rebuilt when another column filter is opened. */
    get openFilterList() {
        return this.openFilter ? [this.openFilter] : [];
    }

    /** CIBGLOBALD-5139 - First non-empty value of each column in the user's rows, for the format preview. */
    buildSamples() {
        const samples = {};
        const catalogByKey = this.catalogByKey;
        const flat = this.allFlatDataForSearch || [];
        (this.tableCatalog || []).forEach(definition => {
            const node = flat.find(item => item.taskId && !isBlank(this.getRawValue(item, definition)));
            if (node) {
                samples[definition.key] = {
                    value: this.getRawValue(node, definition),
                    currencyCode: definition.currencyColumn ? this.getRawValue(node, catalogByKey[definition.currencyColumn]) : null
                };
            }
        });
        return samples;
    }

    async handleOpenTableSettings() {
        this.openFilter = null;
        const result = await DmtTableSettingsModal.open({
            size: 'medium',
            label: 'Table settings',
            description: 'Choose the columns, their order and how values are displayed',
            columns: this.tableCatalog,
            preferences: this.tablePreferences,
            samples: this.buildSamples(),
            hasSavedPreferences: this.hasSavedPreferences
        });
        if (!result) {
            return;
        }
        if (result.action === 'reset') {
            this.resetTablePreferences();
        } else if (result.action === 'save') {
            this.saveTablePreferences(result.preferences);
        }
    }

    /**
     * CIBGLOBALD-5139 - The screen changes at once (unless already shown, as after a resize) and the record is saved in the
     * background: no wait, no success message. If the save fails the screen keeps the user's choice and a toast says it
     * was not saved.
     */
    async saveTablePreferences(preferences, alreadyApplied) {
        if (!alreadyApplied) {
            this.applyTablePreferences(preferences);
        }
        const hadSavedPreferences = this.hasSavedPreferences;
        this.hasSavedPreferences = true;
        let message;
        try {
            const result = await saveCaseTasksTablePreferences({ preferencesJson: toPreferencesJson(preferences, this.columnFilters) });
            message = result && result.success ? null : (result && result.message) || 'Unknown error';
        } catch (error) {
            message = error && error.body ? error.body.message : 'Unknown error';
        }
        if (message) {
            this.hasSavedPreferences = hadSavedPreferences;
            this.showToast('Table settings not saved',
                `The table keeps your changes on this page, but they could not be saved for your next visits. ${message}`, 'error');
        }
    }

    /**
     * CIBGLOBALD-5139 - Shows the default view at once (dmt_case_tasks_alternative_columns.js), without column filters,
     * and deletes the saved record in the background. If the delete fails a toast says the saved settings will come back
     * on the next visit.
     */
    async resetTablePreferences() {
        const hadColumnFilters = this.hasColumnFilters;
        this.columnFilters = {};
        this.applyTablePreferences(defaultPreferences(this.tableCatalog));
        if (hadColumnFilters) {
            this.afterColumnFilterChange();
        }
        const hadSavedPreferences = this.hasSavedPreferences;
        this.hasSavedPreferences = false;
        let message;
        try {
            const result = await resetCaseTasksTablePreferences();
            message = result && result.success ? null : (result && result.message) || 'Unknown error';
        } catch (error) {
            message = error && error.body ? error.body.message : 'Unknown error';
        }
        if (message) {
            this.hasSavedPreferences = hadSavedPreferences;
            this.showToast('Default view not saved',
                `The table shows the default view now, but your saved settings could not be removed and will come back on your next visit. ${message}`, 'error');
        }
    }

    applyTablePreferences(preferences) {
        const previousFormats = JSON.stringify((this.tablePreferences || []).map(p => [p.key, p.format]));
        this.tablePreferences = preferences || [];
        const formatsChanged = previousFormats !== JSON.stringify(this.tablePreferences.map(p => [p.key, p.format]));
        // Filters on columns that are no longer visible are removed
        const visible = new Set(this.tablePreferences.filter(p => p.visible).map(p => p.key));
        const keptFilters = {};
        Object.keys(this.columnFilters).forEach(key => {
            if (visible.has(key)) {
                keptFilters[key] = this.columnFilters[key];
            }
        });
        const filtersChanged = Object.keys(keptFilters).length !== Object.keys(this.columnFilters).length;
        this.columnFilters = keptFilters;
        if (this.sortedField && this.sortedField.startsWith(DISPLAY_PREFIX) && !visible.has(this.sortedField.substring(DISPLAY_PREFIX.length))) {
            this.sortedField = null;
        }
        this.buildColumns();
        if (formatsChanged) {
            this.isFiltering = true;
            setTimeout(() => {
                this.refreshTableData();
                this.isFiltering = false;
            }, 50);
        } else if (filtersChanged) {
            this.afterColumnFilterChange();
        }
    }

    /** CIBGLOBALD-5139 - Width dragged in the grid: shown in the 4 tabs and saved 1 second after the last change. */
    handleColumnResize(event) {
        const { fieldName, width } = event.detail;
        const column = (this.columns || []).find(col => col.fieldName === fieldName);
        if (!column || !column.key) {
            return;
        }
        this.tablePreferences = this.tablePreferences.map(p => (p.key === column.key ? { ...p, width } : p));
        this.columnWidthsByField = { ...this.columnWidthsByField, [fieldName]: width };
        clearTimeout(this._widthSaveTimer);
        this._widthSaveTimer = setTimeout(() => {
            this.saveTablePreferences(this.tablePreferences, true);
        }, WIDTH_SAVE_DELAY);
    }

    showToast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }
}