/* =============================================================================
   Script  : 08_SQL_Analytics/02_SQL_Intermediate.sql
   Purpose : Subqueries, CTEs, window functions, pivoting and APPLY on the
             project data. Mostly the warehouse (dw / rpt) from here on.
   ============================================================================= */
USE Homebuilding_Analytics;
GO
SET NOCOUNT ON;
GO

/* ------------------------------- subqueries -------------------------------- */
-- 2.01 Scalar subquery: closed sales priced more than 50% above the company average.
SELECT COUNT(*) AS PremiumSales
FROM dw.FactSales
WHERE IsClosed = 1
  AND NetSalesPrice > 1.5 * (SELECT AVG(NetSalesPrice) FROM dw.FactSales WHERE IsClosed = 1);

-- 2.02 IN with a subquery: communities in Texas divisions.
SELECT CommunityName, City
FROM dw.DimCommunity
WHERE IsCurrent = 1
  AND DivisionID IN (SELECT DivisionID FROM dw.DimDivision WHERE StateCode = 'TX')
ORDER BY CommunityName;

-- 2.03 Correlated subquery: each division's most expensive closed sale.
SELECT d.DivisionName, f.ContractNumber, f.NetSalesPrice
FROM dw.FactSales f
JOIN dw.DimDivision d ON d.DivisionKey = f.DivisionKey
WHERE f.IsClosed = 1
  AND f.NetSalesPrice = (SELECT MAX(f2.NetSalesPrice) FROM dw.FactSales f2
                         WHERE f2.DivisionKey = f.DivisionKey AND f2.IsClosed = 1)
ORDER BY f.NetSalesPrice DESC;

-- 2.04 EXISTS / NOT EXISTS: vendors that have never had a variance PO.
SELECT COUNT(*) AS VendorsWithoutVariancePOs
FROM dw.DimVendor v
WHERE v.VendorKey <> -1
  AND EXISTS     (SELECT 1 FROM dw.FactPurchaseOrder p WHERE p.VendorKey = v.VendorKey)
  AND NOT EXISTS (SELECT 1 FROM dw.FactPurchaseOrder p WHERE p.VendorKey = v.VendorKey AND p.IsVariancePO = 1);

-- 2.05 ANY / ALL: plans larger than every Townhome plan.
SELECT ModelName, Series, SquareFeet
FROM dw.DimHomeModel
WHERE SquareFeet > ALL (SELECT SquareFeet FROM dw.DimHomeModel WHERE Series = 'Townhome')
  AND Series = 'Classic';

-- 2.06 Derived table: average revenue per closing by division, only divisions above 500k.
SELECT x.DivisionName, x.Closings, x.AvgPrice
FROM (SELECT d.DivisionName, COUNT(*) AS Closings, CAST(AVG(f.NetSalesPrice) AS decimal(12,0)) AS AvgPrice
      FROM dw.FactSales f JOIN dw.DimDivision d ON d.DivisionKey = f.DivisionKey
      WHERE f.IsClosed = 1
      GROUP BY d.DivisionName) x
WHERE x.AvgPrice > 500000
ORDER BY x.AvgPrice DESC;

/* ---------------------------------- CTEs ----------------------------------- */
-- 2.07 Chained CTEs: closings per community in 2025, then the share of its division.
WITH comm AS (
    SELECT s.DivisionName, s.CommunityName, COUNT(*) AS Closings
    FROM rpt.vw_SalesDetail s
    WHERE s.IsClosed = 1 AND s.CloseDate BETWEEN '2025-01-01' AND '2025-12-31'
    GROUP BY s.DivisionName, s.CommunityName
), div AS (
    SELECT DivisionName, SUM(Closings) AS DivisionClosings FROM comm GROUP BY DivisionName
)
SELECT TOP (10) c.DivisionName, c.CommunityName, c.Closings,
       CAST(100.0 * c.Closings / d.DivisionClosings AS decimal(5,1)) AS ShareOfDivisionPct
FROM comm c JOIN div d ON d.DivisionName = c.DivisionName
ORDER BY ShareOfDivisionPct DESC;

