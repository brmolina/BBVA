/**
 * @class   DMT_RendererFactory
 * @description Central registry mapping DMT component names (as stored in DMT_Items__c)
 *              to their concrete DMT_ViewRenderer implementation classes.
 *
 * To add a new renderer:
 * 1. Create a class that implements DMT_ViewRenderer and overrides renderHtml().
 * 2. Add an entry to rendererMap below: 'Component Name' => MyRenderer.class
 * 3. Grant classAccesses to the new class in all relevant DMT permission sets
 *    (ConsultationIT, DMT_Access, DMT_Approver_Configuration, DMT_Approver_Task,
 *    DMT_CommercialActivity, DMT_Integration_Analytics, DMT_Limit_Test, DMT_ReadOnly).
 * 4. CIBGLOBALD-4117 - Approval restart: if the component shows data an approver signs off on,
 *    make it tracked, or changes to that data never reopen approval tasks:
 *    a. On the delegator registered in rendererMap: implement DMT_TrackedComponent with
 *       isComponentTracked() returning true, plus the same tracking interfaces as its record-type
 *       renderers, delegating to them (example: DMT_ProductsRenderer). Without this switch the
 *       component is left out of getTrackedComponentNames(), is never stored in a task snapshot
 *       (DMT_TaskStatusWhenCompleted__c.DMT_TrackedComponents__c) and is never compared.
 *    b. On each record-type renderer, by data source:
 *       - fields of the record only: DMT_FieldTrackableRenderer.getTrackedFields();
 *       - child objects too: DMT_MultiObjectFieldTrackableRenderer.getTrackedFieldsByObject() AND
 *         getChildSections(), reusing the existing section key of the same child object
 *         (opportunityLineItem, opportunityUnderlying...); a child field without its ChildSection
 *         is never compared;
 *       - data from a callout: DMT_CalloutTrackableRenderer.
 *    c. Build the tracked field list from the same method that builds the displayed fields.
 *    Display-only components (status, process flows) stay untracked. Only snapshots taken after
 *    the deploy include a newly tracked component.
 *    References: DMT_ProductsRenderer / DMT_OpportunityProductsRenderer (fields + child sections),
 *    DMT_InfoRenderer / DMT_OpportunityInfoRenderer (record fields only).
 */
