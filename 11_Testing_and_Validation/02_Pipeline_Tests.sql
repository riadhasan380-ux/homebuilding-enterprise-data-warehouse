/* =============================================================================
   Script  : 11_Testing_and_Validation/02_Pipeline_Tests.sql
   Purpose : Tests of pipeline behaviour (not just the data):
               1. Rerunning with no source changes changes nothing downstream.
               2. A failure in the fact load leaves watermarks where they were,
                  marks the batch Failed, and the next run repairs the warehouse.
               3. A batch left in Running state by a dead session is marked
                  Abandoned by the next run.
             The concurrency guard needs two sessions, so it is described at
             the end as a manual test.

   Run after a successful full load. Test 2 makes one small change in src
   (a price concession on a pending contract). Results go to test.TestResult.
   ============================================================================= */
USE Homebuilding_Analytics;
GO
SET NOCOUNT ON;
GO

CREATE OR ALTER PROCEDURE test.usp_RunPipelineTests @Notes nvarchar(400) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Run int, @Batch int, @n bigint, @m bigint, @Err nvarchar(4000), @SalesID int,
            @WmBefore datetime2(3), @WmAfter datetime2(3), @Incentive decimal(12,2), @a decimal(18,2), @b decimal(18,2), @x nvarchar(100);

    IF NOT EXISTS (SELECT 1 FROM etl.BatchRun WHERE Status = 'Succeeded')
        THROW 50400, 'Run a full load before the pipeline tests.', 1;

    INSERT test.TestRun (Suite, Notes) VALUES ('Pipeline', @Notes);
    SET @Run = SCOPE_IDENTITY();

    /* 1. idempotency ------------------------------------------------------- */
    EXEC etl.usp_RunPipeline @LoadType = 'Incremental', @Notes = N'Test: rerun with no source changes',
         @ShowSummary = 0, @BatchID = @Batch OUTPUT;
    SELECT @n = ISNULL(SUM(ISNULL(RowsInserted, 0) + ISNULL(RowsUpdated, 0) + ISNULL(RowsDeleted, 0)), 0)
    FROM etl.StepRun WHERE BatchID = @Batch AND Layer IN ('ODS', 'DW Dimension', 'DW Fact');
    SELECT @m = SUM(RowsExtracted) FROM etl.BatchExtract WHERE BatchID = @Batch;
    EXEC test.usp_Record @Run, 'Idempotency', N'Rows inserted/updated/deleted in ODS + warehouse on a no-change rerun', 0, @n,
         @Details = N'Rows re-extracted because of the 5-minute watermark overlap are compared and left alone.';
    SELECT @x = Status FROM etl.BatchRun WHERE BatchID = @Batch;
    EXEC test.usp_Record @Run, 'Idempotency', N'Rerun batch status', 'Succeeded', @x;

    /* 2. failure and restart ----------------------------------------------- */
    SELECT TOP (1) @SalesID = SalesID FROM src.SalesTransaction WHERE SaleStatus = 'Pending' ORDER BY SalesID;
    UPDATE src.SalesTransaction SET IncentiveAmount = IncentiveAmount + 500 WHERE SalesID = @SalesID;   -- price concession
    SELECT @Incentive = IncentiveAmount FROM src.SalesTransaction WHERE SalesID = @SalesID;
    SELECT @WmBefore = LastWatermark FROM etl.Watermark WHERE SourceTableName = 'SalesTransaction';

    SET @Batch = NULL; SET @Err = NULL;
    BEGIN TRY
        EXEC etl.usp_RunPipeline @LoadType = 'Incremental', @FailAtStep = 'DW:FactSales',
             @Notes = N'Test: simulated failure in FactSales', @ShowSummary = 0, @BatchID = @Batch OUTPUT;
    END TRY
    BEGIN CATCH
        SET @Err = ERROR_MESSAGE();
    END CATCH;
    SET @Batch = (SELECT MAX(BatchID) FROM etl.BatchRun);

    EXEC test.usp_Record @Run, 'Failure and restart', N'Pipeline raised the simulated error', 'Simulated failure in FactSales load.', @Err;
    SELECT @x = Status FROM etl.BatchRun WHERE BatchID = @Batch;
    EXEC test.usp_Record @Run, 'Failure and restart', N'Failed batch status', 'Failed', @x;
    SELECT @WmAfter = LastWatermark FROM etl.Watermark WHERE SourceTableName = 'SalesTransaction';
    EXEC test.usp_Record @Run, 'Failure and restart', N'Watermark unchanged after the failed batch', @WmBefore, @WmAfter;
    SELECT @a = IncentiveAmount FROM ods.SalesTransaction WHERE SalesID = @SalesID;
    EXEC test.usp_Record @Run, 'Failure and restart', N'ODS has the change (ODS step committed before the failure)', @Incentive, @a;
    SELECT @m = COUNT(*) FROM dw.FactSales WHERE SalesID = @SalesID AND IncentiveAmount = @Incentive;
    EXEC test.usp_Record @Run, 'Failure and restart', N'FactSales change rolled back in the failed batch', 0, @m;
    SELECT @m = COUNT(*) FROM etl.ErrorLog WHERE BatchID = @Batch;
    SET @x = CASE WHEN @m > 0 THEN 'yes' ELSE 'no' END;
    EXEC test.usp_Record @Run, 'Failure and restart', N'Error logged in etl.ErrorLog', 'yes', @x;

    -- restart: the ODS row is now unchanged, so the warehouse must find it by "changed since last success"
    SET @Batch = NULL;
    EXEC etl.usp_RunPipeline @LoadType = 'Incremental', @Notes = N'Test: restart after failure', @ShowSummary = 0, @BatchID = @Batch OUTPUT;
    SELECT @x = Status FROM etl.BatchRun WHERE BatchID = @Batch;
    EXEC test.usp_Record @Run, 'Failure and restart', N'Restart batch status', 'Succeeded', @x;
    SELECT @a = IncentiveAmount FROM dw.FactSales WHERE SalesID = @SalesID;
    EXEC test.usp_Record @Run, 'Failure and restart', N'FactSales has the change after the restart', @Incentive, @a;
    SELECT @a = SUM(NetSalesPrice) FROM src.SalesTransaction;
    SELECT @b = SUM(NetSalesPrice) FROM dw.FactSales;
    EXEC test.usp_Record @Run, 'Failure and restart', N'Total contract value src = FactSales after the restart', @a, @b;
    SELECT @WmAfter = LastWatermark FROM etl.Watermark WHERE SourceTableName = 'SalesTransaction';
    SET @x = CASE WHEN @WmAfter > @WmBefore THEN 'yes' ELSE 'no' END;
    EXEC test.usp_Record @Run, 'Failure and restart', N'Watermark advanced after the successful restart', 'yes', @x;

    /* 3. abandoned batch ------------------------------------------------------ */
    DECLARE @Ghost int;
    INSERT etl.BatchRun (LoadType, Status, Notes) VALUES ('Incremental', 'Running', N'Test: simulated session that died mid-run');
    SET @Ghost = SCOPE_IDENTITY();
    EXEC etl.usp_RunPipeline @LoadType = 'Incremental', @Notes = N'Test: run after a dead session', @ShowSummary = 0;
    SELECT @x = Status FROM etl.BatchRun WHERE BatchID = @Ghost;
    EXEC test.usp_Record @Run, 'Abandoned batch', N'Stale Running batch marked Abandoned', 'Abandoned', @x;

    UPDATE test.TestRun SET EndedAt = SYSDATETIME() WHERE TestRunID = @Run;

    SELECT TestResultID, Category, TestName, Expected, Actual, CASE WHEN Passed = 1 THEN 'PASS' ELSE 'FAIL' END AS Result
    FROM test.TestResult WHERE TestRunID = @Run ORDER BY TestResultID;
END;
GO

/* Manual test: concurrency guard (ready-made version: 05_Concurrency_Test.sql)
   1. In one query window:   BEGIN TRAN;
                             EXEC sp_getapplock @Resource = N'Homebuilding_Analytics_Pipeline',
                                  @LockMode = N'Exclusive', @LockOwner = N'Transaction';
   2. In a second window:    EXEC etl.usp_RunPipeline;
      Expected: Msg 50200 "Another pipeline run is in progress." and no new batch row.
   3. Back in the first window: ROLLBACK;
   (The lock is per session, so both steps can't be done from one window.) */