-- 2.08 Recursive CTE: the reporting chain above one sales representative.
WITH chain AS (
    SELECT e.EmployeeID, e.ManagerEmployeeID, CONCAT(e.FirstName, ' ', e.LastName) AS Name, e.JobTitle, 0 AS Level
    FROM ods.Employee e
    WHERE e.EmployeeID = (SELECT MIN(EmployeeID) FROM ods.SalesRepresentative)
    UNION ALL
    SELECT m.EmployeeID, m.ManagerEmployeeID, CONCAT(m.FirstName, ' ', m.LastName), m.JobTitle, c.Level + 1
    FROM ods.Employee m
    JOIN chain c ON c.ManagerEmployeeID = m.EmployeeID
)
SELECT Level, Name, JobTitle FROM chain ORDER BY Level;

-- 2.09 Recursive CTE to generate dates: weeks of 2026 with no contract signed anywhere.
WITH weeks AS (
    SELECT CAST('2026-01-05' AS date) AS WeekStart          -- first Monday of 2026
    UNION ALL
    SELECT DATEADD(WEEK, 1, WeekStart) FROM weeks WHERE WeekStart < '2026-11-23'
)
SELECT w.WeekStart,
       (SELECT COUNT(*) FROM dw.FactSales f JOIN dw.DimDate d ON d.DateKey = f.ContractDateKey
        WHERE d.FullDate >= w.WeekStart AND d.FullDate < DATEADD(WEEK, 1, w.WeekStart)) AS Contracts
FROM weeks w
ORDER BY Contracts, w.WeekStart
OFFSET 0 ROWS FETCH NEXT 5 ROWS ONLY;                     -- the five slowest weeks

/* ---------------------------- window functions ----------------------------- */
-- 2.10 ROW_NUMBER / RANK / DENSE_RANK: plans ranked by 2025 closings within each series.
WITH p AS (
    SELECT s.Series, s.ModelName, COUNT(*) AS Closings
    FROM rpt.vw_SalesDetail s
    WHERE s.IsClosed = 1 AND YEAR(s.CloseDate) = 2025
    GROUP BY s.Series, s.ModelName
)
SELECT Series, ModelName, Closings,
       ROW_NUMBER() OVER (PARTITION BY Series ORDER BY Closings DESC) AS RowNum,
       RANK()       OVER (PARTITION BY Series ORDER BY Closings DESC) AS Rnk,
       DENSE_RANK() OVER (PARTITION BY Series ORDER BY Closings DESC) AS DenseRnk
FROM p
ORDER BY Series, RowNum;

-- 2.11 NTILE: split 2025 closings into price quartiles and show each range.
SELECT Quartile, COUNT(*) AS Homes, MIN(NetSalesPrice) AS FromPrice, MAX(NetSalesPrice) AS ToPrice
FROM (SELECT NetSalesPrice, NTILE(4) OVER (ORDER BY NetSalesPrice, SalesID) AS Quartile
      FROM dw.FactSales WHERE IsClosed = 1 AND ActualCloseDateKey BETWEEN 20250101 AND 20251231) x
GROUP BY Quartile ORDER BY Quartile;

-- 2.12 LAG / LEAD: month-over-month change in company net orders during 2026.
WITH m AS (
    SELECT YearMonth, SUM(NetOrders) AS NetOrders
    FROM rpt.vw_MonthlyDivisionKPIs WHERE MonthStartDate >= '2025-12-01'
    GROUP BY YearMonth
)
SELECT YearMonth, NetOrders,
       LAG(NetOrders)  OVER (ORDER BY YearMonth) AS PrevMonth,
       NetOrders - LAG(NetOrders) OVER (ORDER BY YearMonth) AS Change,
       LEAD(NetOrders) OVER (ORDER BY YearMonth) AS NextMonth
FROM m ORDER BY YearMonth;

-- 2.13 Running total and 3-month moving average of company revenue in 2025.
WITH m AS (
    SELECT YearMonth, SUM(Revenue) AS Revenue
    FROM rpt.vw_MonthlyDivisionKPIs WHERE YEAR(MonthStartDate) = 2025
    GROUP BY YearMonth
)
SELECT YearMonth,
       CAST(Revenue / 1e6 AS decimal(9,2)) AS RevenueM,
       CAST(SUM(Revenue) OVER (ORDER BY YearMonth ROWS UNBOUNDED PRECEDING) / 1e6 AS decimal(9,2)) AS YTDRevenueM,
       CAST(AVG(Revenue) OVER (ORDER BY YearMonth ROWS BETWEEN 2 PRECEDING AND CURRENT ROW) / 1e6 AS decimal(9,2)) AS Moving3MonthAvgM
