import { LightningElement, api, wire } from "lwc";
import DMT_RecalcuationLine from "@salesforce/label/c.dmt_cl_recalculationLine";
import DES_lbl_SurveyWUTFeedback from "@salesforce/label/c.DES_lbl_SurveyWUTFeedback";
import { CurrentPageReference } from "lightning/navigation";
import { NavigationMixin } from "lightning/navigation";
import launchDealManagement from "@salesforce/apex/DMT_LaunchDealManagementService.launchDealManagement";
import resolveGroupAccountId from "@salesforce/apex/DMT_LaunchDealManagementService.resolveGroupAccountId";
import getSalesforceAccountIdsByCustomerIds from "@salesforce/apex/DMT_HPG_MainTableCustomController.getSalesforceAccountIdsByCustomerIds";
import fetchHierarchyPage from "@salesforce/apex/DMT_HPG_MainTableCustomController.fetchData";

// ─── CONSTANTS ───────────────────────────────────────────────────────────────
const FIELDS_LINES = ["countType", "line", "originGroup"];
const FIELDS_OPPS = ["countType", "opp"];
const FIELDS_PROFI = ["ClientId", "groupCode", "clientType", "originId"];
const FIELDS_WORKSPACE = [
    "UserInfo", "originId", "returnedDate", "groupName",
    "groupCode", "originGroup", "OppAccess", "hasOpportunityListAccess", "clientType", "ClientId", "taxpayerId",
    "isIfiCustomer", "clientRating"
];

const ARRAY_FIELDS = ["colLine", "line", "colOpp", "opp"];
const SALESFORCE_ID_REGEX = /^[a-zA-Z0-9]{15}([a-zA-Z0-9]{3})?$/;
const SCOPE_DEBUG = "[DMT_SCOPE_DEBUG]";
const SECTOR_DEBUG = "[DMT_SECTOR_DEBUG]";

function isValidSalesforceId(value) {
    return typeof value === "string" && SALESFORCE_ID_REGEX.test(value);
}

// ─── COMPONENT ───────────────────────────────────────────────────────────────

export default class DmtDealManagementWorkspace extends NavigationMixin(LightningElement) {

    originId;
    _urlRecordId;
    currentTab;
    viewTab;
    oppSelected;
    productSelected = "";
    originGroup;
    hasLoaded;
    sourceDataLoaded = false;
    currentSelectedCode; // Variable to track the currently loaded node code
    _scopeRequestId = 0;
    scopeCustomerCodes = [];
    scopeToMembers = false;
    scopeNodeType;
    scopeGoldenCodes = [];

    handleViewportResize = () => {
        this.updateManagementPanelHeight();
    };

    connectedCallback() {
        window.addEventListener("resize", this.handleViewportResize);
        window.visualViewport?.addEventListener("resize", this.handleViewportResize);
    }

    renderedCallback() {
        this.updateManagementPanelHeight();
    }

    disconnectedCallback() {
        window.removeEventListener("resize", this.handleViewportResize);
        window.visualViewport?.removeEventListener("resize", this.handleViewportResize);
        this._sectorHierarchyRequestId += 1;
    }

    updateManagementPanelHeight() {
        const activePanel = this.template.querySelector(
            ".slds-tabs_default__content.slds-show"
        );
        const workspace = this.template.querySelector(".main-wrapper");
        if (!activePanel || !workspace) {
            return;
        }

        const viewportHeight = window.visualViewport?.height ?? window.innerHeight;
        const panelTop = activePanel.getBoundingClientRect().top;
        const availableHeight = Math.max(0, Math.floor(viewportHeight - panelTop - 12));
        workspace.style.setProperty(
            "--dmt-management-panel-height",
            `${availableHeight}px`
        );
    }

    // ─── PUBLIC API ────────────────────────────────────────────────────────────

    @api
    get recordId() {
        return this._recordId;
    }
    set recordId(value) {
        this._recordId = value;
        if (!isValidSalesforceId(value)) {
            return;
        }
        if (value && !this.originId) {
            this.originId = value;
            this.loadWorkspaceData();
        }
    }

    @api
    get data() {
        return this.lineMgmtInput;
    }
    set data(value) {
        const rawData = value ?? {};
        this.sourceDataLoaded = true;
        this.hasListAccounts = true;
        this._sectorSelectionPending = false;

        this._updateBlock("Lines", rawData, FIELDS_LINES, () => {
            this.lineMgmtInput = this.mapData(rawData, FIELDS_LINES);
        });
        this._updateBlock("Opps", rawData, FIELDS_OPPS, () => {
            this.oppMgmtInput = this.mapData(rawData, FIELDS_OPPS);
        });
        this._updateBlock("Profi", rawData, FIELDS_PROFI, () => {
            this.profiMgmtInput = { ...this.profiMgmtInput, ...this.mapData(rawData, FIELDS_PROFI) };
            this._applyPendingProfiSelection();
        });
        this._updateBlock("Workspace", rawData, FIELDS_WORKSPACE, () => {
            const previousWorkspace = this.workspaceInput;
            this.workspaceInput = this.mapData(rawData, FIELDS_WORKSPACE);
            const sectorContextChanged = previousWorkspace.originId !== this.workspaceInput.originId
                || previousWorkspace.ClientId !== this.workspaceInput.ClientId
                || previousWorkspace.clientType !== this.workspaceInput.clientType;
            if (this._sectorSelectedClientId !== this.workspaceInput.ClientId) {
                this.sectorGeography = "";
            }
            this._sectorSelectedClientId = this.workspaceInput.clientType === "client"
                ? this.workspaceInput.ClientId : null;
            if (sectorContextChanged || !this.isSectorCustomer) {
                this.exitSectorHierarchy();
            }
            console.log("this.workspaceInput", JSON.stringify(this.workspaceInput));
            // Country Customer has no Opportunities access (hasOpportunityListAccess=false):
            // land directly on the Lines tab instead of the default Opportunities tab, which
            // would otherwise render empty for this account type.
            if (this.workspaceInput?.hasOpportunityListAccess === false && this.activeTab === "opps") {
                this.activeTab = "lines";
            }
            
            // Initialize currentSelectedCode based on the initial payload if it's the first load
            if (!this.currentSelectedCode) {
                 this.currentSelectedCode = this.workspaceInput?.clientType === "client" 
                    ? this.workspaceInput?.ClientId 
                    : this.workspaceInput?.groupCode;
            }
        });
        if (this.isSectorHierarchy && !this.isSectorCustomer) {
            this.exitSectorHierarchy();
        }
    }

