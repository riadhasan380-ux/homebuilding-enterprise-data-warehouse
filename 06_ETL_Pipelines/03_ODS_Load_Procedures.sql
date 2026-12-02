/* =============================================================================
   Script  : 06_ETL_Pipelines/03_ODS_Load_Procedures.sql
   Purpose : Staging -> ODS for every entity with one metadata-driven procedure.

   What etl.usp_LoadODSTable does for a table (all inside one transaction):
     1. Read staged rows (through the table's cleansing view when it has one) and
        convert every column to its ODS data type with TRY_CONVERT.
     2. Reject rows with an unconvertible value, an over-long string or a missing
        required value.
     3. Apply the table's rules from dq.ValidationRule.
     4. Reject orphans: every foreign key of the ODS table is checked against the
        ODS parent table (parents are loaded first).
     5. Reject unique-key conflicts (e.g. a new customer id reusing an existing
        customer number), both inside the batch and against the ODS.
     6. De-duplicate on the primary key. Survivorship: latest ModifiedDate, then
        the most complete row, then the first row received.
     7. Log duplicates (dq.DuplicateRecord) and rejects with the raw staged row as
        JSON (dq.RejectedRecord).
     8. MERGE into the ODS: insert new keys, update only rows whose RowHash
        (SHA2_256 of the business columns) changed, leave identical rows alone.
   Why dynamic SQL: the same 8 steps apply to all 25 tables; column lists, keys,
   foreign keys and unique indexes are read from the system catalog, so adding a
   column to a table needs no ETL code change.
   ============================================================================= */
USE Homebuilding_Analytics;
GO
SET NOCOUNT ON;
GO

