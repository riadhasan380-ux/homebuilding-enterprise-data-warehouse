/* =============================================================================
   Script  : 10_Performance_Optimization/01_Performance_Tests.sql
   Purpose : Side-by-side measurements of common tuning choices on this
             database. Each variant runs several times; average elapsed time,
             CPU time and logical reads come from sys.dm_exec_query_stats, and
             the plan operators from the cached execution plan.

             EXEC perf.usp_RunPerformanceTests;
             SELECT * FROM perf.TestResult WHERE TestRunID = (SELECT MAX(TestRunID) FROM perf.TestResult);

   Notes
     * Data volumes are modest (6k-57k rows per table), so absolute times are
       small. Logical reads and plan shape are the more reliable signal.
     * Times are warm-cache (buffer pool not flushed; DBCC DROPCLEANBUFFERS
       would affect the whole instance).
     * Every index the tests create is dropped at the end, so the database is
       left as it was. Needs VIEW SERVER STATE to read the DMVs.
   ============================================================================= */
USE Homebuilding_Analytics;
GO
SET NOCOUNT ON;
GO

IF OBJECT_ID('perf.TestResult') IS NULL
    CREATE TABLE perf.TestResult (
        ResultID      int IDENTITY(1,1) NOT NULL CONSTRAINT PK_perf_TestResult PRIMARY KEY,
        TestRunID     int            NOT NULL,
        TestName      nvarchar(100)  NOT NULL,
        Variant       nvarchar(100)  NOT NULL,
        Runs          int            NOT NULL,
        AvgElapsedMs  decimal(12,3)  NULL,
        AvgCpuMs      decimal(12,3)  NULL,
        AvgLogicalReads bigint       NULL,
        RowsReturned  bigint         NULL,
        PlanOperators nvarchar(1000) NULL,
        MeasuredAt    datetime2(3)   NOT NULL CONSTRAINT DF_perf_TestResult_MeasuredAt DEFAULT (SYSDATETIME())
    );
GO

/* Runs @Sql @Runs times and records averages from the plan cache. A GUID tag
   in the statement text identifies its cache entry. */
CREATE OR ALTER PROCEDURE perf.usp_Measure
    @TestRunID int, @TestName nvarchar(100), @Variant nvarchar(100), @Sql nvarchar(max), @Runs int = 10
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Tag nvarchar(60) = CONCAT(N'/* perf ', NEWID(), N' */'), @i int = 0, @Stmt nvarchar(max), @Rows bigint;
    SET @Stmt = @Tag + NCHAR(10) + @Sql;

    -- results are discarded into a table variable inside the batch so SSMS doesn't render them
    SET @Stmt = N'DECLARE @sink TABLE (c sql_variant); ' + @Stmt;

    -- The dummy parameter makes this a "prepared" batch. Unparameterized batches are
    -- cached as ad hoc, and zero-cost ad hoc plans are not cached at all, which left
    -- the cheapest variants with no statistics in the first version of this test.
    WHILE @i < @Runs
    BEGIN
        EXEC sys.sp_executesql @Stmt, N'@RunNo int', @RunNo = @i;
        SET @i += 1;
    END;

    DECLARE @plan xml, @ops nvarchar(1000);
    SELECT TOP (1) @plan = qp.query_plan
    FROM sys.dm_exec_query_stats qs
    CROSS APPLY sys.dm_exec_sql_text(qs.sql_handle) t
    CROSS APPLY sys.dm_exec_query_plan(qs.plan_handle) qp
    WHERE t.text LIKE N'%' + @Tag + N'%'
    ORDER BY qs.total_logical_reads DESC;

    WITH XMLNAMESPACES (DEFAULT 'http://schemas.microsoft.com/sqlserver/2004/07/showplan')
    SELECT @ops = STRING_AGG(op, N', ') WITHIN GROUP (ORDER BY op)
    FROM (SELECT DISTINCT n.value('@PhysicalOp', 'nvarchar(60)')
                 + CASE WHEN n.value('@EstimatedExecutionMode', 'nvarchar(10)') = 'Batch' THEN N' [batch]' ELSE N'' END AS op
          FROM @plan.nodes('//RelOp') x(n)) d;

    INSERT perf.TestResult (TestRunID, TestName, Variant, Runs, AvgElapsedMs, AvgCpuMs, AvgLogicalReads, RowsReturned, PlanOperators)
    SELECT @TestRunID, @TestName, @Variant, @Runs,
           SUM(qs.total_elapsed_time) / 1000.0 / @Runs,
           SUM(qs.total_worker_time)  / 1000.0 / @Runs,
           SUM(qs.total_logical_reads) / @Runs,
           MAX(qs.last_rows),
           @ops
    FROM sys.dm_exec_query_stats qs
    CROSS APPLY sys.dm_exec_sql_text(qs.sql_handle) t
    WHERE t.text LIKE N'%' + @Tag + N'%' AND qs.statement_start_offset > 0;   -- the measured query, not the DECLARE
END;
GO

CREATE OR ALTER PROCEDURE perf.usp_RunPerformanceTests @Runs int = 10
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Run int = ISNULL((SELECT MAX(TestRunID) FROM perf.TestResult), 0) + 1;

    /* 1. SARGable date filter ---------------------------------------------------
       Wrapping the column in YEAR() hides it from the index on ContractDate. */
    EXEC perf.usp_Measure @Run, N'1. Date filter on ods.SalesTransaction', N'A: WHERE YEAR(ContractDate) = 2025', N'