    // ─── WIRE ──────────────────────────────────────────────────────────────────

    @wire(CurrentPageReference)
    getPageReference(pageRef) {
        if (!pageRef) return;
        this.currentPageReference = pageRef;
        
        if (isValidSalesforceId(pageRef.state?.c__recordId)) {
            if (!this.originId || this._urlRecordId !== pageRef.state.c__recordId) {
                this.originId = pageRef.state.c__recordId;
                this._urlRecordId = pageRef.state.c__recordId;
            }
        }

        if (pageRef.state.c__viewTab === "Profitability") {
            if (!this.isSectorHierarchy) {
                this.activeTab = "ProfitabilityTest";
            }
            // CIBGLOBALD-4907 - Do not merge oppSelected/productSelected into profiMgmtInput yet: at this
            // point workspaceInput may still be empty (launchDealManagement hasn't resolved)
            this._pendingProfiSelection = {
                oppSelected: pageRef.state.c__oppSelected,
                productSelected: pageRef.state.c__productSelected
            };
            this._applyPendingProfiSelection();
        }

        if (!this.sourceDataLoaded) {
            this.loadWorkspaceData();
        }
    }

    async loadWorkspaceData(force, requestIdOverride) {
        if (!isValidSalesforceId(this.originId) || (this.sourceDataLoaded && !force)) {
            console.info(SCOPE_DEBUG, "Carga omitida", JSON.stringify({
                originId: this.originId,
                sourceDataLoaded: this.sourceDataLoaded,
                force: !!force
            }));
            return;
        }

        const requestId = requestIdOverride ?? ++this._scopeRequestId;
        try {
            this.showSpinner = true;
            this._sectorSelectionPending = true;
            
            const requestPayload = {
                originId: this.originId,
                currentTab: this.currentTab,
                viewTab: this.viewTab,
                oppSelected: this.oppSelected,
                productSelected: this.productSelected,
                originGroup: this.originGroup,
                scopeToClient: this.scopeToClient,
                scopeCustomerCodes: this.scopeCustomerCodes,
                scopeToMembers: this.scopeToMembers,
                scopeNodeType: this.scopeNodeType,
                scopeGoldenCodes: this.scopeGoldenCodes
            };

            console.info(SCOPE_DEBUG, "Petición launchDealManagement", JSON.stringify({
                requestId,
                ...requestPayload
            }));
            const payload = await launchDealManagement(requestPayload);

            const opportunities = Array.isArray(payload?.opp) ? payload.opp : [];
            const accountCounts = opportunities.reduce((counts, opp) => {
                const accountId = opp?.AccountId || "sin AccountId";
                counts[accountId] = (counts[accountId] || 0) + 1;
                return counts;
            }, {});
            console.info(SCOPE_DEBUG, "Respuesta launchDealManagement", JSON.stringify({
                requestId,
                isLatestRequest: requestId === this._scopeRequestId,
                requestedOriginId: requestPayload.originId,
                requestedOriginGroup: requestPayload.originGroup,
                requestedScopeToClient: requestPayload.scopeToClient,
                responseOriginId: payload?.originId,
                responseOriginGroup: payload?.originGroup,
                responseGroupCode: payload?.groupCode,
                responseClientType: payload?.clientType,
                opportunityCount: opportunities.length,
                serverOpportunityCount: payload?.countType?.opportunity,
                opportunityAccountCounts: accountCounts
            }));
            console.info(SCOPE_DEBUG, "Oportunidades (Id y AccountId)", JSON.stringify(opportunities.map(opp => ({
                requestId,
                opportunityId: opp?.Id,
                accountId: opp?.AccountId,
                clientType: opp?.DMT_Client_Type__c
            }))));

            if (requestId !== this._scopeRequestId) {
                return;
            }

            this.data = payload;
            this.errorService = false;
            this.showDMT = true;
        } catch (error) {
            if (requestId !== this._scopeRequestId) {
                return;
            }
            console.error(SCOPE_DEBUG, "Fallo launchDealManagement", JSON.stringify({
                requestId,
                originId: this.originId,
                originGroup: this.originGroup,
                scopeToClient: this.scopeToClient,
                message: error?.body?.message || error?.message
            }));
            this.clearSelectedResults();
            this.errorService = true;
            this.showDMT = false;
            this.hasListAccounts = false;
        } finally {
            if (requestId === this._scopeRequestId) {
                this.showSpinner = false;
            }
        }
    }

