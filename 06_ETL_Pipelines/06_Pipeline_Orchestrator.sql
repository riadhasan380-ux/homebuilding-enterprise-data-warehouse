/* =============================================================================
   Script  : 06_ETL_Pipelines/06_Pipeline_Orchestrator.sql
   Purpose : One entry point for the whole pipeline:

               extract (src -> stg) -> optional data-quality injection
               -> ODS -> DW dimensions -> DW facts -> commit watermarks

   Usage   : EXEC etl.usp_RunPipeline @LoadType = 'Full';
             EXEC etl.usp_RunPipeline @LoadType = 'Incremental';
             EXEC etl.usp_RunPipeline @LoadType = 'Full', @InjectDataQualityIssues = 1;
             EXEC etl.usp_RunPipeline @FailAtStep = 'DW:FactSales';   -- failure test

   Restart behaviour
     * Watermarks move only after every step succeeded. A failed batch leaves
       them where they were, so the next run re-extracts the same window.
     * Each step commits on its own. Steps that already finished in a failed
       batch are simply re-applied by the next run; the MERGE logic makes that
       a no-op for rows that didn't change.
     * Fact loads look at ODS rows changed since the last *successful* batch,
       which covers rows written by any failed batch in between.
     * An application lock allows one run at a time. A batch still marked
       Running when the lock is obtained must belong to a session that died,
       so it is marked Abandoned.

   Scheduling: no SQL Agent job is created by this project. A job script is in
   06_ETL_Pipelines/08_Optional_SQL_Agent_Job.sql for anyone who wants one.
   ============================================================================= */
USE Homebuilding_Analytics;
GO
SET NOCOUNT ON;
GO

