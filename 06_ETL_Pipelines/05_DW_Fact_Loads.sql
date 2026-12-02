/* =============================================================================
   Script  : 06_ETL_Pipelines/05_DW_Fact_Loads.sql
   Purpose : ODS -> fact tables.

   Which rows get processed
     Every fact load takes @SinceBatchID = the last batch that finished the whole
     pipeline successfully (0 for a full load). A fact row is rebuilt when its own
     ODS row, or an ODS row it depends on, has ODS_UpdatedBatchID > @SinceBatchID.
     Using "since the last successful run" instead of "this batch" matters after a
     failure: rows the failed batch already wrote to the ODS would otherwise never
     reach the warehouse, because the rerun finds them unchanged.

   Surrogate key lookups
     Type 1 dimensions: join on the business key.
     Type 2 dimensions: dw.fn_<Dim>KeyAsOf(id, date) returns the version that was
     current at the end of that day. Facts use the business date of the event
     (contract date for a sale, payment date for a payment, and so on).
     Anything that can't be resolved, including dates that haven't happened yet,
     gets the -1 'Unknown' member so every foreign key stays valid.

   Writing
     Each load builds #FactSource and calls etl.usp_MergeFactFromTemp, which
     inserts new rows and updates only rows whose values actually changed
     (EXISTS ... EXCEPT, which treats NULLs as equal).
   ============================================================================= */
USE Homebuilding_Analytics;
GO
SET NOCOUNT ON;
GO

/* --------------------------- lookup helpers -------------------------------- */
CREATE OR ALTER FUNCTION dw.fn_DateKey (@Date date)
RETURNS int
AS
BEGIN
    RETURN CASE WHEN @Date IS NULL THEN -1 ELSE YEAR(@Date) * 10000 + MONTH(@Date) * 100 + DAY(@Date) END;
END;
GO

-- NULL as-of date means "current version" (9999-12-30 + 1 day = the open-ended EffectiveTo).
CREATE OR ALTER FUNCTION dw.fn_CustomerKeyAsOf (@CustomerID int, @AsOfDate date)
RETURNS TABLE
AS RETURN
    SELECT d.CustomerKey
    FROM dw.DimCustomer d
    WHERE d.CustomerID = @CustomerID
      AND d.EffectiveFrom <  DATEADD(DAY, 1, ISNULL(@AsOfDate, '9999-12-30'))
      AND d.EffectiveTo   >= DATEADD(DAY, 1, ISNULL(@AsOfDate, '9999-12-30'));
GO

CREATE OR ALTER FUNCTION dw.fn_EmployeeKeyAsOf (@EmployeeID int, @AsOfDate date)
RETURNS TABLE
AS RETURN
    SELECT d.EmployeeKey
    FROM dw.DimEmployee d
    WHERE d.EmployeeID = @EmployeeID
      AND d.EffectiveFrom <  DATEADD(DAY, 1, ISNULL(@AsOfDate, '9999-12-30'))
      AND d.EffectiveTo   >= DATEADD(DAY, 1, ISNULL(@AsOfDate, '9999-12-30'));
GO

CREATE OR ALTER FUNCTION dw.fn_CommunityKeyAsOf (@CommunityID int, @AsOfDate date)
RETURNS TABLE
AS RETURN
    SELECT d.CommunityKey
    FROM dw.DimCommunity d
    WHERE d.CommunityID = @CommunityID
      AND d.EffectiveFrom <  DATEADD(DAY, 1, ISNULL(@AsOfDate, '9999-12-30'))
      AND d.EffectiveTo   >= DATEADD(DAY, 1, ISNULL(@AsOfDate, '9999-12-30'));
GO

/* --------------------------- generic merge --------------------------------- */
/* Merges the caller's #FactSource into dw.<@TargetTable> on @KeyColumn.
   Columns are matched by name; every non-audit column of the target must be
   present in #FactSource, otherwise the procedure stops rather than silently
   leaving a column out. */