    // ─── STATE ─────────────────────────────────────────────────────────────────

    activeTab = "opps";
    isSectorHierarchy = false;
    sectorGeography = "";
    sectorHierarchyData = [];
    sectorHierarchyLoading = false;
    sectorHierarchyError = "";
    sectorWorkspaceData = null;
    sectorLineMgmtInput = { line: [], countType: {} };
    sectorGroupCode = "";
    sectorGroupName = "";
    sectorSearchDate = "";
    sectorLineLoading = false;
    sectorLineError = "";
    sectorLineContext = null;
    _sectorLineRequestId = 0;
    _activeTabBeforeSector;
    _sectorHierarchyRequestId = 0;
    _sectorSelectionPending = false;
    _sectorSelectedClientId;
    scopeToClient = false;
    lineMgmtInput = {};
    oppMgmtInput = {};
    profiMgmtInput = { productSelected: "", oppSelected: "" };
    workspaceInput = {};
    isExpandedSideBar = true;
    accountName = null;
    currentPageReference;
    _pendingProfiSelection = null;

    get resolvedClientId() {
        const res = isValidSalesforceId(this.originId) ? this.originId : undefined;
        return res;
    }

    get resolvedGroupId() {
        return this.workspaceInput?.originGroup || this.originGroup || undefined;
    }
    get resolvedTaxpayerId() {
        return this.workspaceInput?.taxpayerId || this.taxpayerId || undefined;
    }

    _lastLines = null;
    _lastOpps = null;
    _lastProfi = null;
    _lastWorkspace = null;
    actionExecution = false;
    errorService = false;
    showDMT = false;
    hasListAccounts = false;
    showSpinner = true;
    showScheduleSummaryModal = false;
    scheduleSummaryData = null;

    labels = { DMT_RecalcuationLine };

    // ─── TAB GETTERS ───────────────────────────────────────────────────────────

    get visibleLineMgmtInput() {
        return this.isSectorHierarchy ? this.sectorLineMgmtInput : this.lineMgmtInput;
    }

    get showWorkspaceSpinner() {
        return this.showSpinner || (this.isSectorHierarchy && this.sectorLineLoading);
    }

    get showSectorLineError() {
        return this.isSectorHierarchy && !!this.sectorLineError;
    }

    get visibleLineContext() {
        return this.isSectorHierarchy && this.sectorLineContext ? this.sectorLineContext : {
            originId: this.resolvedClientId,
            originGroup: this.resolvedGroupId,
            taxpayerId: this.resolvedTaxpayerId,
            isIfiCustomer: this.workspaceInput.isIfiCustomer,
            clientRating: this.workspaceInput.clientRating
        };
    }

    get isTabLines() { return this.activeTab === "lines" }
    get isTabOpps() { return !this.isSectorHierarchy && this.activeTab === "opps" }
    get isTabProfitabilityTest() { return !this.isSectorHierarchy && this.activeTab === "ProfitabilityTest"}

    get isSectorCustomer() {
        return this.sourceDataLoaded && !this._sectorSelectionPending
            && this.workspaceInput.clientType === "client"
            && this.workspaceInput.isIfiCustomer === true
            && !!this.workspaceInput.ClientId && this.workspaceInput.ClientId !== "norecord"
            && this._sectorSelectedClientId === this.workspaceInput.ClientId;
    }

    get showSectorOpportunitiesTab() {
        return !this.isSectorHierarchy && this.workspaceInput.hasOpportunityListAccess;
    }

    get showSectorProfitabilityTab() {
        return !this.isSectorHierarchy && this.workspaceInput.OppAccess;
    }

    get isReadOnlyRole() {
        const role = this.workspaceInput.UserInfo?.DMT_User_Role__c;
        return !role || role.split(';').some(r => r.trim() === 'DMT_Read Only');
    }

    get hasAccessNewLine() {
        return this.activeTab === "lines" && this.workspaceInput.UserInfo?.hasAccessActions
            && (!this.isSectorHierarchy || (!this.sectorLineLoading && !this.sectorLineError && !!this.sectorLineContext));
    }

    get hasAccessRecalculateApprovals() {
        return this.activeTab === "lines" && this.workspaceInput.UserInfo?.hasAccessActions && !this.isReadOnlyRole
            && (!this.isSectorHierarchy || (!this.sectorLineLoading && !this.sectorLineError && !!this.sectorLineContext));
    }

    get showLineActionGroup() {
        return this.hasAccessNewLine || this.hasAccessRecalculateApprovals;
    }
    get hasAccessActionOpp() {
        return this.activeTab === "opps" && this.workspaceInput.UserInfo?.hasAccessActions;
    }

    get tabClassLines() { return this.tabClass("lines"); }
    get tabClassOpps() { return this.tabClass("opps"); }
    get tabClassProfitabilityTest() { return this.tabClass("ProfitabilityTest"); }

    get tabContentClassLines() { return this.tabContentClass("lines"); }
    get tabContentClassOpps() { return this.tabContentClass("opps"); }
    get tabContentClassProfitabilityTest() { return this.tabContentClass("ProfitabilityTest"); }

    tabClass(tab) {
        return `slds-tabs_default__item${this.activeTab === tab ? " slds-is-active" : ""}`;
    }