FROM m ORDER BY YearMonth;

-- 2.14 FIRST_VALUE / LAST_VALUE: first and latest base price for one community's plans.
SELECT DISTINCT dm.ModelName,
       FIRST_VALUE(f.BasePrice) OVER (PARTITION BY f.HomeModelKey ORDER BY f.EffectiveDateKey) AS FirstPrice,
       LAST_VALUE(f.BasePrice)  OVER (PARTITION BY f.HomeModelKey ORDER BY f.EffectiveDateKey
                                      ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING) AS LatestPrice
FROM dw.FactPriceChange f
JOIN dw.DimHomeModel dm ON dm.HomeModelKey = f.HomeModelKey
JOIN dw.DimCommunity dc ON dc.CommunityKey = f.CommunityKey
WHERE dc.CommunityID = 1;

-- 2.15 Share of total with SUM() OVER (): each division's share of 2025 revenue.
SELECT DivisionName,
       CAST(SUM(Revenue) / 1e6 AS decimal(9,1)) AS RevenueM,
       CAST(100.0 * SUM(Revenue) / SUM(SUM(Revenue)) OVER () AS decimal(5,1)) AS SharePct
FROM rpt.vw_MonthlyDivisionKPIs
WHERE YEAR(MonthStartDate) = 2025
GROUP BY DivisionName
ORDER BY SharePct DESC;

-- 2.16 PERCENT_RANK / CUME_DIST: where does each 2025 closing sit in its division's price range?
SELECT TOP (10) s.DivisionName, s.ContractNumber, s.NetSalesPrice,
       CAST(PERCENT_RANK() OVER (PARTITION BY s.DivisionName ORDER BY s.NetSalesPrice) AS decimal(4,3)) AS PctRank,
       CAST(CUME_DIST()    OVER (PARTITION BY s.DivisionName ORDER BY s.NetSalesPrice) AS decimal(4,3)) AS CumeDist
FROM rpt.vw_SalesDetail s
WHERE s.IsClosed = 1 AND YEAR(s.CloseDate) = 2025 AND s.DivisionName = 'Houston'
ORDER BY s.NetSalesPrice DESC;

/* ------------------------- grouping extensions ----------------------------- */
-- 2.17 ROLLUP: closings by region and division with subtotals and a grand total (2026).
SELECT ISNULL(RegionName, 'All regions') AS Region,
       ISNULL(DivisionName, CASE WHEN RegionName IS NULL THEN '' ELSE 'Region total' END) AS Division,
       SUM(Closings) AS Closings
FROM rpt.vw_MonthlyDivisionKPIs
WHERE MonthStartDate >= '2026-01-01'
GROUP BY ROLLUP (RegionName, DivisionName)
ORDER BY GROUPING(RegionName), RegionName, GROUPING(DivisionName), DivisionName;

-- 2.18 GROUPING SETS: contracts by series, by sale type, and overall, in one pass.
SELECT Series, SaleType, COUNT(*) AS Contracts,
       GROUPING_ID(Series, SaleType) AS GroupingLevel
FROM rpt.vw_SalesDetail
GROUP BY GROUPING SETS ((Series), (SaleType), ());

-- 2.19 CUBE: closed revenue by financing group and realtor involvement, all combinations.
SELECT ISNULL(FinancingGroup, '(all)') AS FinancingGroup,
       ISNULL(CASE WHEN RealtorInvolved = 1 THEN 'Realtor' WHEN RealtorInvolved = 0 THEN 'Direct' END, '(all)') AS Channel,
       CAST(SUM(NetSalesPrice) / 1e6 AS decimal(9,1)) AS RevenueM
FROM rpt.vw_SalesDetail
WHERE IsClosed = 1
GROUP BY CUBE (FinancingGroup, RealtorInvolved)
ORDER BY GROUPING(FinancingGroup), FinancingGroup, GROUPING(RealtorInvolved), RealtorInvolved;

