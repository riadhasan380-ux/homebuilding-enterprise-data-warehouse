/* =============================================================================
   Script  : 03_Fictional_Data_Generation/05_Run_Data_Generation.sql
   Purpose : Generate the full source dataset (deterministic for a given seed)
             and show what was produced. Re-running replaces all src data.
   Runtime : ~50 seconds on a 2-core test VM; usually faster on a desktop.
   ============================================================================= */
USE Homebuilding_Analytics;
GO
SET NOCOUNT ON;
GO

DECLARE @StartedAt datetime2(3) = SYSDATETIME();
EXEC gen.usp_GenerateAll;      -- uses the seed stored in gen.Config (20261201)
PRINT CONCAT('Elapsed seconds: ', DATEDIFF(SECOND, @StartedAt, SYSDATETIME()));
GO

SELECT StepName, TargetTable, RowsAffected, DATEDIFF(MILLISECOND, StartedAt, EndedAt) AS DurationMs
FROM gen.GenerationLog ORDER BY LogID;

SELECT t.name AS SourceTable, SUM(p.rows) AS RowCnt
FROM sys.tables t
JOIN sys.partitions p ON p.object_id = t.object_id AND p.index_id IN (0, 1)
WHERE t.schema_id = SCHEMA_ID('src')
GROUP BY t.name
ORDER BY RowCnt DESC;

SELECT SUM(p.rows) AS TotalSourceRows
FROM sys.tables t
JOIN sys.partitions p ON p.object_id = t.object_id AND p.index_id IN (0, 1)
WHERE t.schema_id = SCHEMA_ID('src');
GO