    tabContentClass(tab) {
        const base = "slds-tabs_default__content slds-box tabs-custom slds-m-horizontal_medium slds-m-top_small slds-p-around_small slds-p-top_none slds-p-bottom_none";
        return `${base}${this.activeTab === tab ? " slds-show" : " slds-hide"}`;
    }

    handleTabClick(event) {
        event.preventDefault();
        if (this.isSectorHierarchy && event.currentTarget.dataset.tab !== "lines") {
            return;
        }
        this.actionExecution = false;
        this.activeTab = event.currentTarget.dataset.tab;
    }

    get notErrorService(){ return !this.errorService }

    get classShowDMT(){
        return this.hasListAccounts === true ? "slds-grid slds-has-flexi-truncate main-wrapper" : "slds-grid slds-has-flexi-truncate main-wrapper slds-hidden"
    }

    get isExpandedSideBarClass() {
        return this.isExpandedSideBar
            ? "slds-col slds-size_4-of-12 slds-has-flexi-truncate sidebar-col"
            : "sidebar slds-col slds-size_1-of-12 slds-has-flexi-truncate sidebar-col";
    }

    get isExpandedContentClass() {
        return this.isExpandedSideBar
            ? "slds-col slds-size_8-of-12 slds-has-flexi-truncate content-col"
            : "content slds-col slds-size_11-of-12 slds-has-flexi-truncate content-col";
    }

    async handleHeaderAction(event) {
        const action = event.currentTarget.dataset.action;
        const selectorMap = {
            opps: "c-dmt-opportunities-managment-content",
            lines: "c-dmt-lines-management-content"
        };
        const selector = selectorMap[this.activeTab];
        if (selector) {
            this.actionExecution = true;
            this.actionExecution = !(await this.template.querySelector(selector)?.handleHeaderAction(action));
        }
    }
    
    handleSidebarToggle(event) {
        this.isExpandedSideBar = event.detail.isExpanded;
    }

    async handleSectorHierarchyToggle(event) {
        console.info(SECTOR_DEBUG, "Toggle recibido", JSON.stringify({
            isSectorHierarchy: this.isSectorHierarchy,
            isSectorCustomer: this.isSectorCustomer,
            actionExecution: this.actionExecution,
            originId: this.originId,
            clientId: this.workspaceInput.ClientId,
            geography: this.sectorGeography,
            requestedGroupId: event?.detail?.groupId,
            activeTab: this.activeTab
        }));
        if (this.actionExecution) {
            console.info(SECTOR_DEBUG, "Entrada omitida: acción en ejecución");
            return;
        }
        if (this.isSectorHierarchy) {
            this.exitSectorHierarchy();
            return;
        }
        if (!this.isSectorCustomer) {
            console.info(SECTOR_DEBUG, "Entrada omitida: cliente no elegible", JSON.stringify({
                sourceDataLoaded: this.sourceDataLoaded,
                selectionPending: this._sectorSelectionPending,
                clientType: this.workspaceInput.clientType,
                isIfiCustomer: this.workspaceInput.isIfiCustomer,
                selectedClientId: this._sectorSelectedClientId
            }));
            return;
        }

        this._activeTabBeforeSector = this.activeTab;
        this.activeTab = "lines";
        this.isSectorHierarchy = true;
        // The sector group is not supplied yet; an absent override keeps the normal request.
        await this.loadSectorHierarchy(event?.detail?.groupId);
    }