CREATE OR ALTER PROCEDURE etl.usp_MergeFactFromTemp
    @BatchID int, @TargetTable sysname, @KeyColumn sysname, @Inserted int OUTPUT, @Updated int OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @TargetID int = OBJECT_ID(N'dw.' + QUOTENAME(@TargetTable)),
            @SourceID int = OBJECT_ID(N'tempdb..#FactSource');
    IF @TargetID IS NULL OR @SourceID IS NULL
        THROW 50110, 'usp_MergeFactFromTemp: target table or #FactSource not found.', 1;

    DECLARE @Missing nvarchar(max) =
        (SELECT STRING_AGG(CAST(c.name AS nvarchar(max)), N', ')
         FROM sys.columns c
         WHERE c.object_id = @TargetID AND c.name NOT LIKE N'DW[_]%'
           AND NOT EXISTS (SELECT 1 FROM tempdb.sys.columns s WHERE s.object_id = @SourceID AND s.name = c.name));
    IF @Missing IS NOT NULL
    BEGIN
        DECLARE @Msg nvarchar(2048) = CONCAT(N'#FactSource is missing column(s) for dw.', @TargetTable, N': ', @Missing);
        THROW 50111, @Msg, 1;
    END;

    DECLARE @Cols TABLE (ColumnName sysname, ColumnID int);
    INSERT @Cols SELECT c.name, c.column_id FROM sys.columns c WHERE c.object_id = @TargetID AND c.name NOT LIKE N'DW[_]%';

    DECLARE @List  nvarchar(max) = (SELECT STRING_AGG(CAST(QUOTENAME(ColumnName) AS nvarchar(max)), N', ')
                                    WITHIN GROUP (ORDER BY ColumnID) FROM @Cols),
            @SList nvarchar(max) = (SELECT STRING_AGG(CAST(N's.' + QUOTENAME(ColumnName) AS nvarchar(max)), N', ')
                                    WITHIN GROUP (ORDER BY ColumnID) FROM @Cols),
            @TList nvarchar(max) = (SELECT STRING_AGG(CAST(N't.' + QUOTENAME(ColumnName) AS nvarchar(max)), N', ')
                                    WITHIN GROUP (ORDER BY ColumnID) FROM @Cols),
            @Set   nvarchar(max) = (SELECT STRING_AGG(CAST(QUOTENAME(ColumnName) + N' = s.' + QUOTENAME(ColumnName) AS nvarchar(max)), N', ')
                                    WITHIN GROUP (ORDER BY ColumnID) FROM @Cols WHERE ColumnName <> @KeyColumn);

    DECLARE @Sql nvarchar(max) = N'
DECLARE @a TABLE (Act nvarchar(10));
MERGE dw.' + QUOTENAME(@TargetTable) + N' WITH (HOLDLOCK) AS t
USING #FactSource AS s ON t.' + QUOTENAME(@KeyColumn) + N' = s.' + QUOTENAME(@KeyColumn) + N'
WHEN MATCHED AND EXISTS (SELECT ' + @SList + N' EXCEPT SELECT ' + @TList + N') THEN
    UPDATE SET ' + @Set + N', DW_UpdatedBatchID = @BatchID, DW_UpdatedAt = SYSDATETIME()
WHEN NOT MATCHED BY TARGET THEN
    INSERT (' + @List + N', DW_InsertedBatchID, DW_UpdatedBatchID)
    VALUES (' + @SList + N', @BatchID, @BatchID)
OUTPUT $action INTO @a;
SELECT @Ins = COUNT(CASE WHEN Act = N''INSERT'' THEN 1 END), @Upd = COUNT(CASE WHEN Act = N''UPDATE'' THEN 1 END) FROM @a;';

    EXEC sys.sp_executesql @Sql, N'@BatchID int, @Ins int OUTPUT, @Upd int OUTPUT', @BatchID, @Inserted OUTPUT, @Updated OUTPUT;
END;
GO

