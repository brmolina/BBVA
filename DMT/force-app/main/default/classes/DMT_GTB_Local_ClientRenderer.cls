public without sharing class DMT_GTB_Local_ClientRenderer implements DMT_ViewRenderer, DMT_FieldTrackableRenderer, DMT_MultiObjectFieldTrackableRenderer, DMT_CalloutTrackableRenderer, DMT_TrackedComponent, DMT_DataRequirementRenderer { // CIBGLOBALD-5255
    private static final String GTB_PRODUCT_AREA = 'GTB';
    private static Id dmtOpportunityId;
    private static Map<String, DMT_ViewRenderer> renderersByKey = new Map<String, DMT_ViewRenderer>();

    static {
        Map<String, Schema.RecordTypeInfo> rtInfos_Opportunity = Schema.SObjectType.Opportunity.getRecordTypeInfosByDeveloperName();
        dmtOpportunityId = rtInfos_Opportunity.get('DMT_Opportunity').getRecordTypeId();

        renderersByKey.put(GTB_PRODUCT_AREA, new DMT_NBC_OppClientRenderer_GTB_Local());
    }

    /**
     * CIBGLOBALD-5255 - Requirements of the renderer resolveRenderer picks for this data (same routing as renderHtml),
     * never a union of the targets; none when no target applies.
     */
    public Set<String> getDataRequirements(DMT_ViewController.LineDataWrapper data) {
        if (data == null) {
            return new Set<String>();
        }
        DMT_ViewRenderer renderer = resolveRenderer(data.recordTypeId, data.opportunity);
        return renderer instanceof DMT_DataRequirementRenderer
            ? ((DMT_DataRequirementRenderer) renderer).getDataRequirements(data)
            : new Set<String>();
    }

    public String renderHtml(DMT_ViewController.LineDataWrapper data) {
        if (data == null) {
            return '<div>Error: Data not provided</div>';
        }
        try {
            DMT_ViewRenderer renderer = resolveRenderer(data.recordTypeId, data.opportunity);
            if (renderer == null) {
                return '<div style="background-color:#fff3cd; color:#856404; border:1px solid #ffeeba; border-left:4px solid #ffc107; border-radius:4px; padding:6px 10px; font-family:Arial, sans-serif; font-size:9px; line-height:1.2;">'
                    + '&#9888; This section is only available for opportunities with Product Area GTB. Current Product Area: ' + data.opportunity.DMT_Product_Area__c + '.</div>';
            }
            return renderer.renderHtml(data);
        } catch (Exception e){
            System.debug(e.getMessage());
            return '<div>Error: ' + e.getMessage() + '</div>';
        }
    }

    public Boolean isComponentTracked() {
        return true;
    }

    // Factory -> Delegator -> Renderer: this class only renders GTB Local, so it
    // resolves the GTB renderer only for Opportunity records with Product Area GTB, and nothing otherwise.
    private DMT_ViewRenderer resolveRenderer(String recordTypeId, SObject record) {
        Boolean isGtb = recordTypeId == String.valueOf(dmtOpportunityId)
            && record != null
            && (String) record.get('DMT_Product_Area__c') == GTB_PRODUCT_AREA;
        return isGtb ? renderersByKey.get(GTB_PRODUCT_AREA) : null;
    }

    public List<String> getTrackedFields(SObject record) {
        DMT_ViewRenderer renderer = resolveRenderer(String.valueOf(record.get('RecordTypeId')), record);
        return renderer instanceof DMT_FieldTrackableRenderer
            ? ((DMT_FieldTrackableRenderer) renderer).getTrackedFields(record)
            : new List<String>();
    }

    public Map<String, List<String>> getTrackedFieldsByObject(SObject record) {
        DMT_ViewRenderer renderer = resolveRenderer(String.valueOf(record.get('RecordTypeId')), record);
        return renderer instanceof DMT_MultiObjectFieldTrackableRenderer
            ? ((DMT_MultiObjectFieldTrackableRenderer) renderer).getTrackedFieldsByObject(record)
            : new Map<String, List<String>>();
    }

    public List<DMT_ApprovalChangeStep_Helper.ChildSection> getChildSections(SObject record) {
        DMT_ViewRenderer renderer = resolveRenderer(String.valueOf(record.get('RecordTypeId')), record);
        return renderer instanceof DMT_MultiObjectFieldTrackableRenderer
            ? ((DMT_MultiObjectFieldTrackableRenderer) renderer).getChildSections(record)
            : new List<DMT_ApprovalChangeStep_Helper.ChildSection>();
    }

    public String getCalloutCacheKey(SObject record) {
        DMT_ViewRenderer renderer = resolveRenderer(String.valueOf(record.get('RecordTypeId')), record);
        return renderer instanceof DMT_CalloutTrackableRenderer
            ? ((DMT_CalloutTrackableRenderer) renderer).getCalloutCacheKey(record)
            : record.Id;
    }

    public Map<String, Object> fetchLiveTrackedValues(SObject record) {
        DMT_ViewRenderer renderer = resolveRenderer(String.valueOf(record.get('RecordTypeId')), record);
        return renderer instanceof DMT_CalloutTrackableRenderer
            ? ((DMT_CalloutTrackableRenderer) renderer).fetchLiveTrackedValues(record)
            : new Map<String, Object>();
    }
}