    async loadSectorHierarchy(groupId) {
        const requestId = ++this._sectorHierarchyRequestId;
        const scopeRequestId = this._scopeRequestId;
        const context = {
            originId: this.originId,
            clientId: this.workspaceInput.ClientId,
            geography: this.sectorGeography
        };
        const isCurrentRequest = () => requestId === this._sectorHierarchyRequestId
            && scopeRequestId === this._scopeRequestId && this.isSectorHierarchy
            && context.originId === this.originId
            && context.clientId === this.workspaceInput.ClientId;
        this.sectorHierarchyLoading = true;
        this.sectorHierarchyError = "";
        this.sectorHierarchyData = [];
        this.sectorWorkspaceData = null;
        this.sectorLineMgmtInput = { line: [], countType: {} };
        console.info(SECTOR_DEBUG, "Carga iniciada", JSON.stringify({
            requestId, scopeRequestId, ...context, groupId,
            previousTab: this._activeTabBeforeSector
        }));
        try {
            const payload = await this.loadSectorWorkspaceData(groupId);
            const sectorData = await this.collectSectorClients(payload, isCurrentRequest);
            console.info(SECTOR_DEBUG, "Respuesta recibida", JSON.stringify({
                requestId,
                isCurrentRequest: isCurrentRequest(),
                responseKeys: Object.keys(payload ?? {}),
                responseOriginId: payload?.originId,
                responseGroupCode: payload?.groupCode,
                responseOriginGroup: payload?.originGroup,
                responseClientId: payload?.ClientId,
                responseClientType: payload?.clientType,
                hierarchyClientCount: payload?.hierarchyClients?.length ?? 0,
                hierarchyPagination: payload?.hierarchyPagination,
                lineCount: Array.isArray(payload?.line) ? payload.line.length : 0,
                hierarchyRootCount: Array.isArray(sectorData) ? sectorData.length : 0
            }));
            if (isCurrentRequest()) {
                // Never use the normal data setter: risk and sector responses are independent.
                this.sectorWorkspaceData = payload;
                this.sectorHierarchyData = sectorData;
                this.sectorGroupCode = groupId || payload?.groupCode || sectorData[0]?.groupId || "";
                this.sectorGroupName = payload?.groupName || this.sectorGroupCode;
                this.sectorSearchDate = payload?.returnedDate || this.workspaceInput.returnedDate;
                // Start on the parent scope: include every loaded descendant, not the launch client only.
                await this.handleSectorChangeClient({ detail: {
                    clientType: "group", groupId: this.sectorGroupCode,
                    generalGroupCode: this.sectorGroupCode, clientName: this.sectorGroupName
                } });
                console.info(SECTOR_DEBUG, "Respuesta aplicada solo al sector", JSON.stringify({
                    requestId,
                    sectorLineCount: this.sectorLineMgmtInput.line.length,
                    riskLineCount: this.lineMgmtInput.line?.length ?? 0,
                    hierarchyRootCount: this.sectorHierarchyData?.length ?? 0
                }));
                if (!this.sectorHierarchyData?.length) {
                    console.warn(SECTOR_DEBUG,
                        "Tabla sectorial vacía: el servicio no ha devuelto clientes HPG.");
                }
            } else {
                console.info(SECTOR_DEBUG, "Respuesta descartada: contexto sectorial obsoleto", JSON.stringify({
                    requestId,
                    currentRequestId: this._sectorHierarchyRequestId,
                    scopeRequestId,
                    currentScopeRequestId: this._scopeRequestId,
                    isSectorHierarchy: this.isSectorHierarchy,
                    currentOriginId: this.originId,
                    currentClientId: this.workspaceInput.ClientId
                }));
            }
        } catch (error) {
            console.error(SECTOR_DEBUG, "Error de carga sectorial", JSON.stringify({
                requestId,
                isCurrentRequest: isCurrentRequest(),
                message: error?.body?.message || error?.message
            }));
            if (isCurrentRequest()) {
                this.sectorHierarchyError = error?.body?.message || error?.message
                    || "Unable to load the sector hierarchy.";
            }
        } finally {
            if (requestId === this._sectorHierarchyRequestId) {
                this.sectorHierarchyLoading = false;
            }
            console.info(SECTOR_DEBUG, "Carga finalizada", JSON.stringify({
                requestId,
                currentRequestId: this._sectorHierarchyRequestId,
                isSectorHierarchy: this.isSectorHierarchy,
                loading: this.sectorHierarchyLoading,
                error: this.sectorHierarchyError
            }));
        }
    }

    loadSectorWorkspaceData(groupId, selection = {}) {
        const sectorGroupId = typeof groupId === "string" ? groupId.trim() : "";
        // Keep the selected client's current contract until the sector group/scope is available.
        // The override affects this request only, never the normal workspace context.
        const requestPayload = {
            originId: this.originId,
            currentTab: this.currentTab,
            viewTab: this.viewTab,
            oppSelected: this.oppSelected,
            productSelected: this.productSelected,
            originGroup: sectorGroupId || this.originGroup,
            scopeToClient: this.scopeToClient,
            scopeCustomerCodes: [...this.scopeCustomerCodes],
            scopeToMembers: this.scopeToMembers,
            scopeNodeType: this.scopeNodeType,
            scopeGoldenCodes: [...this.scopeGoldenCodes],
            ...selection
        };
        console.info(SECTOR_DEBUG, "Petición launchDealManagement del sector",
            JSON.stringify({
                requestId: this._sectorHierarchyRequestId,
                hasSectorGroupOverride: !!sectorGroupId,
                ...requestPayload
            }));
        return launchDealManagement(requestPayload);
    }

    async collectSectorClients(payload, isCurrentRequest) {
        if (!isCurrentRequest()) return [];
        if (payload?.hierarchySuccess === false) {
            throw new Error(payload.hierarchyError || "Unable to load sector clients.");
        }
        if (!Array.isArray(payload?.hierarchyClients)) {
            throw new Error("Missing hierarchyClients. Deploy the updated Deal Management service.");
        }
        const clients = [...payload.hierarchyClients];
        let pagination = payload.hierarchyPagination;
        while (Number(pagination?.page) < Number(pagination?.totalPages)) {
            if (!isCurrentRequest()) return [];
            if (!payload.hierarchyRequest) throw new Error("Missing sector pagination context.");
            const page = Number(pagination.page) + 1;
            const result = await fetchHierarchyPage({
                ...payload.hierarchyRequest,
                page: String(page), pageSize: String(pagination.pageSize)
            });
            if (!isCurrentRequest()) return [];
            if (!result?.success) throw new Error(result?.errorMessage || "Unable to load sector page.");
            if (!result.pagination || Number(result.pagination.page) !== page) {
                throw new Error("Invalid sector pagination response.");
            }
            clients.push(...(Array.isArray(result.data) ? result.data : []));
            pagination = result.pagination;
            console.info(SECTOR_DEBUG, "Página sectorial acumulada", JSON.stringify({
                page, totalPages: pagination.totalPages, clientRowCount: clients.length
            }));
        }
        console.info(SECTOR_DEBUG, "Filas completas para la tabla reutilizada", JSON.stringify({
            clientRowCount: clients.length, pagination
        }));
        return clients;
    }