public without sharing class DMT_RendererFactory {
    /*
     * ─────────────────────────────────────────────────────────────────────────
     * HTML DESIGN CONTRACT — read this before implementing a new renderer
     * ─────────────────────────────────────────────────────────────────────────
     * Every renderer's output is used for two purposes:
     *   A) PDF generation via Blob.toPdf() (DMT_BlobBuilderForPDF)
     *   B) Version snapshot diff in dmt_lineVersions_compare (htmlVersionNormalizer.js)
     *
     * Both require specific HTML conventions described below.
     * Reference implementation: DMT_TreasuryLineInfoRenderer.cls (fully compliant).
     *
     * ── A. PDF RENDERING (Blob.toPdf) ────────────────────────────────────────
     *
     * Blob.toPdf() uses a Paged Media CSS renderer. Apply these inline styles
     * on block elements (<div>, <table>, <tr>, <p>, etc.) to control pagination:
     *
     *   page-break-inside: avoid   — keeps the block on one page; if it does not
     *                                 fit, the whole block moves to the next page.
     *                                 Use on every field block and table row group.
     *   page-break-before: always  — forces a new page before the element.
     *                                 Use for major section headings.
     *   page-break-before: avoid   — keeps the element attached to the preceding block.
     *   page-break-after:  always  — forces a new page after the element.
     *   page-break-after:  avoid   — prevents a break immediately after the element.
     *   widows:  2                 — min lines that must appear at the TOP of the
     *                                 new page when a paragraph is split.
     *   orphans: 2                 — min lines that must remain at the BOTTOM of the
     *                                 first page when a paragraph is split.
     *   (Modern aliases break-inside / break-before / break-after are also accepted.)
     *
     * Global page layout — place inside a <style> tag in the rendered HTML:
     *
     *   @page { size: A4 portrait; margin: 2cm; }
     *   @page :first { ... }   — first page only
     *   @page :left  { ... }   — even (left-hand) pages
     *   @page :right { ... }   — odd (right-hand) pages
     *
     * Margin boxes (repeating headers / footers) — nested inside @page:
     *
     *   @top-left / @top-center / @top-right
     *   @bottom-left / @bottom-center / @bottom-right
     *   @left-top / @left-middle / @left-bottom
     *   @right-top / @right-middle / @right-bottom
     *
     *   Example: @page { @bottom-right { content: counter(page) " / " counter(pages); } }
     *
     * Generated content keywords (use inside margin boxes or ::before / ::after):
     *
     *   content: "Static text"
     *   content: counter(page)                              — current page number
     *   content: counter(pages)                             — total pages
     *   content: "Page " counter(page) " of " counter(pages)
     *   content: string(varName)  — repeats text set on an element via
     *                               string-set: varName content(text)
     *
     * ── B. VERSION DIFF TAGGING (htmlVersionNormalizer.js) ───────────────────
     *
     * Add data-dmt-* attributes so htmlVersionNormalizer.js uses the accurate
     * tagged path for field-level diff instead of the heuristic fallback.
     *
     * Add this comment before the class declaration in every renderer that builds
     * HTML directly (signals compliance to both humans and tooling):
     *
     *   // This renderer builds HTML directly. data-dmt-* attributes are added so
     *   // htmlVersionNormalizer.js can use the tagged path for accurate field-level diff comparison.
     *
     * FIELD ROWS — label + value pairs:
     *
     *   <tr data-dmt-row="field">
     *     <td data-dmt-pair="1" data-dmt-label="Label Text:"> ... </td>
     *     <td data-dmt-pair="1" data-dmt-value="true"> value </td>
     *     <!-- second pair in the same row (optional): -->
     *     <td data-dmt-pair="2" data-dmt-label="Second Label:"> ... </td>
     *     <td data-dmt-pair="2" data-dmt-value="true"> value2 </td>
     *   </tr>
     *   Rules: data-dmt-label value must match visible label text including any
     *   trailing colon. data-dmt-pair groups label+value cells; use N=1 and N=2
     *   when two fields share one row.
     *
     * TITLE ROWS — section headings with no label+value pair:
     *
     *   <tr data-dmt-row="title"><td colspan="N"> Section Heading </td></tr>
     *
     * CHECKBOX ROWS — boolean fields rendered as a visual indicator:
     *
     *   <tr data-dmt-row="checkbox">
     *     <td data-dmt-pair="1" data-dmt-label="Label:"> ... </td>
     *     <td data-dmt-pair="1" data-dmt-value="true"> ✓ or ✗ or equivalent </td>
     *   </tr>
     *   The diff engine compares the text content of the value cell as a string,
     *   so any stable representation (✓/✗, Yes/No, true/false) works.
     *
     * DATA TABLES — column-header tables with data rows:
     *
     *   <table data-dmt-table="true">
     *     <tr data-dmt-table-title="true"><td colspan="N">Title</td></tr>  <!-- optional -->
     *     <tr data-dmt-table-header="true">
     *       <th data-dmt-header-cell="true">Col A</th>
     *       <th data-dmt-header-cell="true">Col B</th>
     *     </tr>
     *     <tr data-dmt-table-row="true">
     *       <td data-dmt-cell="true">value</td>
     *       <td data-dmt-cell="true">value</td>
     *     </tr>
     *   </table>
     *
     * TRAFFIC LIGHTS:
     *
     *   Via DMT_FormattingUtils.renderTrafficLight() / renderTrafficLightSingle():
     *     Already tagged — do NOT add manual attributes.
     *
     *   Built inline (without FormattingUtils), add on the outermost container:
     *     data-dmt-traffic="RED|YELLOW|GREEN|GREY|WHITE"
     *     data-dmt-traffic-mode="single"   — one circle, one active color
     *     data-dmt-traffic-mode="triple"   — three circles, active one highlighted
     *
     * SECTION WRAPPER:
     *   DMT_ViewController.loadComponentsForView wraps each renderer's output in:
     *     <section data-dmt-component="true" data-dmt-component-name="Component Name">
     *   Renderers do not add this wrapper themselves.
     */
    private static Map<String, Type> rendererMap = new Map<String, Type>{
        'Line Info' => DMT_InfoRenderer.class,
        'Opportunity Info' => DMT_InfoRenderer.class,
        'Underwriting' => DMT_UnderwritingRenderer.class,
        'Client' => DMT_ClientRenderer.class,
        'clients Table' => DMT_OpportunityClientsTableRenderer.class,
        'Approval Modifications' => DMT_ApprovalModificationsRenderer.class,
        'Approval Process Data' => DMT_ApprovalProcessDataRenderer.class,
        'Commercial Process Data' => DMT_CommercialProcessDataRenderer.class,
        'Participants' => DMT_ParticipantRenderer.class,
        'Products' => DMT_ProductsRenderer.class,
        'Sustainability' => DMT_SustainabilityRenderer.class,
        'Passport' => DMT_PassportRenderer.class,
        'Limit' => DMT_LimitRenderer.class,
        'Limit Visual' => DMT_LimitVisualRenderer.class,
        'Profitability' => DMT_ProfitabilityRenderer.class,
        'Economics' => DMT_EconomicsRenderer.class,
        'Approval Process' => DMT_ApprovalProcessFlowRenderer.class,
        'Validation Process' => DMT_PassportProcessFlowRenderer.class,
        'Basic Financials' => DMT_BasicFinancialsRenderer.class,
        'Client Information' => DMT_ClientInformationRenderer.class,
        'Business Plan Data' => DMT_BusinessPlanDataRenderer.class,
        'Client Tier' => DMT_ClientTierRenderer.class,
        'Sustainable Finance' => DMT_SustainableFinanceRenderer.class,
        'Main Characteristics of the Deal' => DMT_MainCharacteristicsOfTheDealRenderer.class,
        'Other Aspect' => DMT_OtherAspectRenderer.class,
        'Risks' => DMT_RisksRenderer.class,
        'Basic Requirement' => DMT_BasicRequirementRenderer.class,
        'Intro Opportunity Deal' => DMT_IntroOpportunityDealRenderer.class,
        'Active Related Lines'=>DMT_ActiveRelatedLinesRenderer.class,
        'Sanction Approval Info' => DMT_SanctionApprovalInfoRenderer.class,
        'Approval Info' => DMT_InfoRenderer.class,
        'Sanction Client' => DMT_SanctionClientRenderer.class,
        'Sanction Products' => DMT_SanctionProductsRenderer.class,
        'Sanction Participants' => DMT_SanctionParticipantsRenderer.class,
        'Sanction Approval Process Data' => DMT_SanctionApprovalProcessDataRenderer.class,
        'Sanction Passport' => DMT_SanctionPassportRenderer.class,
        'Sanction Limit' => DMT_SanctionLimitRenderer.class,
        'Sanction Limit Visual' => DMT_SanctionLimitVisualRenderer.class,
        'Product Simple' => DMT_ProductSimpleRenderer.class,
        'Client NBC' => DMT_ClientNBCRenderer.class,
        'Profitability Summaries' => DMT_ProfitabilitySummariesRenderer.class,
        'Profitability Visual' => DMT_ProfitabilityVisualRenderer.class,
        'Status' => DMT_StatusOnlyRenderer.class,
        // NBC IB&F Components 
        'NBC Opportunity Info' => DMT_NBC_OpportunityInfoRenderer.class,
        'NBC Client' => DMT_NBC_ClientRenderer.class,
        'NBC Main Characteristics of the Deal' => DMT_NBC_MainChOfTheDealRenderer.class,
        'NBC Basic Requeriment' => DMT_NBC_BasicRequirementRenderer.class,
        'NBC Deal' => DMT_NBC_DealRenderer.class,
        'NBC Transaction Overview' => DMT_NBC_TransactionOverviewRenderer.class,
        'NBC Economics' => DMT_NBC_EconomicsRenderer.class,
        'NBC Basic Financials' => DMT_NBC_BasicFinancialsRenderer.class,
        'NBC Business Plan Data' => DMT_NBC_BusinessPlanDataRenderer.class,
        'NBC Client Information' => DMT_NBC_ClientTierRenderer.class,
        'NBC Risk' => DMT_NBC_RiskRenderer.class,
        'NBC Other Aspects' => DMT_NBC_OtherAspectsRenderer.class,
        'NBC Requirements' => DMT_NBC_RequirementsRenderer.class,
        'NBC Assessment' => DMT_NBC_AssessmentRenderer.class,
        'NBC Sustainability Indicators' => DMT_NBC_SustainabilityIndicatorsRenderer.class,
        'NBC Sustainability Labels' => DMT_NBC_SustainabilityLabelsRenderer.class,
        'NBC Sppi Test' => DMT_NBC_SppiTestRenderer.class,
        'NBC Approval Process' => DMT_NBC_ApprovalProcessRenderer.class,
        'NBC Validation Process' => DMT_NBC_ValidationProcessRenderer.class,
        'NBC XSell Geographies' => DMT_NBC_XSellGeographiesRenderer.class,
        'Has Prospect' => DMT_HasProspectRenderer.class,
        // GBT Local components
        'GTB Local NBC Client' => DMT_GTB_Local_ClientRenderer.class,
        'GTB Local NBC Main Characteristics of the Deal' => DMT_GTB_Local_MainChOfTheDealRenderer.class,
        'GTB Local NBC Basic Requeriment' => DMT_GTB_Local_BasicRequirementRenderer.class,
        'GTB Local NBC Deal' => DMT_GTB_Local_DealRenderer.class,
        'GTB Local NBC Other Aspects' => DMT_GTB_Local_OtherAspectsRenderer.class,
        'GTB Local NBC Sustainability Labels' => DMT_GTB_Local_SustainbilityLbelsRenderer.class,
        // GBT Global components
        'GTB Global Client' => DMT_GTB_Global_ClientRenderer.class,
        'GTB Global Main Characteristics of the Deal' => DMT_GTB_Global_MainChOfTheDealRenderer.class,
        'GTB Global Basic Requeriment' => DMT_GTB_Global_BasicRequirementRenderer.class,
        'GTB Global Risk' => DMT_GTB_Global_RiskRenderer.class,
        'GTB Global Business Plan Data' => DMT_NBC_BusinessPlanDataRenderer.class,
        'GTB Global Deal' => DMT_GTB_Global_DealRenderer.class,
        'GTB Global Economics' => DMT_GTB_Global_EconomicsRenderer.class,
        'GTB Global Assessment' => DMT_GTB_Global_AssessmentRenderer.class,
        'GTB Global Sustainability Indicators' => DMT_GTB_Global_SustainabilityIndRenderer.class,
        'GTB Global Sustainability Labels' => DMT_GTB_Global_SustainLabelsRenderer.class,
        'GTB Global Client Information' => DMT_GTB_Global_ClientTierRenderer.class,
        'GTB Global XSell Geographies' => DMT_NBC_XSellGeographiesRenderer.class,
        'GTB Global Approval Process' => DMT_NBC_ApprovalProcessRenderer.class,
        'GTB Global Validation Process' => DMT_NBC_ValidationProcessRenderer.class
        // Add other components here
    };

    public static DMT_ViewRenderer getRenderer(String componentType) {
        Type rendererType = rendererMap.get(componentType);
        if (rendererType == null) throw new IllegalArgumentException('No renderer found for component: ' + componentType);
        return (DMT_ViewRenderer) rendererType.newInstance();
    }

    public static Boolean hasRenderer(String componentType) {
        return rendererMap.containsKey(componentType);
    }

    // CIBGLOBALD-5255 - Data the active renderers of these components need beyond loadRelatedData (DMT_DataRequirementRenderer),
    // loaded once by DMT_ViewController.loadDataForComponents before rendering. A name with no renderer (Page Break, Text,
    // a component whose renderer is not built yet) needs none, like generateHtmlForComponent's own hasRenderer check.
    public static Set<String> getDataRequirements(Set<String> componentTypes, DMT_ViewController.LineDataWrapper data) {
        Set<String> requirements = new Set<String>();
        for (String componentType : componentTypes) {
            Type rendererType = rendererMap.get(componentType);
            if (rendererType == null) {
                continue;
            }
            DMT_ViewRenderer renderer = (DMT_ViewRenderer) rendererType.newInstance();
            if (renderer instanceof DMT_DataRequirementRenderer) {
                // CIBGLOBALD-5255 - a renderer that fails while declaring its data adds nothing and the other components still
                // load: its own renderHtml then shows the error in its section only, as before the data was loaded up front.
                // Logged here; DMT_ViewController.loadComponentsForView flushes the log at the end of the view.
                try {
                    Set<String> declared = ((DMT_DataRequirementRenderer) renderer).getDataRequirements(data);
                    if (declared != null) {
                        requirements.addAll(declared);
                    }
                } catch (Exception e) {
                    DMT_AsyncOrchestrator.enqueue(new DMT_LogExceptionPayload(componentType + ': ' + e.getMessage(), e.getStackTraceString(), e.getLineNumber(), e.getTypeName(), 'DMT_RendererFactory', 'getDataRequirements', 'DMT', ''));
                }
            }
        }
        return requirements;
    }

    // CIBGLOBALD-4117: Takes the full Line/Opportunity record (not just its RecordTypeId) so a
    // renderer can branch on any of its own fields if it needs to - see DMT_FieldTrackableRenderer.
    public static List<String> getTrackedFields(String componentType, SObject record) {
        Type rendererType = rendererMap.get(componentType);
        if (rendererType == null) {
            return new List<String>();
        }
        DMT_ViewRenderer renderer = (DMT_ViewRenderer) rendererType.newInstance();
        if (renderer instanceof DMT_FieldTrackableRenderer) {
            return ((DMT_FieldTrackableRenderer) renderer).getTrackedFields(record);
        }
        return new List<String>();
    }

    public static List<String> getTrackedFields(List<String> componentTypes, SObject record) {
        Set<String> fields = new Set<String>();
        for (String componentType : componentTypes) {
            fields.addAll(getTrackedFields(componentType, record));
        }
        return new List<String>(fields);
    }

    // CIBGLOBALD-4117: Tracked fields grouped by SObject, for a renderer whose fields span more than one object.
    // Empty for a single-object renderer - use getTrackedFields() for those.
    public static Map<String, List<String>> getTrackedFieldsByObject(String componentType, SObject record) {
        Type rendererType = rendererMap.get(componentType);
        if (rendererType == null) {
            return new Map<String, List<String>>();
        }
        DMT_ViewRenderer renderer = (DMT_ViewRenderer) rendererType.newInstance();
        if (renderer instanceof DMT_MultiObjectFieldTrackableRenderer) {
            return ((DMT_MultiObjectFieldTrackableRenderer) renderer).getTrackedFieldsByObject(record);
        }
        return new Map<String, List<String>>();
    }

    // CIBGLOBALD-4117: Child-record sections this component reads for the given record, as declared by the
    // renderer. Empty when it reads none, or when that record's renderer isn't tracked.
    public static List<DMT_ApprovalChangeStep_Helper.ChildSection> getChildSections(String componentType, SObject record) {
        Type rendererType = rendererMap.get(componentType);
        if (rendererType == null) {
            return new List<DMT_ApprovalChangeStep_Helper.ChildSection>();
        }
        DMT_ViewRenderer renderer = (DMT_ViewRenderer) rendererType.newInstance();
        if (renderer instanceof DMT_MultiObjectFieldTrackableRenderer) {
            return ((DMT_MultiObjectFieldTrackableRenderer) renderer).getChildSections(record);
        }
        return new List<DMT_ApprovalChangeStep_Helper.ChildSection>();
    }

    @TestVisible
    private static List<String> trackedComponentNamesCache;

    // CIBGLOBALD-4117 - component names whose delegator both knows how to report tracked data
    // (DMT_FieldTrackableRenderer/DMT_MultiObjectFieldTrackableRenderer) and has tracking switched
    // on (DMT_TrackedComponent.isComponentTracked()).
    public static List<String> getTrackedComponentNames() {
        if (trackedComponentNamesCache == null) {
            List<String> names = new List<String>();
            for (String componentName : rendererMap.keySet()) {
                DMT_ViewRenderer renderer = (DMT_ViewRenderer) rendererMap.get(componentName).newInstance();
                Boolean knowsHowToTrack = renderer instanceof DMT_FieldTrackableRenderer
                    || renderer instanceof DMT_MultiObjectFieldTrackableRenderer
                    || renderer instanceof DMT_CalloutTrackableRenderer;
                Boolean isSwitchedOn = renderer instanceof DMT_TrackedComponent && ((DMT_TrackedComponent) renderer).isComponentTracked();
                if (knowsHowToTrack && isSwitchedOn) {
                    names.add(componentName);
                }
            }
            trackedComponentNamesCache = names;
        }
        return trackedComponentNamesCache;
    }

    // CIBGLOBALD-4117 - the component's DMT_CalloutTrackableRenderer, or null when it has no
    // callout-tracked data
    public static DMT_CalloutTrackableRenderer getCalloutTrackableRenderer(String componentType) {
        Type rendererType = rendererMap.get(componentType);
        if (rendererType == null) {
            return null;
        }
        DMT_ViewRenderer renderer = (DMT_ViewRenderer) rendererType.newInstance();
        return (renderer instanceof DMT_CalloutTrackableRenderer) ? (DMT_CalloutTrackableRenderer) renderer : null;
    }

    public static Boolean isCalloutTrackable(String componentType) {
        return getCalloutTrackableRenderer(componentType) != null;
    }
}