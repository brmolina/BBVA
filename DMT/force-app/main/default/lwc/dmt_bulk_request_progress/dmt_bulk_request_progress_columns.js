// CIBGLOBALD-4872 - Columns of the bulk Request progress table (dmt_bulk_request_progress); the data comes from
// DMT_BulkRequestController.getRequestStatus (one entry per line of the run).
import COL_LINE from "@salesforce/label/c.dmt_cl_BulkRequest_ColLine";
import COL_LINE_ID from "@salesforce/label/c.dmt_cl_BulkRequest_ColLineId";
import COL_RESULT from "@salesforce/label/c.dmt_cl_BulkRequest_ColResult";
import COL_STEP from "@salesforce/label/c.dmt_cl_BulkRequest_ColStep";
import COL_DETAIL from "@salesforce/label/c.dmt_cl_BulkRequest_ColDetail";

export const BULK_REQUEST_COLUMNS = [
    { label: COL_LINE, fieldName: "recordUrl", type: "url", typeAttributes: { label: { fieldName: "name" }, target: "_blank" } },
    { label: COL_LINE_ID, fieldName: "lineCode", type: "text" },
    { label: COL_RESULT, fieldName: "status", type: "text", initialWidth: 110 },
    { label: COL_STEP, fieldName: "step", type: "text", initialWidth: 110 },
    { label: COL_DETAIL, fieldName: "message", type: "text", wrapText: true }
];