CREATE OR ALTER PROCEDURE etl.usp_LoadODSTable
    @BatchID    int,
    @TableName  sysname,
    @FailAtStep varchar(100) = NULL      -- testing hook: 'ODS:<TableName>' raises an error after the MERGE
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @StepRunID int, @StepName varchar(100) = CONCAT('Load ODS ', @TableName),
            @ObjID int = OBJECT_ID(N'ods.' + QUOTENAME(@TableName)), @Source nvarchar(300), @Sql nvarchar(max),
            @Read int, @Ins int, @Upd int, @Unch int, @Rej int, @Dup int;

    EXEC etl.usp_StartStep @BatchID, @StepName, 'ODS', @TargetTable = @TableName, @StepRunID = @StepRunID OUTPUT;
    BEGIN TRY
        IF @ObjID IS NULL THROW 50020, 'ODS table not found.', 1;

        SELECT @Source = N'stg.' + QUOTENAME(ISNULL(CleansingView, SourceTableName))
        FROM etl.SourceTable WHERE SourceTableName = @TableName;

        /* ---- column metadata ---- */
        DECLARE @c TABLE (ColumnID int PRIMARY KEY, Name sysname, TypeDef nvarchar(60), MaxChars int NULL,
                          IsNullable bit, IsPK bit, InHash bit);
        INSERT @c
        SELECT c.column_id, c.name,
               CASE WHEN ty.name IN ('varchar','char')   THEN ty.name + '(' + CAST(c.max_length AS varchar(10)) + ')'
                    WHEN ty.name IN ('nvarchar','nchar') THEN ty.name + '(' + CAST(c.max_length / 2 AS varchar(10)) + ')'
                    WHEN ty.name = 'decimal'             THEN CONCAT('decimal(', c.precision, ',', c.scale, ')')
                    WHEN ty.name = 'datetime2'           THEN CONCAT('datetime2(', c.scale, ')')
                    ELSE ty.name END,
               CASE WHEN ty.name IN ('varchar','char') THEN c.max_length WHEN ty.name IN ('nvarchar','nchar') THEN c.max_length / 2 END,
               c.is_nullable,
               CASE WHEN EXISTS (SELECT 1 FROM sys.indexes i
                                 JOIN sys.index_columns ic ON ic.object_id = i.object_id AND ic.index_id = i.index_id
                                 WHERE i.object_id = c.object_id AND i.is_primary_key = 1 AND ic.column_id = c.column_id)
                    THEN 1 ELSE 0 END,
               CASE WHEN c.name IN (N'CreatedDate', N'ModifiedDate') THEN 0 ELSE 1 END   -- timestamps alone are not a business change
        FROM sys.columns c JOIN sys.types ty ON ty.user_type_id = c.user_type_id
        WHERE c.object_id = @ObjID AND c.is_computed = 0
          AND c.name NOT IN (N'RowHash', N'ODS_InsertedBatchID', N'ODS_UpdatedBatchID', N'ODS_InsertedAt', N'ODS_UpdatedAt');

        DECLARE @Typed nvarchar(max), @Checks nvarchar(max), @Cols nvarchar(max), @SrcCols nvarchar(max), @HashCols nvarchar(max),
                @PKCols nvarchar(max), @PKJoin nvarchar(max), @RawKey nvarchar(max), @Complete nvarchar(max), @UpdSet nvarchar(max),
                @PKMatchOT nvarchar(max), @PKMatchNO nvarchar(max), @Rules nvarchar(max), @FKChecks nvarchar(max), @UQChecks nvarchar(max);

        SELECT @Typed   = STRING_AGG(CAST(N'TRY_CONVERT(' + TypeDef + N', s.' + QUOTENAME(Name) + N') AS ' + QUOTENAME(Name) AS nvarchar(max)), N', ')
                          WITHIN GROUP (ORDER BY ColumnID),
               @Cols    = STRING_AGG(CAST(QUOTENAME(Name) AS nvarchar(max)), N', ') WITHIN GROUP (ORDER BY ColumnID),
               @SrcCols = STRING_AGG(CAST(N'src.' + QUOTENAME(Name) AS nvarchar(max)), N', ') WITHIN GROUP (ORDER BY ColumnID),
               @Checks  = STRING_AGG(CAST(
                              N'WHEN NULLIF(LTRIM(RTRIM(s.' + QUOTENAME(Name) + N')), N'''') IS NOT NULL AND TRY_CONVERT(' + TypeDef + N', s.'
                              + QUOTENAME(Name) + N') IS NULL THEN N''Invalid ' + Name + N' value'' '
                            + CASE WHEN MaxChars IS NOT NULL
                                   THEN N'WHEN LEN(s.' + QUOTENAME(Name) + N') > ' + CAST(MaxChars AS nvarchar(10)) + N' THEN N''' + Name + N' is too long'' '
                                   ELSE N'' END
                            + CASE WHEN IsNullable = 0
                                   THEN N'WHEN NULLIF(LTRIM(RTRIM(s.' + QUOTENAME(Name) + N')), N'''') IS NULL THEN N''Missing required ' + Name + N''' '
                                   ELSE N'' END AS nvarchar(max)), N'') WITHIN GROUP (ORDER BY ColumnID)
        FROM @c;

        SELECT @HashCols = STRING_AGG(CAST(N'h.' + QUOTENAME(Name) AS nvarchar(max)), N', ') WITHIN GROUP (ORDER BY ColumnID),
               @Complete = STRING_AGG(CAST(N'CASE WHEN t.' + QUOTENAME(Name) + N' IS NULL THEN 0 ELSE 1 END' AS nvarchar(max)), N' + ')
        FROM @c WHERE InHash = 1;

        SELECT @PKCols    = STRING_AGG(CAST(QUOTENAME(Name) AS nvarchar(max)), N', ') WITHIN GROUP (ORDER BY ColumnID),
               @PKJoin    = STRING_AGG(CAST(N'tgt.' + QUOTENAME(Name) + N' = src.' + QUOTENAME(Name) AS nvarchar(max)), N' AND ') WITHIN GROUP (ORDER BY ColumnID),
               @PKMatchOT = STRING_AGG(CAST(N'o.' + QUOTENAME(Name) + N' = t.' + QUOTENAME(Name) AS nvarchar(max)), N' AND ') WITHIN GROUP (ORDER BY ColumnID),
               @PKMatchNO = STRING_AGG(CAST(N'n.' + QUOTENAME(Name) + N' = o.' + QUOTENAME(Name) AS nvarchar(max)), N' AND ') WITHIN GROUP (ORDER BY ColumnID),
               @RawKey    = STRING_AGG(CAST(N'ISNULL(s.' + QUOTENAME(Name) + N', N''?'')' AS nvarchar(max)), N' + N''|'' + ') WITHIN GROUP (ORDER BY ColumnID)
        FROM @c WHERE IsPK = 1;

        SELECT @UpdSet = STRING_AGG(CAST(N'tgt.' + QUOTENAME(Name) + N' = src.' + QUOTENAME(Name) AS nvarchar(max)), N', ') WITHIN GROUP (ORDER BY ColumnID)
        FROM @c WHERE IsPK = 0;

        /* ---- table-specific validation rules ---- */
        SELECT @Rules = STRING_AGG(CAST(N'UPDATE #t SET RejectReason = N''' + REPLACE(RejectMessage, N'''', N'''''')
                                        + N''' WHERE RejectReason IS NULL AND (' + FailCondition + N');' AS nvarchar(max)), NCHAR(10))
        FROM dq.ValidationRule WHERE TableName = @TableName AND IsActive = 1;

        /* ---- orphan checks from the ODS foreign keys ---- */
        SELECT @FKChecks = STRING_AGG(CAST(
                   N'UPDATE t SET RejectReason = N''Orphan reference: ' + x.ColNames + N' not found in ods.' + OBJECT_NAME(fk.referenced_object_id)
                 + N''' FROM #t t WHERE t.RejectReason IS NULL AND ' + x.NotNullList
                 + N' AND NOT EXISTS (SELECT 1 FROM ods.' + QUOTENAME(OBJECT_NAME(fk.referenced_object_id)) + N' r WHERE ' + x.JoinList + N');'
                 AS nvarchar(max)), NCHAR(10))
        FROM sys.foreign_keys fk
        CROSS APPLY (SELECT STRING_AGG(CAST(pc.name AS nvarchar(max)), N', ')                                     AS ColNames,
                            STRING_AGG(CAST(N't.' + QUOTENAME(pc.name) + N' IS NOT NULL' AS nvarchar(max)), N' AND ') AS NotNullList,
                            STRING_AGG(CAST(N'r.' + QUOTENAME(rc.name) + N' = t.' + QUOTENAME(pc.name) AS nvarchar(max)), N' AND ') AS JoinList
                     FROM sys.foreign_key_columns fkc
                     JOIN sys.columns pc ON pc.object_id = fkc.parent_object_id     AND pc.column_id = fkc.parent_column_id
                     JOIN sys.columns rc ON rc.object_id = fkc.referenced_object_id AND rc.column_id = fkc.referenced_column_id
                     WHERE fkc.constraint_object_id = fk.object_id) x
        WHERE fk.parent_object_id = @ObjID;

        /* ---- unique-key conflicts (alternate keys and filtered unique indexes) ----
           (a) two different records in this batch share a key value: keep the lowest id
           (b) the value already belongs to another ODS record that this batch is not replacing */
        SELECT @UQChecks = STRING_AGG(CAST(
                   N';WITH k AS (SELECT StgRowID, DENSE_RANK() OVER (PARTITION BY ' + u.KeyList + N' ORDER BY ' + @PKCols + N') AS rnk
                                 FROM #t WHERE RejectReason IS NULL' + ISNULL(N' AND ' + i.filter_definition, N'') + N')
UPDATE t SET RejectReason = N''Duplicate ' + u.ColNames + N' on a different record'' FROM #t t JOIN k ON k.StgRowID = t.StgRowID WHERE k.rnk > 1;
UPDATE t SET RejectReason = N''' + u.ColNames + N' already belongs to another record'' FROM #t t
WHERE t.RejectReason IS NULL' + ISNULL(N' AND ' + i.filter_definition, N'') + N'
  AND EXISTS (SELECT 1 FROM ods.' + QUOTENAME(@TableName) + N' o
              WHERE ' + u.JoinOT + N' AND NOT (' + @PKMatchOT + N')' + ISNULL(N' AND ' + i.filter_definition, N'') + N'
                AND NOT EXISTS (SELECT 1 FROM #t n WHERE n.RejectReason IS NULL AND ' + @PKMatchNO + N'));'
                 AS nvarchar(max)), NCHAR(10))
        FROM sys.indexes i
        CROSS APPLY (SELECT STRING_AGG(CAST(QUOTENAME(col.name) AS nvarchar(max)), N', ')                                  AS KeyList,
                            STRING_AGG(CAST(col.name AS nvarchar(max)), N', ')                                             AS ColNames,
                            STRING_AGG(CAST(N'o.' + QUOTENAME(col.name) + N' = t.' + QUOTENAME(col.name) AS nvarchar(max)), N' AND ') AS JoinOT
                     FROM sys.index_columns ic JOIN sys.columns col ON col.object_id = ic.object_id AND col.column_id = ic.column_id
                     WHERE ic.object_id = i.object_id AND ic.index_id = i.index_id AND ic.is_included_column = 0) u
        WHERE i.object_id = @ObjID AND i.is_unique = 1 AND i.is_primary_key = 0;

        /* ---- assemble the batch ---- */
        SET @Sql = N'
SELECT s.StgRowID, ' + @RawKey + N' AS RawKey, ' + @Typed + N',
       CAST(CASE ' + @Checks + N' ELSE NULL END AS nvarchar(400)) AS RejectReason,
       CAST(0 AS bit) AS IsDuplicate, CAST(NULL AS int) AS KeptStgRowID
INTO #t
FROM ' + @Source + N' AS s;

' + ISNULL(@Rules, N'') + N'
' + ISNULL(@FKChecks, N'') + N'
' + ISNULL(@UQChecks, N'') + N'

;WITH d AS (
    SELECT t.StgRowID,
           ROW_NUMBER()  OVER (PARTITION BY ' + @PKCols + N' ORDER BY t.ModifiedDate DESC, (' + @Complete + N') DESC, t.StgRowID) AS rn,
           FIRST_VALUE(t.StgRowID) OVER (PARTITION BY ' + @PKCols + N' ORDER BY t.ModifiedDate DESC, (' + @Complete + N') DESC, t.StgRowID
                                         ROWS UNBOUNDED PRECEDING) AS KeptID
    FROM #t t WHERE t.RejectReason IS NULL)
UPDATE t SET IsDuplicate = 1, KeptStgRowID = d.KeptID FROM #t t JOIN d ON d.StgRowID = t.StgRowID WHERE d.rn > 1;

INSERT dq.DuplicateRecord (BatchID, TableName, StgRowID, KeptStgRowID, BusinessKey)
SELECT @BatchID, @TableName, StgRowID, KeptStgRowID, RawKey FROM #t WHERE IsDuplicate = 1;

INSERT dq.RejectedRecord (BatchID, TableName, StgRowID, BusinessKey, RejectReason, RawRecord)
SELECT @BatchID, @TableName, t.StgRowID, t.RawKey, t.RejectReason,
       (SELECT r.* FROM stg.' + QUOTENAME(@TableName) + N' r WHERE r.StgRowID = t.StgRowID FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
FROM #t t WHERE t.RejectReason IS NOT NULL;

DECLARE @a TABLE (Act nvarchar(10));
MERGE ods.' + QUOTENAME(@TableName) + N' WITH (HOLDLOCK) AS tgt
USING (SELECT ' + @Cols + N',
              HASHBYTES(''SHA2_256'', (SELECT ' + @HashCols + N' FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES)) AS RowHash
       FROM #t AS h WHERE h.RejectReason IS NULL AND h.IsDuplicate = 0) AS src
   ON ' + @PKJoin + N'
WHEN MATCHED AND tgt.RowHash <> src.RowHash THEN
    UPDATE SET ' + @UpdSet + N', tgt.RowHash = src.RowHash, tgt.ODS_UpdatedBatchID = @BatchID, tgt.ODS_UpdatedAt = SYSDATETIME()
WHEN NOT MATCHED BY TARGET THEN
    INSERT (' + @Cols + N', RowHash, ODS_InsertedBatchID, ODS_UpdatedBatchID)
    VALUES (' + @SrcCols + N', src.RowHash, @BatchID, @BatchID)
OUTPUT $action INTO @a;

SELECT @Read = (SELECT COUNT(*) FROM #t),
       @Rej  = (SELECT COUNT(*) FROM #t WHERE RejectReason IS NOT NULL),
       @Dup  = (SELECT COUNT(*) FROM #t WHERE IsDuplicate = 1),
       @Ins  = (SELECT COUNT(*) FROM @a WHERE Act = N''INSERT''),
       @Upd  = (SELECT COUNT(*) FROM @a WHERE Act = N''UPDATE'');
SET @Unch = @Read - @Rej - @Dup - @Ins - @Upd;';

        BEGIN TRAN;
            EXEC sys.sp_executesql @Sql,
                 N'@BatchID int, @TableName sysname, @Read int OUTPUT, @Ins int OUTPUT, @Upd int OUTPUT, @Unch int OUTPUT, @Rej int OUTPUT, @Dup int OUTPUT',
                 @BatchID = @BatchID, @TableName = @TableName, @Read = @Read OUTPUT, @Ins = @Ins OUTPUT, @Upd = @Upd OUTPUT,
                 @Unch = @Unch OUTPUT, @Rej = @Rej OUTPUT, @Dup = @Dup OUTPUT;

            IF @FailAtStep = CONCAT('ODS:', @TableName)
                THROW 50100, 'Simulated failure after the ODS MERGE (testing rollback and rerun).', 1;
        COMMIT;

        EXEC etl.usp_EndStep @StepRunID, 'Succeeded', @RowsRead = @Read, @RowsInserted = @Ins, @RowsUpdated = @Upd,
             @RowsUnchanged = @Unch, @RowsRejected = @Rej, @RowsDuplicate = @Dup;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        EXEC etl.usp_LogError @BatchID, @StepRunID;
        DECLARE @Err nvarchar(4000) = ERROR_MESSAGE();
        EXEC etl.usp_EndStep @StepRunID, 'Failed', @Message = @Err;
        THROW;
    END CATCH
END;
GO

/* Load every active table in dependency order. */
CREATE OR ALTER PROCEDURE etl.usp_LoadODS
    @BatchID    int,
    @FailAtStep varchar(100) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @t sysname;
    DECLARE tc CURSOR LOCAL FAST_FORWARD FOR
        SELECT SourceTableName FROM etl.SourceTable WHERE IsActive = 1 ORDER BY LoadOrder;
    OPEN tc; FETCH NEXT FROM tc INTO @t;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        EXEC etl.usp_LoadODSTable @BatchID, @t, @FailAtStep;
        FETCH NEXT FROM tc INTO @t;
    END
    CLOSE tc; DEALLOCATE tc;
END;
GO