    async handleSectorChangeClient(event) {
        const detail = event.detail || {};
        if (!this.isSectorHierarchy || this.actionExecution) return;
        const type = (detail.clientType || "").toLowerCase();
        if (!["client", "group", "subgroup", "l3group"].includes(type)) return;
        this._lastSectorLineSelection = detail; // CIBGLOBALD-4872
        const sectorRequestId = this._sectorHierarchyRequestId;
        const requestId = ++this._sectorLineRequestId;
        const normalRequestId = this._scopeRequestId;
        const isCurrent = () => this.isSectorHierarchy
            && requestId === this._sectorLineRequestId
            && sectorRequestId === this._sectorHierarchyRequestId
            && normalRequestId === this._scopeRequestId;
        const isParent = type === "group" && detail.generalGroupCode === this.sectorGroupCode;
        const members = this.sectorHierarchyData.filter(row => {
            if (type === "client") return row.customerId === detail.clientId;
            if (isParent) return true;
            if (detail.groupId && row.groupId !== detail.groupId) return false;
            if (type === "group") return row.groupId === (detail.groupId || detail.generalGroupCode);
            if (row.subGroupId !== detail.subGroupId) return false;
            return type !== "l3group" || row.level3groupId === detail.level3GroupId;
        });
        const customerCodes = [...new Set(members.map(row => row.customerId).filter(Boolean))];
        const goldenCodes = [...new Set(members.map(row => row.goldenCustomerId).filter(Boolean))];
        this.sectorLineLoading = true;
        this.sectorLineError = "";
        this.sectorLineContext = null;
        this.sectorLineMgmtInput = { line: [], countType: {} };
        console.info(SECTOR_DEBUG, "Selección y ámbito de líneas sectoriales", JSON.stringify({
            requestId, type, groupId: detail.groupId, subGroupId: detail.subGroupId,
            level3GroupId: detail.level3GroupId, customerCodes, goldenCodes, isParent
        }));
        try {
            // An empty node must stay empty, never broaden to the normal root group.
            if (!customerCodes.length) return;
            let originId = this.sectorWorkspaceData?.originId || this.originId;
            if (type === "client") {
                const ids = await getSalesforceAccountIdsByCustomerIds({ customerIds: customerCodes });
                if (isValidSalesforceId(ids?.[detail.clientId])) originId = ids[detail.clientId];
            } else if (type === "group" || type === "subgroup") {
                const groupAccountId = await resolveGroupAccountId({
                    groupCode: detail.generalGroupCode || detail.groupId,
                    structureType: type === "subgroup" ? "Subgroup" : null
                });
                if (isValidSalesforceId(groupAccountId)) originId = groupAccountId;
            }
            if (!isCurrent()) return;
            const payload = await this.loadSectorWorkspaceData(this.sectorGroupCode, {
                originId, scopeToClient: false, scopeToMembers: true,
                originGroup: detail.generalGroupCode || this.sectorGroupCode,
                scopeNodeType: type, scopeCustomerCodes: customerCodes, scopeGoldenCodes: goldenCodes
            });
            if (!isCurrent()) return;
            this.sectorLineMgmtInput = this.mapData(payload ?? {}, FIELDS_LINES);
            this.sectorLineContext = {
                originId, originGroup: payload?.originGroup || this.sectorGroupCode,
                taxpayerId: payload?.taxpayerId,
                isIfiCustomer: payload?.isIfiCustomer, clientRating: payload?.clientRating
            };
            console.info(SECTOR_DEBUG, "Líneas aplicadas sin modificar riesgo ni árbol", JSON.stringify({
                requestId, lineCount: this.sectorLineMgmtInput.line.length, originId
            }));
        } catch (error) {
            if (isCurrent()) {
                this.sectorLineError = error?.body?.message || error?.message || "Unable to load sector lines.";
                console.error(SECTOR_DEBUG, "Error de líneas sectoriales", JSON.stringify({
                    requestId, message: this.sectorLineError
                }));
            }
        } finally {
            if (requestId === this._sectorLineRequestId) this.sectorLineLoading = false;
        }
    }

    exitSectorHierarchy() {
        const wasSectorHierarchy = this.isSectorHierarchy;
        const previousTab = this._activeTabBeforeSector;
        this.isSectorHierarchy = false;
        this._activeTabBeforeSector = undefined;
        this._sectorHierarchyRequestId += 1;
        this.sectorHierarchyLoading = false;
        this.sectorHierarchyError = "";
        this.sectorHierarchyData = [];
        this.sectorWorkspaceData = null;
        this.sectorLineMgmtInput = { line: [], countType: {} };
        this._sectorLineRequestId += 1;
        this.sectorLineLoading = false;
        this.sectorLineError = "";
        this.sectorLineContext = null;
        this._lastSectorLineSelection = null; // CIBGLOBALD-4872
        this.sectorGroupCode = "";
        this.sectorGroupName = "";
        this.sectorSearchDate = "";
        if (wasSectorHierarchy) {
            const canRestoreSectorTab = previousTab === "lines"
                || (previousTab === "opps" && this.showSectorOpportunitiesTab)
                || (previousTab === "ProfitabilityTest" && this.showSectorProfitabilityTab);
            this.activeTab = canRestoreSectorTab ? previousTab : "lines";
        }
        if (wasSectorHierarchy) {
            console.info(SECTOR_DEBUG, "Salida del sector: datos de riesgo restaurados sin petición", JSON.stringify({
                originId: this.originId,
                clientId: this.workspaceInput.ClientId,
                activeTab: this.activeTab,
                riskLineCount: this.lineMgmtInput.line?.length ?? 0,
                currentRequestId: this._sectorHierarchyRequestId
            }));
        }
    }
    
