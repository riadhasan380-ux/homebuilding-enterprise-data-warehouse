/* =============================================================================
   Script  : 08_SQL_Analytics/03_SQL_Advanced.sql
   Purpose : Patterns that come up in real data work: gaps and islands, cohort
             and funnel analysis, statistics in SQL, dynamic SQL, JSON,
             programmable objects with error handling, and point-in-time
             (SCD Type 2) queries.
   ============================================================================= */
USE Homebuilding_Analytics;
GO
SET NOCOUNT ON;
GO

/* -------------------------- gaps and islands ------------------------------- */
-- 3.01 Longest streak of consecutive months in which each division grew net orders
--      year over year. Months where the condition holds get a group id from the
--      difference between two row numbers; each group is one streak.
WITH m AS (
    SELECT DivisionName, MonthStartDate, NetOrders,
           LAG(NetOrders, 12) OVER (PARTITION BY DivisionName ORDER BY MonthStartDate) AS NetOrdersLastYear
    FROM rpt.vw_MonthlyDivisionKPIs
), flagged AS (
    SELECT *, ROW_NUMBER() OVER (PARTITION BY DivisionName ORDER BY MonthStartDate)
            - ROW_NUMBER() OVER (PARTITION BY DivisionName, CASE WHEN NetOrders > NetOrdersLastYear THEN 1 ELSE 0 END
                                 ORDER BY MonthStartDate) AS grp
    FROM m WHERE NetOrdersLastYear IS NOT NULL
), streaks AS (
    SELECT DivisionName, MIN(MonthStartDate) AS StreakStart, MAX(MonthStartDate) AS StreakEnd, COUNT(*) AS Months
    FROM flagged WHERE NetOrders > NetOrdersLastYear
    GROUP BY DivisionName, grp
)
SELECT TOP (5) DivisionName, StreakStart, StreakEnd, Months
FROM streaks ORDER BY Months DESC, DivisionName;

-- 3.02 Islands in the inventory history: how many separate stretches was each home
--      on the market (unsold) - e.g. listed, sold, cancelled, listed again?
WITH s AS (
    SELECT i.HomeID, i.StatusStartDate, CASE WHEN i.InventoryStatus IN ('Available Lot','Spec - Under Construction','Spec - Completed') THEN 1 ELSE 0 END AS IsUnsold,
           ROW_NUMBER() OVER (PARTITION BY i.HomeID ORDER BY i.StatusStartDate) AS rn
    FROM ods.HomeInventory i
), g AS (
    SELECT HomeID, IsUnsold, rn - ROW_NUMBER() OVER (PARTITION BY HomeID, IsUnsold ORDER BY StatusStartDate) AS grp
    FROM s
)
SELECT TimesOnMarket, COUNT(*) AS Homes
FROM (SELECT HomeID, COUNT(DISTINCT grp) AS TimesOnMarket FROM g WHERE IsUnsold = 1 GROUP BY HomeID) x
GROUP BY TimesOnMarket ORDER BY TimesOnMarket;

/* ------------------------- cohorts and funnels ----------------------------- */
-- 3.03 Contract cohorts: of contracts signed each quarter of 2025, what share had closed,
--      cancelled or was still open 90, 180 and 365 days later (or by 2026-11-30)?
WITH c AS (
    SELECT s.ContractDate, DATEFROMPARTS(YEAR(s.ContractDate), (DATEPART(QUARTER, s.ContractDate) - 1) * 3 + 1, 1) AS CohortQuarter,
           s.CloseDate, s.CancellationDate
    FROM rpt.vw_SalesDetail s
    WHERE s.ContractDate BETWEEN '2025-01-01' AND '2025-12-31'
)
SELECT CohortQuarter, COUNT(*) AS Contracts,
       CAST(100.0 * AVG(CASE WHEN CloseDate <= DATEADD(DAY, 90,  ContractDate) THEN 1.0 ELSE 0 END) AS decimal(5,1)) AS ClosedBy90Pct,
       CAST(100.0 * AVG(CASE WHEN CloseDate <= DATEADD(DAY, 180, ContractDate) THEN 1.0 ELSE 0 END) AS decimal(5,1)) AS ClosedBy180Pct,
       CAST(100.0 * AVG(CASE WHEN CloseDate <= DATEADD(DAY, 365, ContractDate) THEN 1.0 ELSE 0 END) AS decimal(5,1)) AS ClosedBy365Pct,
       CAST(100.0 * AVG(CASE WHEN CancellationDate IS NOT NULL THEN 1.0 ELSE 0 END) AS decimal(5,1))                 AS CancelledPct
