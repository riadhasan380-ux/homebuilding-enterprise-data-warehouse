/* =============================================================================
   Script  : 11_Testing_and_Validation/01_Test_Framework_and_Data_Tests.sql
   Purpose : Automated checks on the loaded warehouse. Every check writes one row
             to test.TestResult with the expected and actual value, so a test run
             is a permanent, queryable record rather than console output.

             EXEC test.usp_RunDataTests;              -- run all checks
             SELECT * FROM test.vw_LatestResults;      -- look at the last run

   Categories: row counts, duplicates, referential integrity, reconciliation
   (source -> ODS -> warehouse), SCD Type 2 integrity, data quality handling,
   business rules.
   ============================================================================= */
USE Homebuilding_Analytics;
GO
SET NOCOUNT ON;
GO

IF OBJECT_ID('test.TestResult') IS NULL
BEGIN
    CREATE TABLE test.TestRun (
        TestRunID  int IDENTITY(1,1) NOT NULL CONSTRAINT PK_TestRun PRIMARY KEY,
        Suite      varchar(30)   NOT NULL,
        StartedAt  datetime2(3)  NOT NULL CONSTRAINT DF_TestRun_StartedAt DEFAULT (SYSDATETIME()),
        EndedAt    datetime2(3)  NULL,
        Notes      nvarchar(400) NULL
    );
    CREATE TABLE test.TestResult (
        TestResultID int IDENTITY(1,1) NOT NULL CONSTRAINT PK_TestResult PRIMARY KEY,
        TestRunID    int            NOT NULL CONSTRAINT FK_TestResult_Run REFERENCES test.TestRun (TestRunID),
        Category     varchar(30)    NOT NULL,
        TestName     nvarchar(200)  NOT NULL,
        Expected     nvarchar(100)  NULL,
        Actual       nvarchar(100)  NULL,
        Passed       bit            NOT NULL,
        Details      nvarchar(1000) NULL,
        RecordedAt   datetime2(3)   NOT NULL CONSTRAINT DF_TestResult_RecordedAt DEFAULT (SYSDATETIME())
    );
END;
GO

CREATE OR ALTER PROCEDURE test.usp_Record
    @TestRunID int, @Category varchar(30), @TestName nvarchar(200),
    @Expected sql_variant, @Actual sql_variant, @Details nvarchar(1000) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    -- Dates are written in ISO format so a millisecond difference is visible. This is done
    -- with IF rather than CASE: a CASE branch converting sql_variant to datetime2 still
    -- raised Msg 529 for numeric values even when that branch wasn't taken.
    DECLARE @e nvarchar(100), @a nvarchar(100);
    IF SQL_VARIANT_PROPERTY(@Expected, 'BaseType') IN ('datetime2', 'datetime', 'date')
        SET @e = CONVERT(nvarchar(100), CONVERT(datetime2(3), @Expected), 121);
    ELSE
        SET @e = CONVERT(nvarchar(100), @Expected);
    IF SQL_VARIANT_PROPERTY(@Actual, 'BaseType') IN ('datetime2', 'datetime', 'date')
        SET @a = CONVERT(nvarchar(100), CONVERT(datetime2(3), @Actual), 121);
    ELSE
        SET @a = CONVERT(nvarchar(100), @Actual);

    INSERT test.TestResult (TestRunID, Category, TestName, Expected, Actual, Passed, Details)
    VALUES (@TestRunID, @Category, @TestName, @e, @a,
            CASE WHEN (@Expected = @Actual) OR (@Expected IS NULL AND @Actual IS NULL) THEN 1 ELSE 0 END, @Details);
END;
GO

CREATE OR ALTER VIEW test.vw_LatestResults AS
SELECT r.TestRunID, r.Suite, t.TestResultID, t.Category, t.TestName, t.Expected, t.Actual,
       CASE WHEN t.Passed = 1 THEN 'PASS' ELSE 'FAIL' END AS Result, t.Details
FROM test.TestResult t
JOIN test.TestRun r ON r.TestRunID = t.TestRunID
WHERE r.TestRunID IN (SELECT MAX(TestRunID) FROM test.TestRun GROUP BY Suite);
GO

