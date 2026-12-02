# ETL runbook

How to run the pipeline, check what it did, and recover when something goes wrong.

## Running it

```sql
EXEC etl.usp_RunPipeline;                               -- incremental (default)
EXEC etl.usp_RunPipeline @LoadType = 'Full';            -- reload everything from the source
EXEC etl.usp_RunPipeline @Notes = N'Manual run after month-end close';
```

| Parameter | Default | Notes |
|---|---|---|
| `@LoadType` | `'Incremental'` | An incremental run is promoted to Full if no batch has ever succeeded. |
| `@InjectDataQualityIssues` | `0` | Full loads only. Adds the controlled bad rows used by the data-quality tests. |
| `@FailAtStep` | `NULL` | Testing only: raises an error at the named step, e.g. `'DW:FactSales'`. |
| `@ShowSummary` | `1` | Returns the batch and per-layer summary at the end. |
| `@BatchID` | output | The new batch's id. |

A run goes: extract all 25 tables to staging → (optional injection) → load ODS → load dimensions → load facts → commit watermarks. Each step commits on its own; watermarks and the batch status are committed together at the end.

There is no schedule by default. `06_ETL_Pipelines/08_Optional_SQL_Agent_Job.sql` creates a nightly job (02:30, one retry) if SQL Agent is running. It was tested on the Linux VM: the script can be run twice, and a manual start ran a successful batch. The schedule and the retry were not exercised, and the job was not installed on the Windows laptop, where SQL Agent is stopped. To test the concurrency guard by hand, use `11_Testing_and_Validation/05_Concurrency_Test.sql`.

## Checking a run

```sql
-- Last few batches
SELECT TOP (10) BatchID, LoadType, Status, StartedAt, EndedAt, Notes, ErrorMessage
FROM etl.BatchRun ORDER BY BatchID DESC;

-- Every step of the latest batch with row counts
SELECT Layer, StepName, TargetTable, Status, RowsRead, RowsInserted, RowsUpdated,
       RowsDeleted, RowsRejected, RowsDuplicate, DurationMs, Message
FROM etl.vw_BatchSteps
WHERE BatchID = (SELECT MAX(BatchID) FROM etl.BatchRun)
ORDER BY StepRunID;

-- What each table extracted
SELECT * FROM etl.BatchExtract WHERE BatchID = (SELECT MAX(BatchID) FROM etl.BatchRun);

-- Current watermarks
SELECT * FROM etl.Watermark ORDER BY SourceTableName;

-- Rows rejected or removed as duplicates in a batch
SELECT TableName, RejectReason, COUNT(*) AS Rows
FROM dq.RejectedRecord WHERE BatchID = 1 GROUP BY TableName, RejectReason ORDER BY Rows DESC;

SELECT TableName, COUNT(*) AS Rows FROM dq.DuplicateRecord WHERE BatchID = 1 GROUP BY TableName;
```

What a healthy incremental run looks like: Status `Succeeded`, a few hundred rows extracted (more than the real number of changes, because of the 5-minute overlap), ODS inserts/updates roughly equal to the real changes, and fact rows changed only where something happened. A rerun with no source changes should show zero inserts, updates and deletes in the ODS and the warehouse (this is the first pipeline test).

## When a run fails

The batch is marked `Failed`, the error is in `etl.BatchRun.ErrorMessage` and `etl.ErrorLog`, and the watermarks don't move.

```sql
SELECT TOP (5) e.BatchID, e.ProcedureName, e.ErrorNumber, e.ErrorLine, e.ErrorMessage, s.StepName, s.TargetTable
FROM etl.ErrorLog e LEFT JOIN etl.StepRun s ON s.StepRunID = e.StepRunID
ORDER BY e.ErrorLogID DESC;
```

**To recover, fix the cause and run the pipeline again.** Nothing needs to be rolled back by hand:

- The extract window is the same as the failed batch's (the watermark didn't move), so nothing is skipped.
- Steps that finished in the failed batch are re-applied; the hash-compare `MERGE` makes that a no-op for rows that didn't change.
- Fact loads pick up every ODS row changed since the last *successful* batch, which includes rows the failed batch wrote to the ODS.

This exact sequence is covered by the pipeline tests (failure injected at `DW:FactSales`, then a clean rerun).

## Common problems

| Symptom | Likely cause | What to do |
|---|---|---|
| `Msg 50200 Another pipeline run is in progress.` | Another session holds the pipeline lock. | Wait for it. `SELECT * FROM etl.BatchRun WHERE Status = 'Running'` shows the batch. If that session is gone, the next run marks the batch `Abandoned` automatically. |
| Batch stuck in `Running` | The session was killed or the server restarted mid-run. | Nothing; the next run marks it `Abandoned` and carries on. |
| `Msg 50202` | `@InjectDataQualityIssues = 1` with an incremental load. | Injection is for full loads only. |
| A row is missing from the ODS | It was rejected. | Look it up in `dq.RejectedRecord` by `TableName` and `BusinessKey`; `RawRecord` has the staged row as JSON and `RejectReason` says which rule it failed. Fix it in the source and it will come through on the next run (its `ModifiedDate` changes). |
| Orphan rejects (e.g. a payment whose sale is missing) | The parent row was itself rejected, or arrives later. | Fix the parent; the child is re-extracted when it is next modified. For a one-off, a full load reprocesses everything. |
| Fact row has key `-1` | The dimension member didn't exist for that date, or the date is in the future (e.g. a scheduled closing). | Expected for future dates. Otherwise check the dimension load step for that batch. |
| SCD2 dimension has a new version you didn't expect | A Type 2 attribute changed in the source. | `SELECT * FROM dw.DimCustomer WHERE CustomerID = ... ORDER BY EffectiveFrom` shows the history. Type 2 columns are listed in `07_Data_Warehouse/01_DW_Dimension_Tables.sql`. |
| Power BI numbers differ from SQL | Usually a date-role difference: revenue is by closing date, orders by contract date, cancellations by cancellation date. Or the report wasn't refreshed after a load. | Refresh, then run `11_Testing_and_Validation/03_Dashboard_KPI_Checks.sql`, which recomputes every KPI card with the same rules. `rpt.vw_MonthlyDivisionKPIs` uses the same rules too. |

## Changing things

- **New column in a source table:** add it to the `src` table, the matching `stg` (as `nvarchar`) and `ods` tables, and the cleansing view if the table has one. The extract and ODS procedures read the column list from the catalog, so they need no change. Add it to the dimension/fact load and the `rpt` view if it should reach the warehouse.
- **New validation rule:** insert a row into `dq.ValidationRule` with a predicate that identifies a *bad* row. It applies from the next run.
- **New Type 2 attribute:** add it to the Type 2 column list (and hash) in the dimension's load procedure in `06_ETL_Pipelines/04_DW_Dimension_Loads.sql`, then run a full load.
- **Turning off a table:** `UPDATE etl.SourceTable SET IsActive = 0 WHERE SourceTableName = '...'`.
