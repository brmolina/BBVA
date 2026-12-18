/**
 * @description CIBGLOBALD-4872 - Marks an async payload whose handler makes a callout (iaso integration services,
 *              view renders that call HPG, PDF rendering). DMT_AsyncQueueJob dispatches at most one of them per
 *              transaction, before any other payload, so its callout never follows DML of the same transaction
 *              ("You have uncommitted work pending"); the others go back to DMT_AsyncOrchestrator, each to its own
 *              transaction.
 */
public interface DMT_AsyncCalloutPayload extends DMT_AsyncPayload {
}