    handleRefreshPage() {
        window.location.reload();
    }

    // CIBGLOBALD-4872 - Enhancement to existing process: reloads the Lines tab after a bulk action of
    // dmtLinesManagementContent (event refreshlines; its pubsub REFRESH_DATA event has no listener on this page), for
    // the scope on screen: the sector view repeats its last selection (handleSectorChangeClient), the normal view
    // reloads launchDealManagement for the selected client or group (loadWorkspaceData)
    _lastSectorLineSelection = null;
    async handleRefreshLines() {
        if (this.isSectorHierarchy) {
            if (this._lastSectorLineSelection) {
                await this.handleSectorChangeClient({ detail: this._lastSectorLineSelection });
            }
            return;
        }
        await this.loadWorkspaceData(true);
    }

    /** CIBGLOBALD-4295 - Opens the WUT proactive feedback form (custom label DES_lbl_SurveyWUTFeedback) in a new tab, same as dmt_highlight_panel. */
    handleFeedbackClick() {
        window.open(DES_lbl_SurveyWUTFeedback, '_blank', 'noopener,noreferrer');
    }

    handleOpenScheduleSummaryModal() {
        this.showScheduleSummaryModal = true;
    }

    handleCloseScheduleSummaryModal() {
        this.showScheduleSummaryModal = false;
    }

    handleScheduleSummarySave(event) {
        this.scheduleSummaryData = event.detail;
        this.showScheduleSummaryModal = false;
    }

    serviceError(event) {
        if (!this.sourceDataLoaded) return;
        this.showDMT = false;
        this.errorService = true;
        this.showSpinner = false;
        this.hasListAccounts = false;
    }

