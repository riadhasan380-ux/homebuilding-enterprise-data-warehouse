/* =============================================================================
   Script  : 06_ETL_Pipelines/02_Extract_Procedure.sql
   Purpose : Watermark-based extraction from the source system into staging.
             One metadata-driven procedure handles all 25 tables: it reads the
             column list from the catalog and builds the INSERT ... SELECT with
             dynamic SQL, converting every value to text the way a file export
             would.

   Watermark logic
     Full load        : (1900-01-01, MAX(ModifiedDate)]
     Incremental load : (LastWatermark - overlap, MAX(ModifiedDate)]
     * The high mark is captured once per table at extraction time; changes made
       after that are picked up by the next batch.
     * The overlap (default 5 minutes) re-reads rows stamped just before the last
       high mark. A transaction that started before the previous extract but
       committed after it would otherwise be missed. Re-reading is harmless
       because the ODS load is an idempotent MERGE.
     * The new high mark is written to etl.BatchExtract only; etl.Watermark is
       advanced by the orchestrator after the whole batch succeeds. A failed
       batch therefore leaves the watermark untouched and the rerun extracts the
       same window again.
   ============================================================================= */
USE Homebuilding_Analytics;
GO
SET NOCOUNT ON;
GO

CREATE OR ALTER PROCEDURE etl.usp_ExtractTable
    @BatchID        int,
    @TableName      sysname,
    @LoadType       varchar(12),
    @OverlapMinutes int = 5
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @StepRunID int, @StepName varchar(100) = CONCAT('Extract ', @TableName),
            @WmCol sysname, @Low datetime2(3), @High datetime2(3), @Rows int,
            @ColList nvarchar(max), @SelList nvarchar(max), @OrderBy nvarchar(max), @Sql nvarchar(max);

    EXEC etl.usp_StartStep @BatchID, @StepName, 'Extract', @TargetTable = @TableName, @StepRunID = @StepRunID OUTPUT;
    BEGIN TRY
        SELECT @WmCol = st.WatermarkColumn,
               @Low = CASE WHEN @LoadType = 'Full' THEN CAST('1900-01-01' AS datetime2(3))
                           ELSE DATEADD(MINUTE, -@OverlapMinutes, w.LastWatermark) END
        FROM etl.SourceTable st
        JOIN etl.Watermark w ON w.SourceTableName = st.SourceTableName
        WHERE st.SourceTableName = @TableName AND st.IsActive = 1;

        IF @WmCol IS NULL
            THROW 50010, 'Table is not configured (or not active) in etl.SourceTable.', 1;

        SET @Sql = N'SELECT @h = MAX(' + QUOTENAME(@WmCol) + N') FROM src.' + QUOTENAME(@TableName) + N';';
        EXEC sys.sp_executesql @Sql, N'@h datetime2(3) OUTPUT', @h = @High OUTPUT;
        IF @High IS NULL OR @High < @Low SET @High = @Low;          -- empty table or nothing new

        -- every non-computed column, converted to text (ISO formats for dates)
        SELECT @ColList = STRING_AGG(CAST(QUOTENAME(c.name) AS nvarchar(max)), N', ') WITHIN GROUP (ORDER BY c.column_id),
               @SelList = STRING_AGG(CAST(
                              CASE WHEN ty.name = 'date'                     THEN N'CONVERT(nvarchar(30), s.' + QUOTENAME(c.name) + N', 23)'
                                   WHEN ty.name IN ('datetime2', 'datetime') THEN N'CONVERT(nvarchar(40), s.' + QUOTENAME(c.name) + N', 121)'
                                   ELSE N'CONVERT(nvarchar(4000), s.' + QUOTENAME(c.name) + N')' END AS nvarchar(max)), N', ')
                         WITHIN GROUP (ORDER BY c.column_id)
        FROM sys.columns c
        JOIN sys.types ty ON ty.user_type_id = c.user_type_id
        WHERE c.object_id = OBJECT_ID(N'src.' + QUOTENAME(@TableName)) AND c.is_computed = 0;

        -- ordering by the primary key makes StgRowID deterministic for a given extract
        SELECT @OrderBy = STRING_AGG(CAST(N's.' + QUOTENAME(c.name) AS nvarchar(max)), N', ') WITHIN GROUP (ORDER BY ic.key_ordinal)
        FROM sys.indexes i
        JOIN sys.index_columns ic ON ic.object_id = i.object_id AND ic.index_id = i.index_id
        JOIN sys.columns c ON c.object_id = ic.object_id AND c.column_id = ic.column_id
        WHERE i.object_id = OBJECT_ID(N'src.' + QUOTENAME(@TableName)) AND i.is_primary_key = 1;

        SET @Sql = N'TRUNCATE TABLE stg.' + QUOTENAME(@TableName) + N';
INSERT stg.' + QUOTENAME(@TableName) + N' (BatchID, ' + @ColList + N')
SELECT @BatchID, ' + @SelList + N'
FROM src.' + QUOTENAME(@TableName) + N' AS s
WHERE s.' + QUOTENAME(@WmCol) + N' > @Low AND s.' + QUOTENAME(@WmCol) + N' <= @High
ORDER BY ' + @OrderBy + N';
SET @Rows = @@ROWCOUNT;';

        EXEC sys.sp_executesql @Sql, N'@BatchID int, @Low datetime2(3), @High datetime2(3), @Rows int OUTPUT',
             @BatchID = @BatchID, @Low = @Low, @High = @High, @Rows = @Rows OUTPUT;

        INSERT etl.BatchExtract (BatchID, SourceTableName, LowWatermark, HighWatermark, RowsExtracted)
        VALUES (@BatchID, @TableName, @Low, @High, @Rows);

        EXEC etl.usp_EndStep @StepRunID, 'Succeeded', @RowsRead = @Rows, @RowsInserted = @Rows,
             @Message = N'Window (low, high]: see etl.BatchExtract';
    END TRY
    BEGIN CATCH
        EXEC etl.usp_LogError @BatchID, @StepRunID;
        DECLARE @Err nvarchar(4000) = ERROR_MESSAGE();
        EXEC etl.usp_EndStep @StepRunID, 'Failed', @Message = @Err;
        THROW;
    END CATCH
END;
GO