CREATE OR ALTER PROCEDURE test.usp_RunDataTests @Notes nvarchar(400) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Run int, @n bigint, @m bigint, @a decimal(18,2), @b decimal(18,2), @t sysname, @sql nvarchar(max), @cols nvarchar(max);

    INSERT test.TestRun (Suite, Notes) VALUES ('Data', @Notes);
    SET @Run = SCOPE_IDENTITY();

    /* ------------------------------ row counts ----------------------------- */
    -- every source row should be in the ODS: injected bad rows are rejected and
    -- injected duplicates collapse back to one row
    DECLARE t CURSOR LOCAL FAST_FORWARD FOR SELECT SourceTableName FROM etl.SourceTable WHERE IsActive = 1 ORDER BY LoadOrder;
    OPEN t; FETCH NEXT FROM t INTO @t;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        SET @sql = N'SELECT @n = (SELECT COUNT_BIG(*) FROM src.' + QUOTENAME(@t) + N'), @m = (SELECT COUNT_BIG(*) FROM ods.' + QUOTENAME(@t) + N');';
        EXEC sys.sp_executesql @sql, N'@n bigint OUTPUT, @m bigint OUTPUT', @n OUTPUT, @m OUTPUT;
        DECLARE @name nvarchar(200) = CONCAT(N'src.', @t, N' rows = ods.', @t, N' rows');
        EXEC test.usp_Record @Run, 'Row counts', @name, @n, @m;
        FETCH NEXT FROM t INTO @t;
    END;
    CLOSE t; DEALLOCATE t;

    SELECT @n = COUNT(*) FROM ods.SalesTransaction;      SELECT @m = COUNT(*) FROM dw.FactSales;
    EXEC test.usp_Record @Run, 'Row counts', N'FactSales = ods.SalesTransaction', @n, @m;
    SELECT @n = COUNT(*) FROM ods.ConstructionCost;      SELECT @m = COUNT(*) FROM dw.FactConstructionCost;
    EXEC test.usp_Record @Run, 'Row counts', N'FactConstructionCost = ods.ConstructionCost', @n, @m;
    SELECT @n = COUNT(*) FROM ods.HomePriceHistory;      SELECT @m = COUNT(*) FROM dw.FactPriceChange;
    EXEC test.usp_Record @Run, 'Row counts', N'FactPriceChange = ods.HomePriceHistory', @n, @m;
    SELECT @n = COUNT(*) FROM ods.CustomerPayment;       SELECT @m = COUNT(*) FROM dw.FactPayment;
    EXEC test.usp_Record @Run, 'Row counts', N'FactPayment = ods.CustomerPayment', @n, @m;
    SELECT @n = COUNT(*) FROM ods.PurchaseOrder;         SELECT @m = COUNT(*) FROM dw.FactPurchaseOrder;
    EXEC test.usp_Record @Run, 'Row counts', N'FactPurchaseOrder = ods.PurchaseOrder', @n, @m;
    SELECT @n = COUNT(*) FROM ods.ConstructionMilestone; SELECT @m = COUNT(*) FROM dw.FactConstructionMilestone;
    EXEC test.usp_Record @Run, 'Row counts', N'FactConstructionMilestone = ods.ConstructionMilestone', @n, @m;
    SELECT @n = COUNT(*) FROM ods.DesignSelection;       SELECT @m = COUNT(*) FROM dw.FactDesignSelection;
    EXEC test.usp_Record @Run, 'Row counts', N'FactDesignSelection = ods.DesignSelection', @n, @m;

    SELECT @n = COUNT(*) FROM ods.Customer;  SELECT @m = COUNT(*) FROM dw.DimCustomer WHERE IsCurrent = 1 AND CustomerKey <> -1;
    EXEC test.usp_Record @Run, 'Row counts', N'Current DimCustomer members = ods.Customer', @n, @m;
    SELECT @n = COUNT(*) FROM ods.Employee;  SELECT @m = COUNT(*) FROM dw.DimEmployee WHERE IsCurrent = 1 AND EmployeeKey <> -1;
    EXEC test.usp_Record @Run, 'Row counts', N'Current DimEmployee members = ods.Employee', @n, @m;
    SELECT @n = COUNT(*) FROM ods.Community; SELECT @m = COUNT(*) FROM dw.DimCommunity WHERE IsCurrent = 1 AND CommunityKey <> -1;
    EXEC test.usp_Record @Run, 'Row counts', N'Current DimCommunity members = ods.Community', @n, @m;
    SELECT @n = COUNT(*) FROM ods.Home;      SELECT @m = COUNT(*) FROM dw.DimHome WHERE HomeKey <> -1;
    EXEC test.usp_Record @Run, 'Row counts', N'DimHome members = ods.Home', @n, @m;

    /* ------------------------------ duplicates ----------------------------- */
    SELECT @n = COUNT(*) FROM (SELECT CustomerNumber FROM ods.Customer GROUP BY CustomerNumber HAVING COUNT(*) > 1) x;
    EXEC test.usp_Record @Run, 'Duplicates', N'Duplicate customer numbers in ODS', 0, @n;
    SELECT @n = COUNT(*) FROM (SELECT Email FROM ods.Customer WHERE Email IS NOT NULL GROUP BY Email HAVING COUNT(*) > 1) x;
    EXEC test.usp_Record @Run, 'Duplicates', N'Duplicate customer emails in ODS', 0, @n;
    SELECT @n = COUNT(*) FROM (SELECT ContractNumber FROM dw.FactSales GROUP BY ContractNumber HAVING COUNT(*) > 1) x;
    EXEC test.usp_Record @Run, 'Duplicates', N'Duplicate contract numbers in FactSales', 0, @n;
    SELECT @n = COUNT(*) FROM (SELECT HomeKey FROM dw.FactSales WHERE SaleStatus IN ('Pending','Closed') GROUP BY HomeKey HAVING COUNT(*) > 1) x;
    EXEC test.usp_Record @Run, 'Duplicates', N'Homes with more than one live (pending/closed) contract', 0, @n;
    SELECT @n = COUNT(*) FROM (SELECT PONumber FROM dw.FactPurchaseOrder GROUP BY PONumber HAVING COUNT(*) > 1) x;
    EXEC test.usp_Record @Run, 'Duplicates', N'Duplicate PO numbers in FactPurchaseOrder', 0, @n;

    /* ------------------------- referential integrity ----------------------- */
    SELECT @n = COUNT(*) FROM sys.foreign_keys WHERE SCHEMA_NAME(schema_id) IN ('src','ods','dw') AND (is_disabled = 1 OR is_not_trusted = 1);
    EXEC test.usp_Record @Run, 'Referential integrity', N'Foreign keys disabled or not trusted (src, ods, dw)', 0, @n;
    SELECT @n = COUNT(*) FROM sys.foreign_keys WHERE SCHEMA_NAME(schema_id) = 'dw';
    EXEC test.usp_Record @Run, 'Referential integrity', N'Foreign keys defined on warehouse facts', 58, @n;
    SELECT @n = COUNT(*) FROM dw.FactSales
    WHERE -1 IN (CustomerKey, HomeKey, HomeModelKey, CommunityKey, DivisionKey, SalesRepKey, SaleProfileKey, ContractDateKey);
    EXEC test.usp_Record @Run, 'Referential integrity', N'FactSales rows with an unknown (-1) key that should always resolve', 0, @n;
    SELECT @n = COUNT(*) FROM dw.FactSales
    WHERE (IsCancelled = 1 AND (CancellationReasonKey = -1 OR CancellationDateKey = -1))
       OR (IsCancelled = 0 AND (CancellationReasonKey <> -1 OR CancellationDateKey <> -1));
    EXEC test.usp_Record @Run, 'Referential integrity', N'Cancelled flag disagrees with cancellation reason/date keys', 0, @n;
    SELECT @n = COUNT(*) FROM dw.FactDesignSelection
    WHERE (CustomerKey = -1 AND SelectedBy <> 'Builder') OR (CustomerKey <> -1 AND SelectedBy = 'Builder');
    EXEC test.usp_Record @Run, 'Referential integrity', N'Design selections: customer key missing only for builder selections', 0, @n;
    SELECT @n = COUNT(*) FROM dw.FactPayment f
    WHERE NOT EXISTS (SELECT 1 FROM dw.FactSales s WHERE s.SalesID = f.SalesID AND s.ContractNumber = f.ContractNumber);
    EXEC test.usp_Record @Run, 'Referential integrity', N'Payments whose contract is missing from FactSales', 0, @n;

    /* ----------------------------- reconciliation -------------------------- */
    SELECT @a = SUM(NetSalesPrice) FROM src.SalesTransaction WHERE SaleStatus = 'Closed';
    SELECT @b = SUM(NetSalesPrice) FROM dw.FactSales WHERE IsClosed = 1;
    EXEC test.usp_Record @Run, 'Reconciliation', N'Closed revenue: src = FactSales', @a, @b;

    SELECT @a = SUM(NetSalesPrice) FROM src.SalesTransaction;
    SELECT @b = SUM(NetSalesPrice) FROM dw.FactSales;
    EXEC test.usp_Record @Run, 'Reconciliation', N'Total contract value (all statuses): src = FactSales', @a, @b;

    SELECT @a = SUM(s.NetSalesPrice - c.Cost)
    FROM src.SalesTransaction s
    CROSS APPLY (SELECT SUM(cc.ActualAmount) AS Cost FROM src.ConstructionCost cc WHERE cc.HomeID = s.HomeID) c
    WHERE s.SaleStatus = 'Closed';
    SELECT @b = SUM(GrossProfit) FROM dw.FactSales WHERE IsClosed = 1;
    EXEC test.usp_Record @Run, 'Reconciliation', N'Gross profit on closed sales: src = FactSales', @a, @b;

    SELECT @a = SUM(ISNULL(ActualAmount, 0)) FROM src.ConstructionCost;  SELECT @b = SUM(ISNULL(ActualAmount, 0)) FROM dw.FactConstructionCost;
    EXEC test.usp_Record @Run, 'Reconciliation', N'Actual construction cost: src = FactConstructionCost', @a, @b;
    SELECT @a = SUM(BudgetAmount) FROM src.ConstructionCost;              SELECT @b = SUM(BudgetAmount) FROM dw.FactConstructionCost;
    EXEC test.usp_Record @Run, 'Reconciliation', N'Budgeted construction cost: src = FactConstructionCost', @a, @b;
    SELECT @a = SUM(POAmount) FROM src.PurchaseOrder;                     SELECT @b = SUM(POAmount) FROM dw.FactPurchaseOrder;
    EXEC test.usp_Record @Run, 'Reconciliation', N'Purchase order amount: src = FactPurchaseOrder', @a, @b;
    SELECT @a = SUM(POAmount) FROM src.PurchaseOrder;                     SELECT @b = SUM(CommittedAmount) FROM dw.FactConstructionCost;
    EXEC test.usp_Record @Run, 'Reconciliation', N'PO amount = committed amount on cost lines', @a, @b;
    SELECT @a = SUM(p.Amount * t.CashFlowDirection) FROM src.CustomerPayment p JOIN src.PaymentType t ON t.PaymentTypeID = p.PaymentTypeID;
    SELECT @b = SUM(SignedAmount) FROM dw.FactPayment;
    EXEC test.usp_Record @Run, 'Reconciliation', N'Signed payment amount: src = FactPayment', @a, @b;
    SELECT @a = SUM(ExtendedPrice) FROM src.DesignSelection;              SELECT @b = SUM(ExtendedPrice) FROM dw.FactDesignSelection;
    EXEC test.usp_Record @Run, 'Reconciliation', N'Design option revenue: src = FactDesignSelection', @a, @b;

    -- value-level comparison of every column, both directions, for every table
    DECLARE t2 CURSOR LOCAL FAST_FORWARD FOR SELECT SourceTableName FROM etl.SourceTable WHERE IsActive = 1 ORDER BY LoadOrder;
    OPEN t2; FETCH NEXT FROM t2 INTO @t;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        SELECT @cols = STRING_AGG(CAST(QUOTENAME(c.name) AS nvarchar(max)), N', ') WITHIN GROUP (ORDER BY c.column_id)
        FROM sys.columns c
        WHERE c.object_id = OBJECT_ID(N'src.' + QUOTENAME(@t)) AND c.name NOT IN (N'CreatedDate', N'ModifiedDate');
        SET @sql = N'SELECT @n = (SELECT COUNT(*) FROM (SELECT ' + @cols + N' FROM src.' + QUOTENAME(@t) + N' EXCEPT SELECT ' + @cols + N' FROM ods.' + QUOTENAME(@t) + N') x)
                         + (SELECT COUNT(*) FROM (SELECT ' + @cols + N' FROM ods.' + QUOTENAME(@t) + N' EXCEPT SELECT ' + @cols + N' FROM src.' + QUOTENAME(@t) + N') y);';
        EXEC sys.sp_executesql @sql, N'@n bigint OUTPUT', @n OUTPUT;
        SET @name = CONCAT(N'Rows that differ in any column: src.', @t, N' vs ods.', @t);
        EXEC test.usp_Record @Run, 'Reconciliation', @name, 0, @n;
        FETCH NEXT FROM t2 INTO @t;
    END;
    CLOSE t2; DEALLOCATE t2;

    /* ------------------------------ SCD Type 2 ----------------------------- */
    -- one current version per member, versions contiguous, first version open from 1900
    SELECT @n = COUNT(*) FROM (SELECT CustomerID FROM dw.DimCustomer GROUP BY CustomerID HAVING SUM(CAST(IsCurrent AS int)) <> 1) x;
    EXEC test.usp_Record @Run, 'SCD Type 2', N'DimCustomer members without exactly one current version', 0, @n;
    SELECT @n = COUNT(*) FROM (SELECT EmployeeID FROM dw.DimEmployee GROUP BY EmployeeID HAVING SUM(CAST(IsCurrent AS int)) <> 1) x;
    EXEC test.usp_Record @Run, 'SCD Type 2', N'DimEmployee members without exactly one current version', 0, @n;
    SELECT @n = COUNT(*) FROM (SELECT CommunityID FROM dw.DimCommunity GROUP BY CommunityID HAVING SUM(CAST(IsCurrent AS int)) <> 1) x;
    EXEC test.usp_Record @Run, 'SCD Type 2', N'DimCommunity members without exactly one current version', 0, @n;

    SELECT @n = COUNT(*) FROM (
        SELECT EffectiveTo, LEAD(EffectiveFrom) OVER (PARTITION BY CustomerID ORDER BY EffectiveFrom) AS NextFrom FROM dw.DimCustomer
        UNION ALL
        SELECT EffectiveTo, LEAD(EffectiveFrom) OVER (PARTITION BY EmployeeID ORDER BY EffectiveFrom) FROM dw.DimEmployee
        UNION ALL
        SELECT EffectiveTo, LEAD(EffectiveFrom) OVER (PARTITION BY CommunityID ORDER BY EffectiveFrom) FROM dw.DimCommunity) v
    WHERE v.NextFrom IS NOT NULL AND v.NextFrom <> v.EffectiveTo;
    EXEC test.usp_Record @Run, 'SCD Type 2', N'Gaps or overlaps between consecutive versions', 0, @n;

    SELECT @n = COUNT(*) FROM (
        SELECT CustomerID AS ID, MIN(EffectiveFrom) AS FirstFrom, MAX(EffectiveTo) AS LastTo FROM dw.DimCustomer GROUP BY CustomerID
        UNION ALL SELECT EmployeeID, MIN(EffectiveFrom), MAX(EffectiveTo) FROM dw.DimEmployee GROUP BY EmployeeID
        UNION ALL SELECT CommunityID, MIN(EffectiveFrom), MAX(EffectiveTo) FROM dw.DimCommunity GROUP BY CommunityID) v
    WHERE v.FirstFrom <> '1900-01-01' OR v.LastTo <> '9999-12-31';
    EXEC test.usp_Record @Run, 'SCD Type 2', N'Members whose history does not span 1900-01-01 to 9999-12-31', 0, @n;

    -- each sale must point to the customer, rep and community versions valid at the end of the contract date
    SELECT @n = COUNT(*)
    FROM dw.FactSales f
    JOIN dw.DimDate d      ON d.DateKey = f.ContractDateKey
    JOIN dw.DimCustomer c  ON c.CustomerKey = f.CustomerKey
    JOIN dw.DimEmployee e  ON e.EmployeeKey = f.SalesRepKey
    JOIN dw.DimCommunity m ON m.CommunityKey = f.CommunityKey
    WHERE NOT (c.EffectiveFrom < DATEADD(DAY, 1, d.FullDate) AND c.EffectiveTo >= DATEADD(DAY, 1, d.FullDate))
       OR NOT (e.EffectiveFrom < DATEADD(DAY, 1, d.FullDate) AND e.EffectiveTo >= DATEADD(DAY, 1, d.FullDate))
       OR NOT (m.EffectiveFrom < DATEADD(DAY, 1, d.FullDate) AND m.EffectiveTo >= DATEADD(DAY, 1, d.FullDate));
    EXEC test.usp_Record @Run, 'SCD Type 2', N'Sales pointing at a dimension version not valid on the contract date', 0, @n;

    SELECT @n = COUNT(*) FROM dw.DimCustomer c JOIN ods.Customer o ON o.CustomerID = c.CustomerID
    WHERE c.IsCurrent = 1 AND EXISTS (SELECT o.AddressLine1, o.City, o.StateCode, o.ZipCode, o.BuyerType, o.Phone, o.Email
                                      EXCEPT SELECT c.AddressLine1, c.City, c.StateCode, c.ZipCode, c.BuyerType, c.Phone, c.Email);
    EXEC test.usp_Record @Run, 'SCD Type 2', N'Current customer versions that differ from the ODS', 0, @n;

    /* ----------------------------- data quality ---------------------------- */
    DECLARE @dqBatch int = (SELECT MAX(BatchID) FROM dq.InjectedIssue);
    IF @dqBatch IS NULL
        EXEC test.usp_Record @Run, 'Data quality', N'A batch with injected issues exists', 'yes', 'no',
             N'Run EXEC etl.usp_RunPipeline @LoadType = ''Full'', @InjectDataQualityIssues = 1 first.';
    ELSE
    BEGIN
        SELECT @n = COUNT(*) FROM dq.InjectedIssue WHERE BatchID = @dqBatch AND ExpectedHandling = 'Rejected';
        SELECT @m = COUNT(*) FROM dq.RejectedRecord WHERE BatchID = @dqBatch;
        EXEC test.usp_Record @Run, 'Data quality', N'Rows rejected = injected rows expected to be rejected', @n, @m;

        SELECT @n = COUNT(*) FROM dq.InjectedIssue i WHERE i.BatchID = @dqBatch AND i.ExpectedHandling = 'Rejected'
          AND NOT EXISTS (SELECT 1 FROM dq.RejectedRecord r WHERE r.BatchID = i.BatchID AND r.TableName = i.TableName AND r.StgRowID = i.StgRowID);
        EXEC test.usp_Record @Run, 'Data quality', N'Injected bad rows that were not rejected', 0, @n;

        SELECT @n = COUNT(*) FROM dq.InjectedIssue WHERE BatchID = @dqBatch AND ExpectedHandling = 'Deduplicated';
        SELECT @m = COUNT(*) FROM dq.DuplicateRecord WHERE BatchID = @dqBatch;
        EXEC test.usp_Record @Run, 'Data quality', N'Rows removed as duplicates = injected duplicates', @n, @m;

        SELECT @n = COUNT(*) FROM dq.RejectedRecord r JOIN ods.Customer c ON CAST(c.CustomerID AS nvarchar(50)) = r.BusinessKey
        WHERE r.BatchID = @dqBatch AND r.TableName = 'Customer' AND r.BusinessKey LIKE '9000%';
        EXEC test.usp_Record @Run, 'Data quality', N'Rejected synthetic customers that reached the ODS', 0, @n;
    END;

    SELECT @n = COUNT(*) FROM ods.Customer WHERE Phone IS NOT NULL AND Phone NOT LIKE '([0-9][0-9][0-9]) [0-9][0-9][0-9]-[0-9][0-9][0-9][0-9]';
    EXEC test.usp_Record @Run, 'Data quality', N'ODS customer phones not in (999) 999-9999 format', 0, @n;
    SELECT @n = COUNT(*) FROM ods.Customer WHERE Email <> LOWER(Email) COLLATE Latin1_General_CS_AS OR Email LIKE '% %';
    EXEC test.usp_Record @Run, 'Data quality', N'ODS customer emails not trimmed lower case', 0, @n;
    SELECT @n = COUNT(*) FROM ods.Customer WHERE StateCode NOT IN (SELECT StateCode FROM etl.StateLookup);
    EXEC test.usp_Record @Run, 'Data quality', N'ODS customer state codes not in the state lookup', 0, @n;
    SELECT @n = COUNT(*) FROM ods.Customer WHERE FirstName <> LTRIM(RTRIM(FirstName)) OR LastName <> LTRIM(RTRIM(LastName));
    EXEC test.usp_Record @Run, 'Data quality', N'ODS customer names with leading/trailing spaces', 0, @n;

    /* ---------------------------- business rules --------------------------- */
    -- the month-end inventory snapshot and the sales fact must agree on backlog
    DECLARE @lastSnap int = (SELECT MAX(SnapshotDateKey) FROM dw.FactInventorySnapshot);
    DECLARE @lastSnapDate date = (SELECT FullDate FROM dw.DimDate WHERE DateKey = @lastSnap);
    SELECT @n = COUNT(*) FROM dw.FactInventorySnapshot f JOIN dw.DimInventoryStatus s ON s.InventoryStatusKey = f.InventoryStatusKey
    WHERE f.SnapshotDateKey = @lastSnap AND s.InventoryStatus = 'Under Contract';
    SELECT @m = COUNT(*) FROM dw.FactSales f
    JOIN dw.DimDate c ON c.DateKey = f.ContractDateKey
    LEFT JOIN dw.DimDate a ON a.DateKey = NULLIF(f.ActualCloseDateKey, -1)
    LEFT JOIN dw.DimDate x ON x.DateKey = NULLIF(f.CancellationDateKey, -1)
    WHERE c.FullDate <= @lastSnapDate AND (a.FullDate IS NULL OR a.FullDate > @lastSnapDate) AND (x.FullDate IS NULL OR x.FullDate > @lastSnapDate);
    SET @name = CONCAT(N'Under-contract homes in snapshot ', @lastSnap, N' = backlog in FactSales');
    EXEC test.usp_Record @Run, 'Business rules', @name, @m, @n;

    SELECT @n = COUNT(*) FROM dw.FactInventorySnapshot f JOIN dw.FactSales s ON s.HomeKey = f.HomeKey AND s.IsClosed = 1
    WHERE f.SnapshotDateKey >= s.ActualCloseDateKey;
    EXEC test.usp_Record @Run, 'Business rules', N'Snapshot rows for a home on or after its closing date', 0, @n;

    SELECT @n = COUNT(*) FROM dw.FactSales WHERE IsClosed = 1 AND (HomeCost IS NULL OR GrossProfit IS NULL OR ActualCloseDateKey = -1);
    EXEC test.usp_Record @Run, 'Business rules', N'Closed sales missing cost, profit or close date', 0, @n;
    SELECT @n = COUNT(*) FROM dw.FactSales WHERE IsClosed = 0 AND (HomeCost IS NOT NULL OR GrossProfit IS NOT NULL);
    EXEC test.usp_Record @Run, 'Business rules', N'Open or cancelled sales carrying recognized profit', 0, @n;
    SELECT @n = COUNT(*) FROM dw.FactSales WHERE CAST(IsClosed AS int) + CAST(IsCancelled AS int) + CAST(IsBacklog AS int) <> 1;
    EXEC test.usp_Record @Run, 'Business rules', N'Sales not in exactly one of closed / cancelled / backlog', 0, @n;
    SELECT @n = COUNT(*) FROM dw.FactSales WHERE GrossSalesPrice - IncentiveAmount <> NetSalesPrice;
    EXEC test.usp_Record @Run, 'Business rules', N'Gross price - incentive <> net price', 0, @n;

    SELECT @n = DATEDIFF(DAY, MIN(FullDate), MAX(FullDate)) + 1, @m = COUNT(*) FROM dw.DimDate WHERE DateKey <> -1;
    EXEC test.usp_Record @Run, 'Business rules', N'DimDate has one row for every calendar day in range', @n, @m;

    UPDATE test.TestRun SET EndedAt = SYSDATETIME() WHERE TestRunID = @Run;

    SELECT Category, COUNT(*) AS Tests, SUM(CAST(Passed AS int)) AS Passed, COUNT(*) - SUM(CAST(Passed AS int)) AS Failed
    FROM test.TestResult WHERE TestRunID = @Run GROUP BY Category ORDER BY MIN(TestResultID);

    SELECT TestResultID, Category, TestName, Expected, Actual, CASE WHEN Passed = 1 THEN 'PASS' ELSE 'FAIL' END AS Result
    FROM test.TestResult WHERE TestRunID = @Run ORDER BY TestResultID;
END;
GO