/* ------------------------------- FactSales --------------------------------- */
CREATE OR ALTER PROCEDURE etl.usp_LoadDW_FactSales @BatchID int, @SinceBatchID int, @FailAtStep varchar(100) = NULL
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @StepRunID int, @Read int, @Ins int, @Upd int;
    EXEC etl.usp_StartStep @BatchID, 'Load FactSales', 'DW Fact', 'dw.FactSales', @StepRunID OUTPUT;
    BEGIN TRY
        -- Contracts touched since the last good run: the sale itself, its cancellation,
        -- or (for closed sales) any job-cost line, because HomeCost/GrossProfit depend on it.
        SELECT s.SalesID INTO #k FROM ods.SalesTransaction s WHERE s.ODS_UpdatedBatchID > @SinceBatchID
        UNION SELECT c.SalesID FROM ods.SalesCancellation c WHERE c.ODS_UpdatedBatchID > @SinceBatchID
        UNION SELECT s.SalesID FROM ods.SalesTransaction s
              WHERE s.SaleStatus = 'Closed'
                AND EXISTS (SELECT 1 FROM ods.ConstructionCost cc WHERE cc.HomeID = s.HomeID AND cc.ODS_UpdatedBatchID > @SinceBatchID);

        SELECT s.SalesID, s.ContractNumber,
               dw.fn_DateKey(s.ContractDate)                                   AS ContractDateKey,
               dw.fn_DateKey(s.ScheduledClosingDate)                           AS ScheduledCloseDateKey,
               dw.fn_DateKey(s.ActualClosingDate)                              AS ActualCloseDateKey,
               dw.fn_DateKey(c.CancellationDate)                               AS CancellationDateKey,
               ISNULL(cu.CustomerKey, -1)                                      AS CustomerKey,
               ISNULL(dh.HomeKey, -1)                                          AS HomeKey,
               ISNULL(dm.HomeModelKey, -1)                                     AS HomeModelKey,
               ISNULL(co.CommunityKey, -1)                                     AS CommunityKey,
               ISNULL(dd.DivisionKey, -1)                                      AS DivisionKey,
               ISNULL(rep.EmployeeKey, -1)                                     AS SalesRepKey,
               ISNULL(sp.SaleProfileKey, -1)                                   AS SaleProfileKey,
               ISNULL(cr.CancellationReasonKey, -1)                            AS CancellationReasonKey,
               s.SaleStatus, s.BasePrice, s.LotPremium,
               s.OptionsAmount                                                 AS OptionsRevenue,
               CAST(s.BasePrice + s.LotPremium + s.OptionsAmount AS decimal(12,2)) AS GrossSalesPrice,
               s.IncentiveAmount, s.NetSalesPrice, s.EarnestMoneyAmount,
               -- revenue and cost are recognized at closing, so profit is only stated for closed sales
               CAST(CASE WHEN s.SaleStatus = 'Closed' THEN jc.TotalCost END AS decimal(12,2))                     AS HomeCost,
               CAST(CASE WHEN s.SaleStatus = 'Closed' THEN s.NetSalesPrice - jc.TotalCost END AS decimal(12,2))   AS GrossProfit,
               CAST(CASE WHEN s.SaleStatus = 'Closed' THEN ROUND(s.NetSalesPrice * sr.CommissionRate, 2) END AS decimal(12,2)) AS SalesCommission,
               CAST(CASE WHEN s.SaleStatus = 'Closed'    THEN 1 ELSE 0 END AS bit) AS IsClosed,
               CAST(CASE WHEN s.SaleStatus = 'Cancelled' THEN 1 ELSE 0 END AS bit) AS IsCancelled,
               CAST(CASE WHEN s.SaleStatus = 'Pending'   THEN 1 ELSE 0 END AS bit) AS IsBacklog,
               DATEDIFF(DAY, s.ContractDate, s.ActualClosingDate)              AS DaysToClose,
               DATEDIFF(DAY, s.ContractDate, c.CancellationDate)               AS DaysToCancel
        INTO #FactSource
        FROM #k
        JOIN ods.SalesTransaction s       ON s.SalesID = #k.SalesID
        JOIN ods.Home h                   ON h.HomeID = s.HomeID
        JOIN ods.Community oc             ON oc.CommunityID = h.CommunityID
        LEFT JOIN ods.SalesCancellation c ON c.SalesID = s.SalesID
        LEFT JOIN ods.SalesRepresentative sr ON sr.EmployeeID = s.SalesRepEmployeeID
        OUTER APPLY (SELECT SUM(cc.ActualAmount) AS TotalCost FROM ods.ConstructionCost cc
                     WHERE cc.HomeID = s.HomeID AND cc.ActualAmount IS NOT NULL) jc
        OUTER APPLY dw.fn_CustomerKeyAsOf(s.CustomerID, s.ContractDate)          cu
        OUTER APPLY dw.fn_EmployeeKeyAsOf(s.SalesRepEmployeeID, s.ContractDate)  rep
        OUTER APPLY dw.fn_CommunityKeyAsOf(h.CommunityID, s.ContractDate)        co
        LEFT JOIN dw.DimHome dh       ON dh.HomeID = s.HomeID
        LEFT JOIN dw.DimHomeModel dm  ON dm.HomeModelID = h.HomeModelID
        LEFT JOIN dw.DimDivision dd   ON dd.DivisionID = oc.DivisionID
        LEFT JOIN dw.DimSaleProfile sp ON sp.SaleType = s.SaleType AND sp.FinancingType = s.FinancingType
                                      AND sp.RealtorInvolved = s.RealtorInvolved
        LEFT JOIN dw.DimCancellationReason cr ON cr.CancellationReasonID = c.CancellationReasonID;
        SET @Read = @@ROWCOUNT;

        BEGIN TRAN;
        EXEC etl.usp_MergeFactFromTemp @BatchID, 'FactSales', 'SalesID', @Ins OUTPUT, @Upd OUTPUT;
        IF @FailAtStep = 'DW:FactSales' THROW 50100, 'Simulated failure in FactSales load.', 1;
        COMMIT;
        EXEC etl.usp_EndStep @StepRunID, 'Succeeded', @RowsRead = @Read, @RowsInserted = @Ins, @RowsUpdated = @Upd;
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

