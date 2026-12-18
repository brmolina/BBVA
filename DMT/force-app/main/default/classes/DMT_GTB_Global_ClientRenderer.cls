public without sharing  class DMT_GTB_Global_ClientRenderer implements DMT_ViewRenderer, DMT_FieldTrackableRenderer, DMT_MultiObjectFieldTrackableRenderer, DMT_CalloutTrackableRenderer, DMT_TrackedComponent, DMT_DataRequirementRenderer { // CIBGLOBALD-5255
    private static final String GTB_PRODUCT_AREA = 'GTB';
    private static Id dmtOpportunityId;
    private static Map<String, DMT_ViewRenderer> renderersByKey = new Map<String, DMT_ViewRenderer>();

    static {
        Map<String, Schema.RecordTypeInfo> rtInfos_Opportunity = Schema.SObjectType.Opportunity.getRecordTypeInfosByDeveloperName();
        dmtOpportunityId = rtInfos_Opportunity.get('DMT_Opportunity').getRecordTypeId();

        renderersByKey.put(GTB_PRODUCT_AREA, new DMT_NBC_OppClientRenderer_GTB());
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
                throw new IllegalArgumentException('No Opportunity Client NBC renderer for record type Id: ' + data.recordTypeId);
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

    // Factory -> Delegator -> Renderer: this class only renders GTB, so it resolves the GTB
    // renderer for Opportunity records and nothing for any other record type.
    private DMT_ViewRenderer resolveRenderer(String recordTypeId, SObject record) {
        DMT_ViewRenderer renderer = recordTypeId == String.valueOf(dmtOpportunityId)
            ? renderersByKey.get(GTB_PRODUCT_AREA)
            : null;
        System.debug('resolveRenderer: recordTypeId=' + recordTypeId + ', renderersByKey=' + renderersByKey.keySet());
        return renderer;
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