FROM c GROUP BY CohortQuarter ORDER BY CohortQuarter;

-- 3.04 Lot-to-close funnel for homes released in 2025: released -> started -> sold -> closed.
SELECT COUNT(*)                                                          AS Released,
       SUM(CASE WHEN h.ConstructionStartDate IS NOT NULL THEN 1 ELSE 0 END) AS Started,
       SUM(CASE WHEN s.HomeKey IS NOT NULL THEN 1 ELSE 0 END)            AS SoldLive,
       SUM(CASE WHEN s.IsClosed = 1 THEN 1 ELSE 0 END)                   AS Closed
FROM dw.DimHome h
LEFT JOIN dw.FactSales s ON s.HomeKey = h.HomeKey AND s.SaleStatus IN ('Pending', 'Closed')
WHERE h.ReleaseDate BETWEEN '2025-01-01' AND '2025-12-31' AND h.HomeType <> 'Model';

/* ------------------------------- statistics -------------------------------- */
-- 3.05 Median and interquartile range of build days by series (PERCENTILE_CONT).
SELECT DISTINCT m.Series,
       PERCENTILE_CONT(0.25) WITHIN GROUP (ORDER BY h.BuildDays) OVER (PARTITION BY m.Series) AS P25,
       PERCENTILE_CONT(0.50) WITHIN GROUP (ORDER BY h.BuildDays) OVER (PARTITION BY m.Series) AS Median,
       PERCENTILE_CONT(0.75) WITHIN GROUP (ORDER BY h.BuildDays) OVER (PARTITION BY m.Series) AS P75
FROM rpt.vw_Home h
JOIN dw.DimHome dh ON dh.HomeKey = h.HomeKey
JOIN dw.DimHomeModel m ON m.HomeModelID = dh.HomeModelID
WHERE h.BuildDays IS NOT NULL
ORDER BY Median;

-- 3.06 Correlation (Pearson r) between incentive % and gross margin % on closed sales,
--      computed with plain aggregates.
WITH x AS (
    SELECT CAST(IncentiveAmount / GrossSalesPrice AS float) AS a, CAST(GrossProfit / NetSalesPrice AS float) AS b
    FROM dw.FactSales WHERE IsClosed = 1
)
SELECT COUNT(*) AS n,
       (COUNT(*) * SUM(a * b) - SUM(a) * SUM(b))
       / (SQRT(COUNT(*) * SUM(a * a) - SQUARE(SUM(a))) * SQRT(COUNT(*) * SUM(b * b) - SQUARE(SUM(b)))) AS PearsonR
FROM x;

-- 3.07 Simple linear trend: least-squares slope of monthly company revenue over 2023-2025
--      (dollars per month).
WITH m AS (
    SELECT ROW_NUMBER() OVER (ORDER BY YearMonth) AS t, SUM(Revenue) AS y
    FROM rpt.vw_MonthlyDivisionKPIs WHERE YEAR(MonthStartDate) BETWEEN 2023 AND 2025
    GROUP BY YearMonth
)
SELECT CAST((COUNT(*) * SUM(t * y) - SUM(t) * SUM(y)) / (COUNT(*) * SUM(t * t) - SQUARE(SUM(t))) AS decimal(14,0)) AS SlopePerMonth
FROM (SELECT CAST(t AS float) AS t, CAST(y AS float) AS y FROM m) z;