INSERT @sink SELECT COUNT(*) FROM ods.SalesTransaction WHERE YEAR(ContractDate) = 2025;', @Runs;
    EXEC perf.usp_Measure @Run, N'1. Date filter on ods.SalesTransaction', N'B: ContractDate >= 2025-01-01 AND < 2026-01-01', N'
INSERT @sink SELECT COUNT(*) FROM ods.SalesTransaction WHERE ContractDate >= ''2025-01-01'' AND ContractDate < ''2026-01-01'';', @Runs;

    /* 2. Covering index ----------------------------------------------------------
       Vendor on-time rate by trade for POs issued in 2025. Without an index on
       IssueDateKey the whole fact is scanned. */
    DECLARE @q2 nvarchar(max) = N'
INSERT @sink
SELECT v.Trade
FROM dw.FactPurchaseOrder f JOIN dw.DimVendor v ON v.VendorKey = f.VendorKey
WHERE f.IssueDateKey BETWEEN 20250101 AND 20251231
GROUP BY v.Trade
HAVING AVG(CAST(f.IsOnTime AS decimal(5,2))) IS NOT NULL OR SUM(f.POAmount) > 0;';
    EXEC perf.usp_Measure @Run, N'2. Vendor on-time by trade, 2025 POs', N'A: no index on IssueDateKey', @q2, @Runs;
    CREATE INDEX IX_perf_FactPO_IssueDate ON dw.FactPurchaseOrder (IssueDateKey) INCLUDE (VendorKey, IsOnTime, POAmount);
    EXEC perf.usp_Measure @Run, N'2. Vendor on-time by trade, 2025 POs', N'B: covering index on IssueDateKey', @q2, @Runs;
    DROP INDEX IX_perf_FactPO_IssueDate ON dw.FactPurchaseOrder;

    /* 3. Columnstore -------------------------------------------------------------
       Aggregate over every milestone row: delay statistics by milestone and year. */
    DECLARE @q3 nvarchar(max) = N'
INSERT @sink
SELECT f.MilestoneTypeKey
FROM dw.FactConstructionMilestone f
WHERE f.IsCompleted = 1
GROUP BY f.MilestoneTypeKey, f.PlannedDateKey / 10000
HAVING AVG(CAST(f.DelayDays AS decimal(9,2))) > -999 AND SUM(CAST(f.IsLate AS int)) >= 0;';
    EXEC perf.usp_Measure @Run, N'3. Milestone delay aggregation', N'A: rowstore only', @q3, @Runs;
    CREATE NONCLUSTERED COLUMNSTORE INDEX NCCI_perf_FactMilestone
        ON dw.FactConstructionMilestone (MilestoneTypeKey, PlannedDateKey, DelayDays, IsCompleted, IsLate);
    EXEC perf.usp_Measure @Run, N'3. Milestone delay aggregation', N'B: nonclustered columnstore', @q3, @Runs;
    DROP INDEX NCCI_perf_FactMilestone ON dw.FactConstructionMilestone;

    /* 4. Latest row per group ----------------------------------------------------
       Current base price per community/plan. */
    EXEC perf.usp_Measure @Run, N'4. Current price per community/plan', N'A: correlated MAX() subquery', N'
INSERT @sink
SELECT p.BasePrice FROM ods.HomePriceHistory p
WHERE p.EffectiveDate = (SELECT MAX(p2.EffectiveDate) FROM ods.HomePriceHistory p2
                         WHERE p2.CommunityID = p.CommunityID AND p2.HomeModelID = p.HomeModelID);', @Runs;
    EXEC perf.usp_Measure @Run, N'4. Current price per community/plan', N'B: ROW_NUMBER() window', N'
INSERT @sink
SELECT x.BasePrice FROM (SELECT p.BasePrice, ROW_NUMBER() OVER (PARTITION BY p.CommunityID, p.HomeModelID ORDER BY p.EffectiveDate DESC) AS rn
                         FROM ods.HomePriceHistory p) x
WHERE x.rn = 1;', @Runs;

    /* 5. Scalar UDF inlining -----------------------------------------------------
       The fact loads call dw.fn_DateKey on every row. SQL Server 2019+ inlines
       simple scalar UDFs; the hint turns that off to show what it saves. */
    EXEC perf.usp_Measure @Run, N'5. dw.fn_DateKey over 17k payments', N'A: UDF inlining disabled (hint)', N'
INSERT @sink SELECT SUM(CAST(dw.fn_DateKey(DueDate) AS bigint)) FROM ods.CustomerPayment
OPTION (USE HINT(''DISABLE_TSQL_SCALAR_UDF_INLINING''));', @Runs;
    EXEC perf.usp_Measure @Run, N'5. dw.fn_DateKey over 17k payments', N'B: UDF inlined (default)', N'
INSERT @sink SELECT SUM(CAST(dw.fn_DateKey(DueDate) AS bigint)) FROM ods.CustomerPayment;', @Runs;

    SELECT TestName, Variant, Runs, AvgElapsedMs, AvgCpuMs, AvgLogicalReads, PlanOperators
    FROM perf.TestResult WHERE TestRunID = @Run ORDER BY ResultID;

    /* Pipeline timings come from the ETL log rather than a synthetic test. */
    SELECT b.BatchID, b.LoadType, b.Status, b.Notes,
           CAST(DATEDIFF(MILLISECOND, b.StartedAt, b.EndedAt) / 1000.0 AS decimal(9,1)) AS Seconds,
           (SELECT SUM(RowsExtracted) FROM etl.BatchExtract e WHERE e.BatchID = b.BatchID) AS RowsExtracted
    FROM etl.BatchRun b
    WHERE b.Status = 'Succeeded'
    ORDER BY b.BatchID;
END;
GO