    async handleChangeClient(event) {
        const { clientType, subGroupName, clientName, clientId, generalGroupCode,
            groupId, subGroupId, level3GroupId, clients, goldenCodes, countryIfoId } = event.detail;
        this.showSpinner = false;

        const cType = (clientType || "").toLowerCase();
        const isClientNode = (cType === "client" || cType === "subsidiary" || cType === "customer");
        const isScopedHierarchyNode = cType === "subgroup" || cType === "l3group";
        const selectionKey = [cType, groupId, subGroupId, level3GroupId, isClientNode ? clientId : generalGroupCode]
            .filter(Boolean).join(":");

        this.accountName = cType === "subgroup" ? subGroupName : clientName;

        const newCode = isClientNode ? clientId : generalGroupCode;
        if (newCode) {
            this._sectorSelectedClientId = isClientNode ? clientId : null;
            this.sectorGeography = isClientNode ? (countryIfoId || "").trim() : "";
        }
        console.info(SCOPE_DEBUG, "Selección recibida", JSON.stringify({
            clientType,
            isClientNode,
            groupId,
            subGroupId,
            level3GroupId,
            generalGroupCode,
            selectedClientCode: isClientNode ? clientId : undefined,
            newCode,
            selectionKey,
            previousSelectedCode: this.currentSelectedCode,
            previousOriginId: this.originId,
            previousOriginGroup: this.originGroup
        }));

        // Compare against our component-level state variable instead of re-evaluating workspaceInput
        const legacyInitialSelectionMatches = (cType === "group" || isClientNode)
            && newCode === this.currentSelectedCode;
        if (!newCode || (!this._sectorSelectionPending
            && (selectionKey === this.currentSelectedCode || legacyInitialSelectionMatches))) {
            console.info(SCOPE_DEBUG, "Selección omitida", JSON.stringify({
                reason: !newCode ? "sin código" : "mismo código",
                newCode
            }));
            return;
        }

        this._sectorSelectionPending = true;
        if (!isClientNode || clientId !== this.workspaceInput.ClientId) {
            this.exitSectorHierarchy();
        }
        const previousOriginId = this.originId;

        const requestId = ++this._scopeRequestId;
        if (isClientNode) {
            let resolvedId;
            try {
                const accountIdsByCode = await getSalesforceAccountIdsByCustomerIds({ customerIds: [clientId] });
                resolvedId = accountIdsByCode?.[clientId];
                console.info(SCOPE_DEBUG, "Cuenta cliente resuelta", JSON.stringify({
                    clientId,
                    resolvedId
                }));
            } catch (error) {
                console.error('[DMT_WORKSPACE_DEBUG] Error fetching Salesforce ID:', error);
                resolvedId = null;
            }
            // Only the latest selection may clear its pending state; stale responses must not expose old eligibility.
            if (requestId !== this._scopeRequestId) return;
            if (!isValidSalesforceId(resolvedId) && !isValidSalesforceId(this.originId)) {
                console.warn('[DMT_WORKSPACE_DEBUG] No Account context for customer-code-only selection:', clientId);
                this.clearSelectedResults();
                return;
            }
            if (isValidSalesforceId(resolvedId)) {
                this.originId = resolvedId;
            } else {
                console.warn('[DMT_WORKSPACE_DEBUG] Loading by HPG customer code; Account is unresolved:', clientId);
            }
            this.scopeToClient = false;
            this.scopeToMembers = true;
            this.scopeNodeType = 'client';
            this.scopeCustomerCodes = [clientId];
        } else {
            // Resolve the Account represented by the selected group/subgroup node.
            // `_urlRecordId` cannot be used here: when Deal Management was opened from
            // a subsidiary it still points to that subsidiary, not to the selected group.
            let resolvedGroupAccountId;
            try {
                resolvedGroupAccountId = await resolveGroupAccountId({
                    groupCode: generalGroupCode,
                    structureType: cType === "subgroup" ? "Subgroup" : null
                });
                console.info(SCOPE_DEBUG, "Cuenta grupo/subgrupo resuelta", JSON.stringify({
                    clientType,
                    generalGroupCode,
                    resolvedGroupAccountId
                }));
            } catch (error) {
                console.error('[DMT_WORKSPACE_DEBUG] Error resolving selected group Account ID:', error);
                resolvedGroupAccountId = null;
            }
            if (!isValidSalesforceId(resolvedGroupAccountId)) {
                let parentContextId;
                if (isScopedHierarchyNode && groupId) {
                    try {
                        parentContextId = await resolveGroupAccountId({ groupCode: groupId, structureType: null });
                    } catch (error) {
                        console.warn('[DMT_WORKSPACE_DEBUG] Could not resolve parent context for hierarchy node:', groupId);
                    }
                }
                if (requestId !== this._scopeRequestId) return;
                if (!isScopedHierarchyNode || (!isValidSalesforceId(parentContextId) && !isValidSalesforceId(this.originId))) {
                    console.warn('[DMT_WORKSPACE_DEBUG] No safe Account context for selected hierarchy node:', generalGroupCode);
                    this.clearSelectedResults();
                    return;
                }
                resolvedGroupAccountId = isValidSalesforceId(parentContextId) ? parentContextId : this.originId;
                console.warn('[DMT_WORKSPACE_DEBUG] Using parent/current Account only as workspace context; extraction remains member-scoped:', generalGroupCode);
            }

            if (requestId !== this._scopeRequestId) return;
            this.originId = resolvedGroupAccountId;
            this.originGroup = generalGroupCode;
            this.scopeToClient = false;
            this.scopeToMembers = isScopedHierarchyNode;
            this.scopeNodeType = isScopedHierarchyNode ? cType : undefined;
            this.scopeCustomerCodes = isScopedHierarchyNode
                ? [...new Set((Array.isArray(clients) ? clients : []).map(client => client?.customerId).filter(Boolean))]
                : [];
        }

        if (requestId !== this._scopeRequestId) {
            return;
        }

        // CIBGLOBALD-4907 - Same Account as already loaded (see comment above previousOriginId):
        // this is the tree's auto-preselect synthetic click, not a real client change. Update the
        // bookkeeping so future comparisons use the new code/key, but skip the reload so the
        // Profitability Test selection (profiMgmtInput.oppSelected/productSelected) is preserved.
        if (isValidSalesforceId(previousOriginId) && this.originId === previousOriginId) {
            console.info(SCOPE_DEBUG, "Selección omitida", JSON.stringify({
                reason: "mismo originId (auto-preselect del árbol)",
                originId: this.originId,
                newCode,
                selectionKey
            }));
            this.scopeGoldenCodes = Array.isArray(event.detail?.goldenCodes) ? event.detail.goldenCodes : [];
            this.currentSelectedCode = selectionKey;
            this._sectorSelectionPending = false;
            return;
        }

        this.scopeGoldenCodes = Array.isArray(goldenCodes) ? goldenCodes : [];
        this.currentSelectedCode = selectionKey;

        console.info(SCOPE_DEBUG, "Ámbito listo para cargar", JSON.stringify({
            clientType,
            selectedCode: newCode,
            originId: this.originId,
            originGroup: this.originGroup,
            scopeToClient: this.scopeToClient
        }));

        this.profiMgmtInput = { ...this.profiMgmtInput, productSelected: "", oppSelected: "" };
        this._pendingProfiSelection = null;
        this.sourceDataLoaded = false;
        
        await this.loadWorkspaceData(true, requestId);
    }

    _applyPendingProfiSelection() {
        if (!this._pendingProfiSelection || !this.sourceDataLoaded) {
            return;
        }
        const { oppSelected, productSelected } = this._pendingProfiSelection;
        this._pendingProfiSelection = null;
        this.profiMgmtInput = {
            ...this.profiMgmtInput,
            oppSelected,
            productSelected
        };
    }

    clearSelectedResults() {
        this._sectorSelectionPending = true;
        this.exitSectorHierarchy();
        this.oppMgmtInput = {
            ...this.oppMgmtInput,
            opp: [],
            countType: { ...(this.oppMgmtInput?.countType || {}), opportunity: 0 }
        };
        this.lineMgmtInput = {
            ...this.lineMgmtInput,
            line: [],
            lineFil: [],
            countType: { ...(this.lineMgmtInput?.countType || {}), line: 0 }
        };
        this.showSpinner = false;
    }

    _serializeFields(data, fields) {
        const subset = {};
        fields.forEach((f) => (subset[f] = data[f] ?? null));
        return JSON.stringify(subset);
    }

    _updateBlock(blockKey, rawData, fields, updater) {
        const snapshotKey = `_last${blockKey}`;
        const current = this._serializeFields(rawData, fields);
        const changed = current !== this[snapshotKey];
        if (changed) {
            this[snapshotKey] = current;
            updater();
        }
    }

    mapData(d, fields) {
        const mapped = {};
        fields.forEach((f) => {
            mapped[f] = ARRAY_FIELDS.includes(f)
                ? (Array.isArray(d[f]) ? d[f] : [])
                : (d[f] ?? null);
        });
        return mapped;
    }
}