-- 3.08 Pareto (ABC) analysis: how few vendors make up 80% of 2025 spend?
WITH v AS (
    SELECT VendorKey, SUM(POAmount) AS Spend
    FROM dw.FactPurchaseOrder WHERE IssueDateKey BETWEEN 20250101 AND 20251231
    GROUP BY VendorKey
), c AS (
    SELECT VendorKey, Spend,
           SUM(Spend) OVER (ORDER BY Spend DESC ROWS UNBOUNDED PRECEDING) / SUM(Spend) OVER () AS CumShare
    FROM v
)
SELECT CASE WHEN CumShare <= 0.80 THEN 'A (first 80%)' WHEN CumShare <= 0.95 THEN 'B (next 15%)' ELSE 'C (last 5%)' END AS Class,
       COUNT(*) AS Vendors, CAST(SUM(Spend) / 1e6 AS decimal(9,1)) AS SpendM
FROM c
GROUP BY CASE WHEN CumShare <= 0.80 THEN 'A (first 80%)' WHEN CumShare <= 0.95 THEN 'B (next 15%)' ELSE 'C (last 5%)' END
ORDER BY Class;

-- 3.09 Market basket: option pairs most often chosen together by the same buyer.
WITH sel AS (
    SELECT DISTINCT f.ContractNumber, f.OptionKey
    FROM dw.FactDesignSelection f WHERE f.SelectedBy = 'Buyer'
)
SELECT TOP (10) o1.OptionName AS OptionA, o2.OptionName AS OptionB, COUNT(*) AS ContractsWithBoth
FROM sel a
JOIN sel b ON b.ContractNumber = a.ContractNumber AND b.OptionKey > a.OptionKey
JOIN dw.DimDesignOption o1 ON o1.OptionKey = a.OptionKey
JOIN dw.DimDesignOption o2 ON o2.OptionKey = b.OptionKey
GROUP BY o1.OptionName, o2.OptionName
ORDER BY ContractsWithBoth DESC;

/* -------------------------- point-in-time (SCD2) --------------------------- */
-- 3.10 What did a customer's record look like on a given date? Uses the same lookup
--      function the fact loads use. (Pick any customer with history.)
DECLARE @cust int = (SELECT TOP (1) CustomerID FROM dw.DimCustomer GROUP BY CustomerID HAVING COUNT(*) > 1 ORDER BY CustomerID);
SELECT 'As of 2026-06-30' AS AsOf, c.FullName, c.AddressLine1, c.City
FROM dw.fn_CustomerKeyAsOf(@cust, '2026-06-30') k JOIN dw.DimCustomer c ON c.CustomerKey = k.CustomerKey
UNION ALL
SELECT 'Current', c.FullName, c.AddressLine1, c.City
FROM dw.fn_CustomerKeyAsOf(@cust, NULL) k JOIN dw.DimCustomer c ON c.CustomerKey = k.CustomerKey;

-- 3.11 Sales by the division the rep was in at the time vs the rep's division today.
SELECT hist.DivisionName AS DivisionAtSale, cur.DivisionName AS DivisionToday, COUNT(*) AS Contracts
FROM dw.FactSales f
JOIN dw.DimEmployee hist ON hist.EmployeeKey = f.SalesRepKey
JOIN dw.DimEmployee cur  ON cur.EmployeeID = hist.EmployeeID AND cur.IsCurrent = 1
WHERE hist.DivisionName <> cur.DivisionName
GROUP BY hist.DivisionName, cur.DivisionName;

/* ------------------------------ dynamic SQL -------------------------------- */
-- 3.12 Dynamic PIVOT: one column per year, whatever years exist in the data.
DECLARE @cols nvarchar(max), @sql nvarchar(max);
SELECT @cols = STRING_AGG(QUOTENAME(Yr), ', ') WITHIN GROUP (ORDER BY Yr)
FROM (SELECT DISTINCT YearNumber AS Yr FROM dw.DimDate d JOIN dw.FactSales f ON f.ContractDateKey = d.DateKey) y;
SET @sql = N'SELECT Series, ' + @cols + N'
FROM (SELECT m.Series, d.YearNumber AS Yr FROM dw.FactSales f
      JOIN dw.DimDate d ON d.DateKey = f.ContractDateKey JOIN dw.DimHomeModel m ON m.HomeModelKey = f.HomeModelKey) s