CREATE OR ALTER PROCEDURE etl.usp_RunPipeline
    @LoadType                varchar(12)   = 'Incremental',
    @InjectDataQualityIssues bit           = 0,       -- full loads only: adds known bad rows to staging
    @FailAtStep              varchar(100)  = NULL,    -- testing: 'ODS:<Table>', 'DW:DimDivision', 'DW:DimCustomer', 'DW:FactSales'
    @Notes                   nvarchar(400) = NULL,
    @ShowSummary             bit           = 1,
    @BatchID                 int           = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;

    IF @LoadType NOT IN ('Full', 'Incremental')
        THROW 50201, '@LoadType must be Full or Incremental.', 1;
    IF @InjectDataQualityIssues = 1 AND @LoadType <> 'Full'
        THROW 50202, 'Data-quality injection is written for a full extract; use it with @LoadType = ''Full''.', 1;

    DECLARE @LockResult int;
    EXEC @LockResult = sys.sp_getapplock @Resource = N'Homebuilding_Analytics_Pipeline', @LockMode = N'Exclusive',
                                         @LockOwner = N'Session', @LockTimeout = 0;
    IF @LockResult < 0
        THROW 50200, 'Another pipeline run is in progress.', 1;

    DECLARE @SinceBatchID int, @StepRunID int, @Table sysname, @WatermarksMoved int;

    BEGIN TRY
        UPDATE etl.BatchRun
        SET Status = 'Abandoned', EndedAt = SYSDATETIME(),
            ErrorMessage = N'Still Running when a later run started; the session that owned it had ended.'
        WHERE Status = 'Running';

        -- Last batch that completed end to end. Without one there is nothing to be
        -- incremental against, so the run becomes a full load.
        SELECT @SinceBatchID = ISNULL(MAX(BatchID), 0) FROM etl.BatchRun WHERE Status = 'Succeeded';
        IF @SinceBatchID = 0 AND @LoadType = 'Incremental'
        BEGIN
            SET @LoadType = 'Full';
            SET @Notes = CONCAT(@Notes, CASE WHEN @Notes IS NULL THEN N'' ELSE N' | ' END,
                                N'No successful batch yet; ran as Full.');
        END;
        IF @LoadType = 'Full' SET @SinceBatchID = 0;

        INSERT etl.BatchRun (LoadType, Status, Notes) VALUES (@LoadType, 'Running', @Notes);
        SET @BatchID = SCOPE_IDENTITY();

        -- 1. Extract, in dependency order
        DECLARE tables CURSOR LOCAL FAST_FORWARD FOR
            SELECT SourceTableName FROM etl.SourceTable WHERE IsActive = 1 ORDER BY LoadOrder;
        OPEN tables;
        FETCH NEXT FROM tables INTO @Table;
        WHILE @@FETCH_STATUS = 0
        BEGIN
            EXEC etl.usp_ExtractTable @BatchID, @Table, @LoadType;
            FETCH NEXT FROM tables INTO @Table;
        END;
        CLOSE tables; DEALLOCATE tables;

        -- 2. Optional: seed staging with known data-quality problems
        IF @InjectDataQualityIssues = 1
            EXEC dq.usp_InjectStagingIssues @BatchID;

        -- 3. Cleanse, validate and merge into the ODS
        EXEC etl.usp_LoadODS @BatchID, @FailAtStep;

        -- 4-5. Warehouse
        EXEC etl.usp_LoadDW_Dimensions @BatchID, @FailAtStep;
        EXEC etl.usp_LoadDW_Facts      @BatchID, @SinceBatchID, @FailAtStep;

        -- 6. Commit watermarks and close the batch together
        EXEC etl.usp_StartStep @BatchID, 'Commit watermarks', 'Control', 'etl.Watermark', @StepRunID OUTPUT;
        BEGIN TRAN;
            UPDATE w
            SET LastWatermark = CASE WHEN @LoadType = 'Full' THEN be.HighWatermark
                                     ELSE GREATEST(w.LastWatermark, be.HighWatermark) END,   -- never move backwards
                LastBatchID   = @BatchID,
                UpdatedAt     = SYSDATETIME()
            FROM etl.Watermark w
            JOIN etl.BatchExtract be ON be.SourceTableName = w.SourceTableName AND be.BatchID = @BatchID;
            SET @WatermarksMoved = @@ROWCOUNT;

            UPDATE etl.BatchRun SET Status = 'Succeeded', EndedAt = SYSDATETIME() WHERE BatchID = @BatchID;
        COMMIT;
        EXEC etl.usp_EndStep @StepRunID, 'Succeeded', @RowsUpdated = @WatermarksMoved;

        EXEC sys.sp_releaseapplock @Resource = N'Homebuilding_Analytics_Pipeline', @LockOwner = N'Session';
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        IF CURSOR_STATUS('local', 'tables') >= 0  CLOSE tables;
        IF CURSOR_STATUS('local', 'tables') >= -1 DEALLOCATE tables;

        DECLARE @Err nvarchar(4000) = ERROR_MESSAGE();
        IF @BatchID IS NOT NULL
            UPDATE etl.BatchRun SET Status = 'Failed', EndedAt = SYSDATETIME(), ErrorMessage = @Err
            WHERE BatchID = @BatchID AND Status = 'Running';

        EXEC sys.sp_releaseapplock @Resource = N'Homebuilding_Analytics_Pipeline', @LockOwner = N'Session';
        THROW;
    END CATCH;

    IF @ShowSummary = 1
    BEGIN
        SELECT b.BatchID, b.LoadType, b.Status, @SinceBatchID AS ChangesSinceBatchID,
               DATEDIFF(MILLISECOND, b.StartedAt, b.EndedAt) / 1000.0 AS DurationSeconds
        FROM etl.BatchRun b WHERE b.BatchID = @BatchID;

        SELECT Layer, COUNT(*) AS Steps,
               SUM(RowsRead) AS RowsRead, SUM(RowsInserted) AS RowsInserted, SUM(RowsUpdated) AS RowsUpdated,
               SUM(RowsDeleted) AS RowsDeleted, SUM(RowsRejected) AS RowsRejected, SUM(RowsDuplicate) AS RowsDuplicate,
               SUM(DATEDIFF(MILLISECOND, StartedAt, EndedAt)) / 1000.0 AS Seconds
        FROM etl.StepRun WHERE BatchID = @BatchID
        GROUP BY Layer
        ORDER BY MIN(StepRunID);
    END;
END;
GO

/* Step-level detail for any batch (latest by default). */
CREATE OR ALTER VIEW etl.vw_BatchSteps
AS
SELECT s.BatchID, b.LoadType, b.Status AS BatchStatus, s.StepRunID, s.Layer, s.StepName, s.TargetTable, s.Status,
       s.RowsRead, s.RowsInserted, s.RowsUpdated, s.RowsDeleted, s.RowsUnchanged, s.RowsRejected, s.RowsDuplicate,
       DATEDIFF(MILLISECOND, s.StartedAt, s.EndedAt) AS DurationMs, s.Message
FROM etl.StepRun s
JOIN etl.BatchRun b ON b.BatchID = s.BatchID;
GO
