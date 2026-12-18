// CIBGLOBALD-4872 - Progress of a bulk Request run (DMT_BulkRequestService): opened by dmtLinesManagementContent after
// the Request action, and after Save and Request in dmt_modify_modal (Modify / Renew and Modify). Reads the run every
// POLL_MS (DMT_BulkRequestController.getRequestStatus) until every line is finished. While the run is going the header
// close button is disabled; Close asks first in a warning modal (LightningConfirm, Cancel / OK), because after closing
// the progress cannot be followed on screen (the run goes on and the report email arrives at the end).
import { api } from "lwc";
import LightningModal from "lightning/modal";
import LightningConfirm from "lightning/confirm";
import getRequestStatus from "@salesforce/apex/DMT_BulkRequestController.getRequestStatus";
import { BULK_REQUEST_COLUMNS } from "./dmt_bulk_request_progress_columns";
import TITLE from "@salesforce/label/c.dmt_cl_BulkRequest_Title";
import RUNNING from "@salesforce/label/c.dmt_cl_BulkRequest_Running";
import FINISHED from "@salesforce/label/c.dmt_cl_BulkRequest_Finished";
import PROGRESS from "@salesforce/label/c.dmt_cl_BulkRequest_Progress";
import ERROR from "@salesforce/label/c.dmt_cl_BulkRequest_Error";
import CLOSE from "@salesforce/label/c.dmt_cl_BulkRequest_Close";
import LEAVE_WARNING from "@salesforce/label/c.dmt_cl_BulkRequest_LeaveWarning";
import LEAVE_QUESTION from "@salesforce/label/c.dmt_cl_BulkRequest_LeaveQuestion";

const POLL_MS = 5000;
// Consecutive failed reads before the modal stops reading and says so
const POLL_MAX_FAILURES = 5;
const STATUS_PENDING = "Pending";
// A pending line already sent to Approval counts as half done: the bar moves from the first status change on
const STEP_APPROVAL = "Approval";

function format(label, ...values) {
    return values.reduce((text, value, index) => text.replace(`{${index}}`, value), label);
}

export default class Dmt_bulk_request_progress extends LightningModal {
    @api runId;

    labels = { TITLE, CLOSE };
    columns = BULK_REQUEST_COLUMNS;
    status;
    readFailed = false;
    _timer;
    _failures = 0;
    _openedSent = false;

    connectedCallback() {
        this.disableClose = true;
        this.readStatus();
    }

    // Tells the opener the modal is on screen (event "opened", handler onopened in LightningModal.open): dmt_modify_modal
    // closes only then, so its closing happens behind this modal
    renderedCallback() {
        if (!this._openedSent) {
            this._openedSent = true;
            // eslint-disable-next-line @lwc/lwc/no-async-operation
            requestAnimationFrame(() => this.dispatchEvent(new CustomEvent("opened")));
        }
    }

    disconnectedCallback() {
        clearTimeout(this._timer);
    }

    async readStatus() {
        try {
            this.status = await getRequestStatus({ runId: this.runId });
            this._failures = 0;
        } catch (error) {
            this._failures += 1;
            if (this._failures >= POLL_MAX_FAILURES) {
                this.readFailed = true;
                this.disableClose = false;
                return;
            }
        }
        if (this.isFinished) {
            this.disableClose = false;
            return;
        }
        this._timer = setTimeout(() => this.readStatus(), POLL_MS);
    }

    get isFinished() {
        return this.status?.finished === true;
    }

    get isWaitingFirstRead() {
        return !this.status && !this.readFailed;
    }

    get processed() {
        return (this.status?.done || 0) + (this.status?.failed || 0);
    }

    get progressValue() {
        const total = this.status?.total || 0;
        if (!total) {
            return 0;
        }
        const halfDone = (this.status.items || []).filter(
            (item) => item.status === STATUS_PENDING && item.step === STEP_APPROVAL
        ).length;
        return Math.round(((this.processed + halfDone / 2) * 100) / total);
    }

    get progressText() {
        return format(PROGRESS, this.processed, this.status?.total || 0);
    }

    get summary() {
        if (this.readFailed) {
            return ERROR;
        }
        if (this.isFinished) {
            return format(FINISHED, this.status.done, this.status.failed);
        }
        return RUNNING;
    }

    get rows() {
        // Line name opens the record page in a new tab (Line column of dmt_bulk_request_progress_columns)
        return (this.status?.items || []).map((item) => ({
            ...item,
            key: item.recordId,
            recordUrl: `/lightning/r/${item.recordId}/view`
        }));
    }

    get hasRows() {
        return this.rows.length > 0;
    }

    async handleClose() {
        if (!this.isFinished && !this.readFailed) {
            const confirmed = await LightningConfirm.open({
                label: LEAVE_QUESTION,
                message: LEAVE_WARNING,
                theme: "warning"
            });
            if (!confirmed) {
                return;
            }
        }
        this.closeModal();
    }

    closeModal() {
        clearTimeout(this._timer);
        this.disableClose = false;
        this.close(this.isFinished ? "finished" : "running");
    }
}