/* -------------------------- FactConstructionCost --------------------------- */
CREATE OR ALTER PROCEDURE etl.usp_LoadDW_FactConstructionCost @BatchID int, @SinceBatchID int
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @StepRunID int, @Read int, @Ins int, @Upd int;
    EXEC etl.usp_StartStep @BatchID, 'Load FactConstructionCost', 'DW Fact', 'dw.FactConstructionCost', @StepRunID OUTPUT;
    BEGIN TRY
        -- cost line changed, a PO for the same home/category changed (committed amount),
        -- or the home changed (start date)
        SELECT cc.ConstructionCostID INTO #k FROM ods.ConstructionCost cc WHERE cc.ODS_UpdatedBatchID > @SinceBatchID
        UNION SELECT cc.ConstructionCostID FROM ods.ConstructionCost cc
              JOIN ods.PurchaseOrder po ON po.HomeID = cc.HomeID AND po.CostCategoryID = cc.CostCategoryID
              WHERE po.ODS_UpdatedBatchID > @SinceBatchID
        UNION SELECT cc.ConstructionCostID FROM ods.ConstructionCost cc
              JOIN ods.Home h ON h.HomeID = cc.HomeID WHERE h.ODS_UpdatedBatchID > @SinceBatchID;

        SELECT cc.ConstructionCostID,
               ISNULL(dh.HomeKey, -1)          AS HomeKey,
               ISNULL(co.CommunityKey, -1)     AS CommunityKey,
               ISNULL(dd.DivisionKey, -1)      AS DivisionKey,
               ISNULL(dm.HomeModelKey, -1)     AS HomeModelKey,
               ISNULL(dc.CostCategoryKey, -1)  AS CostCategoryKey,
               dw.fn_DateKey(h.ConstructionStartDate) AS StartDateKey,
               dw.fn_DateKey(cc.LastPostedDate)       AS LastPostedDateKey,
               cc.CostStatus, cc.BudgetAmount,
               CAST(ISNULL(po.Committed, 0) AS decimal(12,2)) AS CommittedAmount,
               cc.ActualAmount,
               -- variance is only meaningful once the category is final
               CAST(CASE WHEN cc.CostStatus = 'Final' THEN cc.ActualAmount - cc.BudgetAmount END AS decimal(12,2)) AS VarianceAmount,
               CAST(CASE WHEN cc.CostStatus = 'Final' THEN CASE WHEN cc.ActualAmount > cc.BudgetAmount THEN 1 ELSE 0 END END AS bit) AS IsOverBudget
        INTO #FactSource
        FROM #k
        JOIN ods.ConstructionCost cc ON cc.ConstructionCostID = #k.ConstructionCostID
        JOIN ods.Home h              ON h.HomeID = cc.HomeID
        JOIN ods.Community oc        ON oc.CommunityID = h.CommunityID
        OUTER APPLY (SELECT SUM(p.POAmount) AS Committed FROM ods.PurchaseOrder p
                     WHERE p.HomeID = cc.HomeID AND p.CostCategoryID = cc.CostCategoryID) po
        OUTER APPLY dw.fn_CommunityKeyAsOf(h.CommunityID, COALESCE(h.ConstructionStartDate, h.ReleaseDate)) co
        LEFT JOIN dw.DimHome dh          ON dh.HomeID = cc.HomeID
        LEFT JOIN dw.DimHomeModel dm     ON dm.HomeModelID = h.HomeModelID
        LEFT JOIN dw.DimDivision dd      ON dd.DivisionID = oc.DivisionID
        LEFT JOIN dw.DimCostCategory dc  ON dc.CostCategoryID = cc.CostCategoryID;
        SET @Read = @@ROWCOUNT;

        BEGIN TRAN;
        EXEC etl.usp_MergeFactFromTemp @BatchID, 'FactConstructionCost', 'ConstructionCostID', @Ins OUTPUT, @Upd OUTPUT;
        COMMIT;
        EXEC etl.usp_EndStep @StepRunID, 'Succeeded', @RowsRead = @Read, @RowsInserted = @Ins, @RowsUpdated = @Upd;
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