/* ------------------------------ PIVOT / APPLY ------------------------------ */
-- 2.20 PIVOT: closings by division (rows) and year (columns).
SELECT DivisionName, [2022], [2023], [2024], [2025], [2026]
FROM (SELECT DivisionName, YEAR(MonthStartDate) AS Yr, Closings FROM rpt.vw_MonthlyDivisionKPIs) src
PIVOT (SUM(Closings) FOR Yr IN ([2022], [2023], [2024], [2025], [2026])) pvt
ORDER BY DivisionName;

-- 2.21 UNPIVOT: turn the price components of one contract into rows.
SELECT ContractNumber, Component, Amount
FROM (SELECT TOP (1) ContractNumber, BasePrice, CAST(LotPremium AS decimal(12,2)) AS LotPremium, OptionsRevenue, IncentiveAmount
      FROM dw.FactSales WHERE IsClosed = 1 ORDER BY SalesID) s   -- UNPIVOT needs one data type
UNPIVOT (Amount FOR Component IN (BasePrice, LotPremium, OptionsRevenue, IncentiveAmount)) u;

-- 2.22 CROSS APPLY with TOP: the three largest option selections on each of five homes.
SELECT h.HomeCode, x.OptionName, x.ExtendedPrice
FROM (SELECT TOP (5) HomeKey, HomeCode FROM dw.DimHome WHERE HomeKey > 0 ORDER BY HomeKey) h
CROSS APPLY (SELECT TOP (3) o.OptionName, f.ExtendedPrice
             FROM dw.FactDesignSelection f JOIN dw.DimDesignOption o ON o.OptionKey = f.OptionKey
             WHERE f.HomeKey = h.HomeKey
             ORDER BY f.ExtendedPrice DESC) x
ORDER BY h.HomeCode, x.ExtendedPrice DESC;

-- 2.23 OUTER APPLY: each open spec home with its latest status (homes without history still listed).
SELECT TOP (10) h.HomeCode, h.HomeType, st.InventoryStatus, st.StatusStartDate
FROM dw.DimHome h
OUTER APPLY (SELECT TOP (1) i.InventoryStatus, i.StatusStartDate
             FROM ods.HomeInventory i WHERE i.HomeID = h.HomeID ORDER BY i.StatusStartDate DESC) st
WHERE h.HomeType = 'Spec' AND h.ConstructionStatus <> 'Completed'
ORDER BY h.HomeCode;

/* --------------------------- strings and dates ----------------------------- */
-- 2.24 STRING_AGG: the plans each Austin community offers, as one line.
SELECT c.CommunityName,
       STRING_AGG(m.ModelName, ', ') WITHIN GROUP (ORDER BY m.ModelName) AS PlansOffered
FROM ods.CommunityHomeModel chm
JOIN ods.Community c  ON c.CommunityID = chm.CommunityID
JOIN ods.HomeModel m  ON m.HomeModelID = chm.HomeModelID
JOIN ods.Division d   ON d.DivisionID = c.DivisionID
WHERE d.DivisionCode = 'AUS' AND chm.IsActive = 1
GROUP BY c.CommunityName;

-- 2.25 Date dimension use: orders by selling season and weekday vs weekend.
SELECT d.SellingSeason, d.IsWeekend, COUNT(*) AS Contracts
FROM dw.FactSales f JOIN dw.DimDate d ON d.DateKey = f.ContractDateKey
GROUP BY d.SellingSeason, d.IsWeekend
ORDER BY d.SellingSeason, d.IsWeekend;

/* ------------------------- temp tables and variables ----------------------- */
-- 2.26 Temp table vs table variable: stage 2026 backlog once, then query it twice.
DROP TABLE IF EXISTS #backlog;
SELECT DivisionName, ContractNumber, NetSalesPrice, ScheduledCloseDate
INTO #backlog
FROM rpt.vw_SalesDetail WHERE IsBacklog = 1;

SELECT DivisionName, COUNT(*) AS Units FROM #backlog GROUP BY DivisionName ORDER BY Units DESC
OFFSET 0 ROWS FETCH NEXT 3 ROWS ONLY;

DECLARE @month TABLE (CloseMonth date PRIMARY KEY, Units int);
INSERT @month SELECT EOMONTH(ScheduledCloseDate), COUNT(*) FROM #backlog GROUP BY EOMONTH(ScheduledCloseDate);
SELECT TOP (6) * FROM @month ORDER BY CloseMonth;
DROP TABLE #backlog;
GO
