/* =============================================================================
   Script  : 02_Database_Setup/02_Create_Schemas.sql
   Purpose : Create one schema per architectural layer / responsibility and a
             helper procedure used by every later script to document objects
             with MS_Description extended properties (feeds the data dictionary).

   Layer map
   ---------
     src    Simulated source systems (normalized OLTP: CRM, Sales, Construction ERP, Purchasing)
     gen    Reproducible synthetic data generator (functions, parameters, work tables)
     stg    Staging / landing zone (raw text extracts, transient per batch)
     ods    Operational Data Store (cleansed, standardized, integrated, current state)
     dw     Enterprise Data Warehouse (Kimball star schema: dimensions + facts)
     rpt    Reporting layer (business-friendly views consumed by Power BI)
     etl    ETL control: batches, steps, watermarks, configuration, procedures
     dq     Data quality: rejected records, duplicate log, injected-issue manifest
     audit  DDL change audit
     test   Automated test framework and recorded results
     perf   Performance benchmark results
   ============================================================================= */
USE Homebuilding_Analytics;
GO
SET NOCOUNT ON;
GO

DECLARE @Schemas TABLE (SchemaName sysname PRIMARY KEY, Description nvarchar(400));
INSERT @Schemas VALUES
 (N'src',   N'Simulated source OLTP systems (3NF, fully constrained): CRM, sales, design studio, construction ERP, purchasing.'),
 (N'gen',   N'Reproducible synthetic data generator: seeded hash-based random functions, market parameters, work tables.'),
 (N'stg',   N'Staging / landing zone: raw NVARCHAR extracts of source deltas, truncated and reloaded every batch.'),
 (N'ods',   N'Operational Data Store: cleansed, standardized, de-duplicated, typed, current-state integrated data.'),
 (N'dw',    N'Enterprise Data Warehouse: star schema dimensions (SCD1/SCD2) and fact tables.'),
 (N'rpt',   N'Reporting layer: business-friendly views for Power BI and analysts.'),
 (N'etl',   N'ETL control framework: batch/step logs, watermarks, source configuration, pipeline procedures.'),
 (N'dq',    N'Data quality: rejected records, duplicate log, injected staging issue manifest, rule catalog.'),
 (N'audit', N'Audit: database-level DDL change history.'),
 (N'test',  N'Automated test framework, test procedures and recorded test results.'),
 (N'perf',  N'Performance benchmark results (index, columnstore and query-tuning experiments).');

DECLARE @s sysname, @d nvarchar(400), @sql nvarchar(max);
DECLARE c CURSOR LOCAL FAST_FORWARD FOR SELECT SchemaName, Description FROM @Schemas;
OPEN c; FETCH NEXT FROM c INTO @s, @d;
WHILE @@FETCH_STATUS = 0
BEGIN
    IF SCHEMA_ID(@s) IS NULL
    BEGIN
        SET @sql = N'CREATE SCHEMA ' + QUOTENAME(@s) + N' AUTHORIZATION dbo;';
        EXEC sys.sp_executesql @sql;
        EXEC sys.sp_addextendedproperty @name = N'MS_Description', @value = @d,
             @level0type = N'SCHEMA', @level0name = @s;
    END
    FETCH NEXT FROM c INTO @s, @d;
END
CLOSE c; DEALLOCATE c;
GO

/* -----------------------------------------------------------------------------
   dbo.usp_SetDescription
   Adds or updates an MS_Description extended property on a table, view or
   column. Used throughout the project so the data dictionary can be generated
   straight from live metadata.
   ----------------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE dbo.usp_SetDescription
    @SchemaName  sysname,
    @ObjectName  sysname,
    @ColumnName  sysname       = NULL,
    @Description nvarchar(1000)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @ObjType varchar(10) =
        CASE (SELECT type FROM sys.objects WHERE object_id = OBJECT_ID(QUOTENAME(@SchemaName) + N'.' + QUOTENAME(@ObjectName)))
             WHEN 'V' THEN 'VIEW' ELSE 'TABLE' END;

    IF @ColumnName IS NULL
    BEGIN
        IF EXISTS (SELECT 1 FROM sys.extended_properties
                   WHERE class = 1 AND minor_id = 0 AND name = N'MS_Description'
                     AND major_id = OBJECT_ID(QUOTENAME(@SchemaName) + N'.' + QUOTENAME(@ObjectName)))
            EXEC sys.sp_updateextendedproperty @name = N'MS_Description', @value = @Description,
                 @level0type = N'SCHEMA', @level0name = @SchemaName, @level1type = @ObjType, @level1name = @ObjectName;
        ELSE
            EXEC sys.sp_addextendedproperty @name = N'MS_Description', @value = @Description,
                 @level0type = N'SCHEMA', @level0name = @SchemaName, @level1type = @ObjType, @level1name = @ObjectName;
    END
    ELSE
    BEGIN
        IF EXISTS (SELECT 1 FROM sys.extended_properties ep
                   JOIN sys.columns c ON c.object_id = ep.major_id AND c.column_id = ep.minor_id
                   WHERE ep.class = 1 AND ep.name = N'MS_Description'
                     AND ep.major_id = OBJECT_ID(QUOTENAME(@SchemaName) + N'.' + QUOTENAME(@ObjectName))
                     AND c.name = @ColumnName)
            EXEC sys.sp_updateextendedproperty @name = N'MS_Description', @value = @Description,
                 @level0type = N'SCHEMA', @level0name = @SchemaName, @level1type = @ObjType, @level1name = @ObjectName,
                 @level2type = N'COLUMN', @level2name = @ColumnName;
        ELSE
            EXEC sys.sp_addextendedproperty @name = N'MS_Description', @value = @Description,
                 @level0type = N'SCHEMA', @level0name = @SchemaName, @level1type = @ObjType, @level1name = @ObjectName,
                 @level2type = N'COLUMN', @level2name = @ColumnName;
    END
END;
GO

SELECT s.name AS SchemaName, CAST(ep.value AS nvarchar(200)) AS Description
FROM sys.schemas s
JOIN sys.extended_properties ep ON ep.class = 3 AND ep.major_id = s.schema_id AND ep.name = N'MS_Description'
ORDER BY s.name;
GO