/* ---------------------------- FactPriceChange ------------------------------ */
CREATE OR ALTER PROCEDURE etl.usp_LoadDW_FactPriceChange @BatchID int, @SinceBatchID int
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @StepRunID int, @Read int, @Ins int, @Upd int;
    EXEC etl.usp_StartStep @BatchID, 'Load FactPriceChange', 'DW Fact', 'dw.FactPriceChange', @StepRunID OUTPUT;
    BEGIN TRY
        -- A new or corrected price row changes the "previous price" of the row after it,
        -- so the whole community/plan price series is recalculated.
        SELECT DISTINCT CommunityID, HomeModelID INTO #series
        FROM ods.HomePriceHistory WHERE ODS_UpdatedBatchID > @SinceBatchID;

        SELECT p.PriceHistoryID,
               ISNULL(co.CommunityKey, -1)  AS CommunityKey,
               ISNULL(dd.DivisionKey, -1)   AS DivisionKey,
               ISNULL(dm.HomeModelKey, -1)  AS HomeModelKey,
               dw.fn_DateKey(p.EffectiveDate) AS EffectiveDateKey,
               p.ChangeReason, p.BasePrice,
               p.PrevPrice                  AS PreviousBasePrice,
               CAST(p.BasePrice - p.PrevPrice AS decimal(12,2))                              AS PriceChangeAmount,
               CAST((p.BasePrice - p.PrevPrice) / NULLIF(p.PrevPrice, 0) AS decimal(9,4))   AS PriceChangePct,
               DATEDIFF(DAY, p.PrevDate, p.EffectiveDate)                                    AS DaysSincePreviousChange,
               CAST(CASE WHEN p.PrevPrice IS NULL THEN 1 ELSE 0 END AS bit)                  AS IsInitialPrice
        INTO #FactSource
        FROM (SELECT h.*,
                     LAG(h.BasePrice)     OVER (PARTITION BY h.CommunityID, h.HomeModelID ORDER BY h.EffectiveDate) AS PrevPrice,
                     LAG(h.EffectiveDate) OVER (PARTITION BY h.CommunityID, h.HomeModelID ORDER BY h.EffectiveDate) AS PrevDate
              FROM ods.HomePriceHistory h
              JOIN #series s ON s.CommunityID = h.CommunityID AND s.HomeModelID = h.HomeModelID) p
        JOIN ods.Community oc ON oc.CommunityID = p.CommunityID
        OUTER APPLY dw.fn_CommunityKeyAsOf(p.CommunityID, p.EffectiveDate) co
        LEFT JOIN dw.DimDivision dd  ON dd.DivisionID = oc.DivisionID
        LEFT JOIN dw.DimHomeModel dm ON dm.HomeModelID = p.HomeModelID;
        SET @Read = @@ROWCOUNT;

        BEGIN TRAN;
        EXEC etl.usp_MergeFactFromTemp @BatchID, 'FactPriceChange', 'PriceHistoryID', @Ins OUTPUT, @Upd OUTPUT;
        COMMIT;
        EXEC etl.usp_EndStep @StepRunID, 'Succeeded', @RowsRead = @Read, @RowsInserted = @Ins, @RowsUpdated = @Upd;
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

/* ------------------------------ FactPayment -------------------------------- */
CREATE OR ALTER PROCEDURE etl.usp_LoadDW_FactPayment @BatchID int, @SinceBatchID int
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @StepRunID int, @Read int, @Ins int, @Upd int;
    EXEC etl.usp_StartStep @BatchID, 'Load FactPayment', 'DW Fact', 'dw.FactPayment', @StepRunID OUTPUT;
    BEGIN TRY
        SELECT p.PaymentID INTO #k FROM ods.CustomerPayment p WHERE p.ODS_UpdatedBatchID > @SinceBatchID
        UNION SELECT p.PaymentID FROM ods.CustomerPayment p
              JOIN ods.SalesTransaction s ON s.SalesID = p.SalesID WHERE s.ODS_UpdatedBatchID > @SinceBatchID;

        SELECT p.PaymentID, p.PaymentReference, s.ContractNumber, p.SalesID,
               -- same buyer/community version as the contract the payment belongs to
               ISNULL(cu.CustomerKey, -1)     AS CustomerKey,
               ISNULL(co.CommunityKey, -1)    AS CommunityKey,
               ISNULL(dd.DivisionKey, -1)     AS DivisionKey,
               ISNULL(pt.PaymentTypeKey, -1)  AS PaymentTypeKey,
               dw.fn_DateKey(p.DueDate)       AS DueDateKey,
               dw.fn_DateKey(p.PaymentDate)   AS PaymentDateKey,
               p.PaymentStatus, p.PaymentMethod, p.Amount,
               CAST(p.Amount * opt.CashFlowDirection AS decimal(12,2)) AS SignedAmount,
               DATEDIFF(DAY, p.DueDate, p.PaymentDate)                AS DaysLate
        INTO #FactSource
        FROM #k
        JOIN ods.CustomerPayment p    ON p.PaymentID = #k.PaymentID
        JOIN ods.SalesTransaction s   ON s.SalesID = p.SalesID
        JOIN ods.Home h               ON h.HomeID = s.HomeID
        JOIN ods.Community oc         ON oc.CommunityID = h.CommunityID
        JOIN ods.PaymentType opt      ON opt.PaymentTypeID = p.PaymentTypeID
        OUTER APPLY dw.fn_CustomerKeyAsOf(s.CustomerID, s.ContractDate)   cu
        OUTER APPLY dw.fn_CommunityKeyAsOf(h.CommunityID, s.ContractDate) co
        LEFT JOIN dw.DimDivision dd    ON dd.DivisionID = oc.DivisionID
        LEFT JOIN dw.DimPaymentType pt ON pt.PaymentTypeID = p.PaymentTypeID;
        SET @Read = @@ROWCOUNT;

        BEGIN TRAN;
        EXEC etl.usp_MergeFactFromTemp @BatchID, 'FactPayment', 'PaymentID', @Ins OUTPUT, @Upd OUTPUT;
        COMMIT;
        EXEC etl.usp_EndStep @StepRunID, 'Succeeded', @RowsRead = @Read, @RowsInserted = @Ins, @RowsUpdated = @Upd;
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

/* --------------------------- FactPurchaseOrder ----------------------------- */
CREATE OR ALTER PROCEDURE etl.usp_LoadDW_FactPurchaseOrder @BatchID int, @SinceBatchID int
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @StepRunID int, @Read int, @Ins int, @Upd int;
    EXEC etl.usp_StartStep @BatchID, 'Load FactPurchaseOrder', 'DW Fact', 'dw.FactPurchaseOrder', @StepRunID OUTPUT;
    BEGIN TRY
        SELECT po.POID INTO #k FROM ods.PurchaseOrder po WHERE po.ODS_UpdatedBatchID > @SinceBatchID;

        SELECT po.POID, po.PONumber,
               ISNULL(dh.HomeKey, -1)          AS HomeKey,
               ISNULL(dv.VendorKey, -1)        AS VendorKey,
               ISNULL(dc.CostCategoryKey, -1)  AS CostCategoryKey,
               ISNULL(co.CommunityKey, -1)     AS CommunityKey,
               ISNULL(dd.DivisionKey, -1)      AS DivisionKey,
               dw.fn_DateKey(po.IssueDate)               AS IssueDateKey,
               dw.fn_DateKey(po.ScheduledCompletionDate) AS ScheduledCompletionDateKey,
               dw.fn_DateKey(po.ActualCompletionDate)    AS ActualCompletionDateKey,
               po.POType, po.VarianceReason, po.POStatus, po.POAmount,
               CAST(CASE WHEN po.POType = 'Variance' THEN 1 ELSE 0 END AS bit)            AS IsVariancePO,
               DATEDIFF(DAY, po.ScheduledCompletionDate, po.ActualCompletionDate)        AS CompletionDaysLate,
               CAST(CASE WHEN po.ActualCompletionDate IS NULL THEN NULL
                         WHEN po.ActualCompletionDate <= po.ScheduledCompletionDate THEN 1 ELSE 0 END AS bit) AS IsOnTime
        INTO #FactSource
        FROM #k
        JOIN ods.PurchaseOrder po ON po.POID = #k.POID
        JOIN ods.Home h           ON h.HomeID = po.HomeID
        JOIN ods.Community oc     ON oc.CommunityID = h.CommunityID
        OUTER APPLY dw.fn_CommunityKeyAsOf(h.CommunityID, po.IssueDate) co
        LEFT JOIN dw.DimHome dh         ON dh.HomeID = po.HomeID
        LEFT JOIN dw.DimVendor dv       ON dv.VendorID = po.VendorID
        LEFT JOIN dw.DimCostCategory dc ON dc.CostCategoryID = po.CostCategoryID
        LEFT JOIN dw.DimDivision dd     ON dd.DivisionID = oc.DivisionID;
        SET @Read = @@ROWCOUNT;

        BEGIN TRAN;
        EXEC etl.usp_MergeFactFromTemp @BatchID, 'FactPurchaseOrder', 'POID', @Ins OUTPUT, @Upd OUTPUT;
        COMMIT;
        EXEC etl.usp_EndStep @StepRunID, 'Succeeded', @RowsRead = @Read, @RowsInserted = @Ins, @RowsUpdated = @Upd;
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

/* ------------------------ FactConstructionMilestone ------------------------ */
CREATE OR ALTER PROCEDURE etl.usp_LoadDW_FactConstructionMilestone @BatchID int, @SinceBatchID int
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @StepRunID int, @Read int, @Ins int, @Upd int;
    EXEC etl.usp_StartStep @BatchID, 'Load FactConstructionMilestone', 'DW Fact', 'dw.FactConstructionMilestone', @StepRunID OUTPUT;
    BEGIN TRY
        SELECT m.MilestoneID INTO #k FROM ods.ConstructionMilestone m WHERE m.ODS_UpdatedBatchID > @SinceBatchID
        UNION SELECT m.MilestoneID FROM ods.ConstructionMilestone m
              WHERE EXISTS (SELECT 1 FROM ods.PurchaseOrder po WHERE po.HomeID = m.HomeID AND po.ODS_UpdatedBatchID > @SinceBatchID);

        SELECT m.MilestoneID,
               ISNULL(dh.HomeKey, -1)           AS HomeKey,
               ISNULL(dt.MilestoneTypeKey, -1)  AS MilestoneTypeKey,
               ISNULL(co.CommunityKey, -1)      AS CommunityKey,
               ISNULL(dd.DivisionKey, -1)       AS DivisionKey,
               ISNULL(dm.HomeModelKey, -1)      AS HomeModelKey,
               ISNULL(dv.VendorKey, -1)         AS VendorKey,
               dw.fn_DateKey(m.PlannedDate)     AS PlannedDateKey,
               dw.fn_DateKey(m.ActualDate)      AS ActualDateKey,
               m.DelayDays, m.DelayReason,
               CAST(CASE WHEN m.ActualDate IS NOT NULL THEN 1 ELSE 0 END AS bit) AS IsCompleted,
               CAST(CASE WHEN m.ActualDate IS NULL THEN NULL
                         WHEN m.ActualDate > m.PlannedDate THEN 1 ELSE 0 END AS bit) AS IsLate
        INTO #FactSource
        FROM #k
        JOIN ods.ConstructionMilestone m ON m.MilestoneID = #k.MilestoneID
        JOIN ods.MilestoneType mt        ON mt.MilestoneTypeID = m.MilestoneTypeID
        JOIN ods.Home h                  ON h.HomeID = m.HomeID
        JOIN ods.Community oc            ON oc.CommunityID = h.CommunityID
        -- the trade responsible for a milestone = vendor on the original PO for the related cost category
        OUTER APPLY (SELECT TOP (1) po.VendorID FROM ods.PurchaseOrder po
                     WHERE po.HomeID = m.HomeID AND po.CostCategoryID = mt.RelatedCostCategoryID AND po.POType = 'Original'
                     ORDER BY po.POID) v
        OUTER APPLY dw.fn_CommunityKeyAsOf(h.CommunityID, m.PlannedDate) co
        LEFT JOIN dw.DimHome dh          ON dh.HomeID = m.HomeID
        LEFT JOIN dw.DimMilestoneType dt ON dt.MilestoneTypeID = m.MilestoneTypeID
        LEFT JOIN dw.DimHomeModel dm     ON dm.HomeModelID = h.HomeModelID
        LEFT JOIN dw.DimDivision dd      ON dd.DivisionID = oc.DivisionID
        LEFT JOIN dw.DimVendor dv        ON dv.VendorID = v.VendorID;
        SET @Read = @@ROWCOUNT;

        BEGIN TRAN;
        EXEC etl.usp_MergeFactFromTemp @BatchID, 'FactConstructionMilestone', 'MilestoneID', @Ins OUTPUT, @Upd OUTPUT;
        COMMIT;
        EXEC etl.usp_EndStep @StepRunID, 'Succeeded', @RowsRead = @Read, @RowsInserted = @Ins, @RowsUpdated = @Upd;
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

/* --------------------------- FactDesignSelection --------------------------- */
CREATE OR ALTER PROCEDURE etl.usp_LoadDW_FactDesignSelection @BatchID int, @SinceBatchID int
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @StepRunID int, @Read int, @Ins int, @Upd int;
    EXEC etl.usp_StartStep @BatchID, 'Load FactDesignSelection', 'DW Fact', 'dw.FactDesignSelection', @StepRunID OUTPUT;
    BEGIN TRY
        SELECT d.SelectionID INTO #k FROM ods.DesignSelection d WHERE d.ODS_UpdatedBatchID > @SinceBatchID
        UNION SELECT d.SelectionID FROM ods.DesignSelection d
              JOIN ods.SalesTransaction s ON s.SalesID = d.SalesID WHERE s.ODS_UpdatedBatchID > @SinceBatchID;

        SELECT d.SelectionID,
               ISNULL(dh.HomeKey, -1)       AS HomeKey,
               ISNULL(o.OptionKey, -1)      AS OptionKey,
               ISNULL(co.CommunityKey, -1)  AS CommunityKey,
               ISNULL(dd.DivisionKey, -1)   AS DivisionKey,
               ISNULL(dm.HomeModelKey, -1)  AS HomeModelKey,
               ISNULL(cu.CustomerKey, -1)   AS CustomerKey,      -- -1 for builder-selected options on spec/model homes
               dw.fn_DateKey(d.SelectionDate) AS SelectionDateKey,
               s.ContractNumber, d.SelectedBy, d.IsChangeOrder, d.Quantity, d.UnitPrice, d.ExtendedPrice, d.ExtendedCost,
               CAST(d.ExtendedPrice - d.ExtendedCost AS decimal(12,2)) AS OptionMargin
        INTO #FactSource
        FROM #k
        JOIN ods.DesignSelection d       ON d.SelectionID = #k.SelectionID
        JOIN ods.Home h                  ON h.HomeID = d.HomeID
        JOIN ods.Community oc            ON oc.CommunityID = h.CommunityID
        LEFT JOIN ods.SalesTransaction s ON s.SalesID = d.SalesID
        OUTER APPLY dw.fn_CustomerKeyAsOf(s.CustomerID, s.ContractDate) cu
        OUTER APPLY dw.fn_CommunityKeyAsOf(h.CommunityID, d.SelectionDate) co
        LEFT JOIN dw.DimHome dh          ON dh.HomeID = d.HomeID
        LEFT JOIN dw.DimDesignOption o   ON o.OptionID = d.OptionID
        LEFT JOIN dw.DimHomeModel dm     ON dm.HomeModelID = h.HomeModelID
        LEFT JOIN dw.DimDivision dd      ON dd.DivisionID = oc.DivisionID;
        SET @Read = @@ROWCOUNT;

        BEGIN TRAN;
        EXEC etl.usp_MergeFactFromTemp @BatchID, 'FactDesignSelection', 'SelectionID', @Ins OUTPUT, @Upd OUTPUT;
        COMMIT;
        EXEC etl.usp_EndStep @StepRunID, 'Succeeded', @RowsRead = @Read, @RowsInserted = @Ins, @RowsUpdated = @Upd;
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

/* ------------------------- FactInventorySnapshot --------------------------- */
/* Periodic snapshot: one row per home per completed month-end while the home is
   not closed. Snapshots are only taken for month-ends on or before the latest
   business date in the ODS, so a December run doesn't invent a December 31 row.
   On incremental runs, month-ends from the earliest changed status interval
   onward are deleted and rebuilt; older months are history and stay as they are. */
CREATE OR ALTER PROCEDURE etl.usp_LoadDW_FactInventorySnapshot @BatchID int, @SinceBatchID int
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @StepRunID int, @Ins int, @Del int, @FromMonthEnd date, @AsOfDate date, @ToMonthEnd date;
    EXEC etl.usp_StartStep @BatchID, 'Load FactInventorySnapshot', 'DW Fact', 'dw.FactInventorySnapshot', @StepRunID OUTPUT;
    BEGIN TRY
        SELECT @AsOfDate = MAX(d) FROM (SELECT MAX(StatusStartDate) FROM ods.HomeInventory
                                        UNION ALL SELECT MAX(ContractDate) FROM ods.SalesTransaction
                                        UNION ALL SELECT MAX(ActualClosingDate) FROM ods.SalesTransaction WHERE ActualClosingDate IS NOT NULL) x(d);
        SET @ToMonthEnd = CASE WHEN @AsOfDate = EOMONTH(@AsOfDate) THEN @AsOfDate ELSE EOMONTH(@AsOfDate, -1) END;

        SELECT @FromMonthEnd = EOMONTH(MIN(StatusStartDate))
        FROM ods.HomeInventory WHERE ODS_UpdatedBatchID > @SinceBatchID;

        IF @FromMonthEnd IS NULL OR @FromMonthEnd > @ToMonthEnd
        BEGIN
            EXEC etl.usp_EndStep @StepRunID, 'Succeeded', @RowsInserted = 0, @RowsDeleted = 0,
                 @Message = N'No status changes affecting a completed month-end.';
            RETURN;
        END;

        SELECT d.DateKey AS SnapshotDateKey, d.FullDate AS MonthEnd
        INTO #m
        FROM dw.DimDate d
        WHERE d.IsMonthEnd = 1 AND d.FullDate BETWEEN @FromMonthEnd AND @ToMonthEnd;

        BEGIN TRAN;
        DELETE dw.FactInventorySnapshot WHERE SnapshotDateKey >= dw.fn_DateKey(@FromMonthEnd);
        SET @Del = @@ROWCOUNT;

        INSERT dw.FactInventorySnapshot (SnapshotDateKey, HomeKey, CommunityKey, DivisionKey, HomeModelKey, InventoryStatusKey,
                                         ListPrice, DaysInStatus, DaysSinceCompletion, IsUnsold, IsCompletedUnsold, HomeCount,
                                         DW_InsertedBatchID)
        SELECT m.SnapshotDateKey,
               ISNULL(dh.HomeKey, -1), ISNULL(co.CommunityKey, -1), ISNULL(dd.DivisionKey, -1), ISNULL(dm.HomeModelKey, -1),
               ISNULL(st.InventoryStatusKey, -1),
               i.ListPrice,
               DATEDIFF(DAY, i.StatusStartDate, m.MonthEnd),
               CASE WHEN h.ActualCompletionDate <= m.MonthEnd THEN DATEDIFF(DAY, h.ActualCompletionDate, m.MonthEnd) END,
               ISNULL(st.IsUnsold, 0),
               CAST(CASE WHEN i.InventoryStatus = 'Spec - Completed' THEN 1 ELSE 0 END AS bit),
               1, @BatchID
        FROM #m m
        -- status intervals are [StatusStartDate, StatusEndDate)
        JOIN ods.HomeInventory i ON i.StatusStartDate <= m.MonthEnd
                                AND (i.StatusEndDate IS NULL OR i.StatusEndDate > m.MonthEnd)
                                AND i.InventoryStatus <> 'Closed'
        JOIN ods.Home h       ON h.HomeID = i.HomeID
        JOIN ods.Community oc ON oc.CommunityID = h.CommunityID
        OUTER APPLY dw.fn_CommunityKeyAsOf(h.CommunityID, m.MonthEnd) co
        LEFT JOIN dw.DimHome dh            ON dh.HomeID = i.HomeID
        LEFT JOIN dw.DimDivision dd        ON dd.DivisionID = oc.DivisionID
        LEFT JOIN dw.DimHomeModel dm       ON dm.HomeModelID = h.HomeModelID
        LEFT JOIN dw.DimInventoryStatus st ON st.InventoryStatus = i.InventoryStatus;
        SET @Ins = @@ROWCOUNT;
        COMMIT;

        EXEC etl.usp_EndStep @StepRunID, 'Succeeded', @RowsInserted = @Ins, @RowsDeleted = @Del;
        UPDATE etl.StepRun SET Message = CONCAT('Rebuilt month-ends ', @FromMonthEnd, ' to ', @ToMonthEnd) WHERE StepRunID = @StepRunID;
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

CREATE OR ALTER PROCEDURE etl.usp_LoadDW_Facts @BatchID int, @SinceBatchID int, @FailAtStep varchar(100) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    EXEC etl.usp_LoadDW_FactSales                 @BatchID, @SinceBatchID, @FailAtStep;
    EXEC etl.usp_LoadDW_FactConstructionCost      @BatchID, @SinceBatchID;
    EXEC etl.usp_LoadDW_FactPriceChange           @BatchID, @SinceBatchID;
    EXEC etl.usp_LoadDW_FactPayment               @BatchID, @SinceBatchID;
    EXEC etl.usp_LoadDW_FactPurchaseOrder         @BatchID, @SinceBatchID;
    EXEC etl.usp_LoadDW_FactConstructionMilestone @BatchID, @SinceBatchID;
    EXEC etl.usp_LoadDW_FactDesignSelection       @BatchID, @SinceBatchID;
    EXEC etl.usp_LoadDW_FactInventorySnapshot     @BatchID, @SinceBatchID;
END;
GO