PIVOT (COUNT(Yr) FOR Yr IN (' + @cols + N')) p ORDER BY Series;';
EXEC sys.sp_executesql @sql;

-- 3.13 Parameterized dynamic SQL (not string-built values): row count for a table name
--      that comes from metadata, with the name validated by QUOTENAME/OBJECT_ID.
DECLARE @t sysname = N'FactSales', @n int;
IF OBJECT_ID(N'dw.' + QUOTENAME(@t)) IS NOT NULL
BEGIN
    SET @sql = N'SELECT @n = COUNT(*) FROM dw.' + QUOTENAME(@t) + N' WHERE ContractDateKey >= @fromKey;';
    EXEC sys.sp_executesql @sql, N'@fromKey int, @n int OUTPUT', @fromKey = 20260101, @n = @n OUTPUT;
    SELECT @t AS TableName, @n AS RowsSince2026;
END;
GO

/* ---------------------------------- JSON ----------------------------------- */
-- 3.14 FOR JSON: one contract as a nested JSON document (e.g. for an API).
SELECT TOP (1) f.ContractNumber, f.SaleStatus, f.NetSalesPrice,
       -- JSON_QUERY marks the nested result as JSON so it isn't escaped as a string
       JSON_QUERY((SELECT c.FullName AS name, c.City AS city FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)) AS buyer,
       (SELECT o.OptionName AS [option], d.ExtendedPrice AS price
        FROM dw.FactDesignSelection d JOIN dw.DimDesignOption o ON o.OptionKey = d.OptionKey
        WHERE d.ContractNumber = f.ContractNumber FOR JSON PATH) AS options
FROM dw.FactSales f JOIN dw.DimCustomer c ON c.CustomerKey = f.CustomerKey
WHERE f.IsClosed = 1 AND f.OptionsRevenue > 0
ORDER BY f.SalesID
FOR JSON PATH, WITHOUT_ARRAY_WRAPPER;

-- 3.15 OPENJSON: read a rejected record's raw staged values back out of the reject log.
SELECT TOP (1) r.TableName, r.RejectReason, j.[key] AS ColumnName, j.[value] AS RawValue
FROM dq.RejectedRecord r
CROSS APPLY OPENJSON(r.RawRecord) j
WHERE r.TableName = 'Customer' AND j.[key] IN ('CustomerID', 'CustomerNumber', 'Email', 'Phone', 'StateCode');
GO

/* --------------------- programmable objects & errors ----------------------- */
-- 3.16 An inline table-valued function: closings and margin for any division and date range.
CREATE OR ALTER FUNCTION rpt.fn_DivisionPerformance (@DivisionCode varchar(5), @From date, @To date)
RETURNS TABLE
AS RETURN
    SELECT d.DivisionName, COUNT(*) AS Closings, SUM(f.NetSalesPrice) AS Revenue,
           CAST(SUM(f.GrossProfit) / NULLIF(SUM(f.NetSalesPrice), 0) AS decimal(9,4)) AS GrossMarginPct
    FROM dw.FactSales f
    JOIN dw.DimDivision d ON d.DivisionKey = f.DivisionKey
    WHERE d.DivisionCode = @DivisionCode AND f.IsClosed = 1
      AND f.ActualCloseDateKey BETWEEN dw.fn_DateKey(@From) AND dw.fn_DateKey(@To)
    GROUP BY d.DivisionName;
GO
SELECT * FROM rpt.fn_DivisionPerformance('HOU', '2025-01-01', '2025-12-31');
GO

