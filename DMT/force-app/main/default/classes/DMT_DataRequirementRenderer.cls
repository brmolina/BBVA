/**
 * CIBGLOBALD-5255 - A renderer that needs data beyond what DMT_ViewController.loadRelatedData builds declares it here,
 * so DMT_ViewController.loadDataForComponents loads it once, before rendering, and renderHtml only reads the wrapper
 * (renderers never query). Keys are the DMT_ViewController.DATA_* constants.
 * A delegating renderer (DMT_NBC_ClientRenderer, DMT_GTB_Global_ClientRenderer, DMT_GTB_Local_ClientRenderer,
 * DMT_ProductsRenderer) returns the requirements of the renderer its resolveRenderer picks for this data, never a union
 * of all its targets.
 * Asked by DMT_RendererFactory.getDataRequirements.
 */
public interface DMT_DataRequirementRenderer {
    Set<String> getDataRequirements(DMT_ViewController.LineDataWrapper data);
}
