/**
 * @description CIBGLOBALD-4872 - Queueable chain of a bulk Request run (DMT_BulkRequestService). Each execution
 *              processes one chunk (DMT_BulkRequestService.CHUNK_SIZE records, or one record while retrying a chunk
 *              whose failure named no record) and enqueues the next one, so chunks never run in parallel. After
 *              the last chunk the same chain checks the run's completion until it is finished, so a run always
 *              ends even when nothing else touches it: the first check after WATCHDOG_FIRST_DELAY_MINUTES, each
 *              later one a minute later than the previous, up to WATCHDOG_MAX_DELAY_MINUTES (watchdogDelayMinutes).
 *              The next job is enqueued BEFORE DMT_AsyncOrchestrator.resumeFlush: with the Queueable slot used,
 *              the flush dispatches through Database.executeBatch instead of competing for it.
 */
public without sharing class DMT_BulkRequestChunkJob implements Queueable {

    private final String runId;
    private final List<Id> pendingIds;
    // Records still to be processed one by one (chunk retried after a failure that named no record)
    private final Integer singleRecordsLeft;
    private final Boolean watchdog;
    // Number of this completion check (1 = the first one): sets the delay of the next check
    private Integer watchdogCheck = 1;

    public DMT_BulkRequestChunkJob(String runId, List<Id> pendingIds) {
        this(runId, pendingIds, 0, false);
    }

    @TestVisible
    private DMT_BulkRequestChunkJob(String runId, List<Id> pendingIds, Integer singleRecordsLeft, Boolean watchdog) {
        this.runId = runId;
        this.pendingIds = pendingIds == null ? new List<Id>() : pendingIds;
        this.singleRecordsLeft = singleRecordsLeft == null ? 0 : singleRecordsLeft;
        this.watchdog = watchdog == true;
    }

    public void execute(QueueableContext context) {
        if (watchdog || pendingIds.isEmpty()) {
            Boolean finished = DMT_BulkRequestService.checkCompletion(runId);
            if (!finished) {
                enqueueWatchdog(runId, watchdogCheck + 1);
            }
            DMT_AsyncOrchestrator.flush();
            return;
        }

        Integer size = singleRecordsLeft > 0 ? 1 : DMT_BulkRequestService.CHUNK_SIZE;
        List<Id> current = new List<Id>();
        List<Id> rest = new List<Id>();
        for (Integer i = 0; i < pendingIds.size(); i++) {
            if (i < size) {
                current.add(pendingIds[i]);
            } else {
                rest.add(pendingIds[i]);
            }
        }

        Savepoint beforeChunk = Database.setSavepoint();
        Integer bufferStart = DMT_AsyncOrchestrator.payloadBuffer.size();
        DMT_AsyncOrchestrator.deferFlush();
        Boolean flushFailed = false;
        try {
            Boolean retryOneByOne = DMT_BulkRequestService.processChunk(runId, current);
            if (retryOneByOne) {
                // Same records again, one per execution
                enqueue(new DMT_BulkRequestChunkJob(runId, pendingIds, current.size(), false), 0);
            } else if (!rest.isEmpty()) {
                enqueue(new DMT_BulkRequestChunkJob(runId, rest, Math.max(singleRecordsLeft - 1, 0), false), 0);
            } else {
                enqueueWatchdog(runId, 1);
            }
        } finally {
            try {
                DMT_AsyncOrchestrator.resumeFlush();
            } catch (Exception e) {
                flushFailed = true;
                Database.rollback(beforeChunk);
                DMT_BulkRequestService.trimBuffer(bufferStart);
                DMT_BulkRequestService.failChunk(runId, current, e);
            }
        }
        if (flushFailed) {
            DMT_AsyncOrchestrator.flush();
        }
    }

    /**
     * @description CIBGLOBALD-4872 - Enqueues completion check number 'check' of the run, delayed by
     *              watchdogDelayMinutes(check).
     */
    private static void enqueueWatchdog(String runId, Integer check) {
        DMT_BulkRequestChunkJob job = new DMT_BulkRequestChunkJob(runId, new List<Id>(), 0, true);
        job.watchdogCheck = check;
        enqueue(job, watchdogDelayMinutes(check));
    }

    /**
     * @description CIBGLOBALD-4872 - Delay of completion check number 'check': WATCHDOG_FIRST_DELAY_MINUTES for the
     *              first one, one minute more for each later one (2, 3, 4...), never more than
     *              WATCHDOG_MAX_DELAY_MINUTES (DMT_BulkRequestService).
     */
    @TestVisible
    private static Integer watchdogDelayMinutes(Integer check) {
        return Math.min(DMT_BulkRequestService.WATCHDOG_FIRST_DELAY_MINUTES + check - 1,
            DMT_BulkRequestService.WATCHDOG_MAX_DELAY_MINUTES);
    }

    /**
     * @description CIBGLOBALD-4872 - Next link of the chain. Not chained in tests (a test cannot chain Queueables);
     *              tests run each link directly.
     */
    private static void enqueue(DMT_BulkRequestChunkJob job, Integer delayMinutes) {
        if (Test.isRunningTest()) {
            return;
        }
        if (delayMinutes > 0) {
            System.enqueueJob(job, delayMinutes);
        } else {
            System.enqueueJob(job);
        }
    }
}