-- 3.17 A stored procedure with validation, a transaction and TRY/CATCH: record a price
--      change in the source system. Run here inside a rolled-back transaction.
CREATE OR ALTER PROCEDURE src.usp_AddPriceChange
    @CommunityID int, @HomeModelID int, @EffectiveDate date, @NewBasePrice decimal(12,2),
    @Reason varchar(30), @ApprovedBy int
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    BEGIN TRY
        IF NOT EXISTS (SELECT 1 FROM src.CommunityHomeModel WHERE CommunityID = @CommunityID AND HomeModelID = @HomeModelID AND IsActive = 1)
            THROW 50500, 'That plan is not offered in that community.', 1;
        IF @NewBasePrice = (SELECT TOP (1) BasePrice FROM src.HomePriceHistory
                            WHERE CommunityID = @CommunityID AND HomeModelID = @HomeModelID AND EffectiveDate <= @EffectiveDate
                            ORDER BY EffectiveDate DESC)
            THROW 50501, 'The new price is the same as the current price.', 1;

        BEGIN TRAN;
            DECLARE @id int = (SELECT MAX(PriceHistoryID) + 1 FROM src.HomePriceHistory WITH (UPDLOCK, HOLDLOCK));
            INSERT src.HomePriceHistory (PriceHistoryID, CommunityID, HomeModelID, EffectiveDate, BasePrice, ChangeReason, ApprovedByEmployeeID)
            VALUES (@id, @CommunityID, @HomeModelID, @EffectiveDate, @NewBasePrice, @Reason, @ApprovedBy);
        COMMIT;
        SELECT @id AS NewPriceHistoryID;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        THROW;      -- rethrow with the original number and message
    END CATCH
END;
GO
BEGIN TRAN;
    BEGIN TRY
        EXEC src.usp_AddPriceChange @CommunityID = 1, @HomeModelID = -5, @EffectiveDate = '2026-11-30',
             @NewBasePrice = 400000, @Reason = 'Market Adjustment', @ApprovedBy = 1;
    END TRY
    BEGIN CATCH
        SELECT ERROR_NUMBER() AS ErrorNumber, ERROR_MESSAGE() AS ErrorMessage;   -- expected: 50500
    END CATCH;
-- the procedure's CATCH block already rolled back the open transaction
IF @@TRANCOUNT > 0 ROLLBACK;
GO

-- 3.18 A view over the warehouse with SCHEMABINDING (base tables can't be changed under it).
CREATE OR ALTER VIEW rpt.vw_ClosingsByMonth WITH SCHEMABINDING
AS
SELECT f.ActualCloseDateKey / 100 AS YearMonthKey, f.DivisionKey,
       COUNT_BIG(*) AS Closings, SUM(f.NetSalesPrice) AS Revenue
FROM dw.FactSales f
WHERE f.IsClosed = 1
GROUP BY f.ActualCloseDateKey / 100, f.DivisionKey;
GO
SELECT TOP (3) * FROM rpt.vw_ClosingsByMonth ORDER BY YearMonthKey DESC, Revenue DESC;
-- dropped again: a schema-bound view would block the warehouse build script from
-- dropping and recreating dw.FactSales
DROP VIEW rpt.vw_ClosingsByMonth;
GO

/* --------------------------- newer T-SQL features -------------------------- */
-- 3.19 GENERATE_SERIES + DATE_BUCKET (SQL Server 2022+): contracts per two-week bucket
--      since 2026-09-28, including buckets with no contracts.
DECLARE @origin date = '2026-09-28';
SELECT DATEADD(WEEK, 2 * g.value, @origin) AS BucketStart, COUNT(s.SalesID) AS Contracts
FROM GENERATE_SERIES(0, 4) g
LEFT JOIN ods.SalesTransaction s
       ON DATE_BUCKET(WEEK, 2, s.ContractDate, @origin) = DATEADD(WEEK, 2 * g.value, @origin)
GROUP BY g.value
ORDER BY g.value;

-- 3.20 GREATEST / LEAST and IS DISTINCT FROM (SQL Server 2022+).
SELECT TOP (5) HomeCode, PlannedCompletionDate, ActualCompletionDate,
       GREATEST(PlannedCompletionDate, ActualCompletionDate) AS LaterOfPlanAndActual,
       CASE WHEN ActualCompletionDate IS DISTINCT FROM PlannedCompletionDate THEN 'differs' ELSE 'same' END AS PlanVsActual
FROM ods.Home
WHERE ActualCompletionDate IS NOT NULL
ORDER BY HomeID DESC;
GO
