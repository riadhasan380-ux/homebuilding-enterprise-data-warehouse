/* =============================================================================
   Script  : 08_SQL_Analytics/04_Business_Analysis_Queries.sql
   Purpose : 46 business questions answered from the warehouse (dw / rpt).
             Results and what they mean are written up in
             13_Documentation/Business_Insights_Report.md.

   Data is fictional and runs through 2026-11-30, so "2026" means January to
   November. Definitions used throughout:
     orders      contracts signed (ContractDate)
     closings    contracts closed (ActualCloseDate) - revenue and margin are
                 recognized here
     backlog     signed, not yet closed or cancelled
     gross margin (net sales price - total job cost) / net sales price
   ============================================================================= */
USE Homebuilding_Analytics;
GO
SET NOCOUNT ON;
GO

/* =============================== SALES ===================================== */

-- Q01. How have orders, cancellations, closings, revenue and margin trended by year?
SELECT YEAR(k.MonthStartDate)                                                   AS [Year],
       SUM(k.GrossOrders)                                                       AS GrossOrders,
       SUM(k.Cancellations)                                                     AS Cancellations,
       SUM(k.NetOrders)                                                         AS NetOrders,
       CAST(100.0 * SUM(k.Cancellations) / SUM(k.GrossOrders) AS decimal(5,1))  AS CancelRatePct,
       SUM(k.Closings)                                                          AS Closings,
       CAST(SUM(k.Revenue) / 1e6 AS decimal(9,1))                               AS RevenueM,
       CAST(SUM(k.Revenue) / NULLIF(SUM(k.Closings), 0) AS decimal(12,0))       AS AvgClosingPrice,
       CAST(100.0 * SUM(k.GrossProfit) / NULLIF(SUM(k.Revenue), 0) AS decimal(5,1)) AS GrossMarginPct
FROM rpt.vw_MonthlyDivisionKPIs k
GROUP BY YEAR(k.MonthStartDate)
ORDER BY [Year];
GO

-- Q02. Which divisions grew closings revenue from 2024 to 2025, and did margin follow?
SELECT k.RegionName, k.DivisionName,
       SUM(CASE WHEN YEAR(k.MonthStartDate) = 2024 THEN k.Closings END)  AS Closings2024,
       SUM(CASE WHEN YEAR(k.MonthStartDate) = 2025 THEN k.Closings END)  AS Closings2025,
       CAST(SUM(CASE WHEN YEAR(k.MonthStartDate) = 2025 THEN k.Revenue END) / 1e6 AS decimal(9,1)) AS Revenue2025M,
       CAST(100.0 * (SUM(CASE WHEN YEAR(k.MonthStartDate) = 2025 THEN k.Revenue END)
                   / NULLIF(SUM(CASE WHEN YEAR(k.MonthStartDate) = 2024 THEN k.Revenue END), 0) - 1) AS decimal(6,1)) AS RevenueGrowthPct,
       CAST(100.0 * SUM(CASE WHEN YEAR(k.MonthStartDate) = 2024 THEN k.GrossProfit END)
                  / NULLIF(SUM(CASE WHEN YEAR(k.MonthStartDate) = 2024 THEN k.Revenue END), 0) AS decimal(5,1)) AS GM2024Pct,
       CAST(100.0 * SUM(CASE WHEN YEAR(k.MonthStartDate) = 2025 THEN k.GrossProfit END)
                  / NULLIF(SUM(CASE WHEN YEAR(k.MonthStartDate) = 2025 THEN k.Revenue END), 0) AS decimal(5,1)) AS GM2025Pct
FROM rpt.vw_MonthlyDivisionKPIs k
WHERE YEAR(k.MonthStartDate) IN (2024, 2025)
GROUP BY k.RegionName, k.DivisionName
ORDER BY RevenueGrowthPct DESC;
GO

-- Q03. Is there a selling season? Average net orders by calendar month (full years 2021-2025),
--      indexed to the average month (100 = average).
WITH m AS (
    SELECT YEAR(MonthStartDate) AS Yr, MONTH(MonthStartDate) AS Mo, SUM(NetOrders) AS NetOrders
    FROM rpt.vw_MonthlyDivisionKPIs
    WHERE YEAR(MonthStartDate) BETWEEN 2021 AND 2025
    GROUP BY YEAR(MonthStartDate), MONTH(MonthStartDate)
)
SELECT Mo AS MonthNumber, DATENAME(MONTH, DATEFROMPARTS(2000, Mo, 1)) AS [Month],
       CAST(AVG(NetOrders * 1.0) AS decimal(7,1)) AS AvgNetOrders,
       CAST(100.0 * AVG(NetOrders * 1.0) / (SELECT AVG(NetOrders * 1.0) FROM m) AS decimal(5,0)) AS SeasonalIndex
FROM m
GROUP BY Mo
ORDER BY Mo;
GO

-- Q04. Top 10 communities by 2026 closing revenue, with margin and average price.
SELECT TOP (10) s.CommunityName, s.DivisionName, s.CommunityType,
       COUNT(*)                                                         AS Closings,
       CAST(SUM(s.NetSalesPrice) / 1e6 AS decimal(9,2))                 AS RevenueM,
       CAST(AVG(s.NetSalesPrice) AS decimal(12,0))                      AS AvgPrice,
       CAST(100.0 * SUM(s.GrossProfit) / SUM(s.NetSalesPrice) AS decimal(5,1)) AS GrossMarginPct
FROM rpt.vw_SalesDetail s
WHERE s.IsClosed = 1 AND s.CloseDate >= '2026-01-01'
GROUP BY s.CommunityName, s.DivisionName, s.CommunityType
ORDER BY RevenueM DESC;
GO

-- Q05. Sales pace: net orders per open community per month in 2026, by division.
--      A community counts as open in a month if it opened before month-end and hadn't closed out.
WITH months AS (
    SELECT MonthStartDate, MonthEndDate FROM dw.DimDate
    WHERE IsMonthEnd = 1 AND FullDate BETWEEN '2026-01-31' AND '2026-11-30'
),
open_months AS (
    SELECT c.DivisionName, COUNT(*) AS CommunityMonths
    FROM months m
    JOIN dw.DimCommunity c ON c.IsCurrent = 1 AND c.CommunityKey <> -1
                          AND c.OpenDate <= m.MonthEndDate
                          AND (c.CloseOutDate IS NULL OR c.CloseOutDate >= m.MonthStartDate)
    GROUP BY c.DivisionName
),
orders AS (
    SELECT DivisionName, SUM(NetOrders) AS NetOrders
    FROM rpt.vw_MonthlyDivisionKPIs WHERE MonthStartDate >= '2026-01-01'
    GROUP BY DivisionName
)
SELECT o.DivisionName, o.NetOrders, om.CommunityMonths,
       CAST(o.NetOrders * 1.0 / NULLIF(om.CommunityMonths, 0) AS decimal(5,2)) AS NetOrdersPerCommunityMonth
FROM orders o JOIN open_months om ON om.DivisionName = o.DivisionName
ORDER BY NetOrdersPerCommunityMonth DESC;
GO

-- Q06. Backlog at 2026-11-30 by division, and how much of it is past its scheduled closing date.
SELECT s.DivisionName,
       COUNT(*)                                                            AS BacklogUnits,
       CAST(SUM(s.NetSalesPrice) / 1e6 AS decimal(9,1))                    AS BacklogValueM,
       CAST(AVG(DATEDIFF(DAY, s.ContractDate, '2026-11-30') * 1.0) AS decimal(6,0)) AS AvgDaysInBacklog,
       SUM(CASE WHEN s.ScheduledCloseDate < '2026-11-30' THEN 1 ELSE 0 END) AS PastScheduledClose,
       SUM(CASE WHEN s.ScheduledCloseDate BETWEEN '2026-12-01' AND '2027-02-28' THEN 1 ELSE 0 END) AS ScheduledNext90Days
FROM rpt.vw_SalesDetail s
WHERE s.IsBacklog = 1
GROUP BY s.DivisionName
ORDER BY BacklogValueM DESC;
GO

-- Q07. Sales rep leaderboard for 2026 closings against a pro-rated (11/12) annual unit quota.
--      Sales are attributed to the rep, whatever version of the rep record they point at.
--      Division is the one the rep belonged to when the contract was signed (SCD Type 2),
--      so a rep who transferred keeps their results with the old team.
WITH rep_sales AS (
    SELECT e.EmployeeID, e.DivisionName, COUNT(*) AS Closings, SUM(f.NetSalesPrice) AS Revenue
    FROM dw.FactSales f
    JOIN dw.DimEmployee e ON e.EmployeeKey = f.SalesRepKey
    WHERE f.IsClosed = 1 AND f.ActualCloseDateKey BETWEEN 20260101 AND 20261130
    GROUP BY e.EmployeeID, e.DivisionName
)
SELECT TOP (15) cur.FullName AS SalesRep, r.DivisionName AS DivisionWhenSold, cur.DivisionName AS CurrentDivision, r.Closings,
       CAST(r.Revenue / 1e6 AS decimal(9,2))                               AS RevenueM,
       cur.AnnualUnitQuota,
       CAST(100.0 * r.Closings / NULLIF(cur.AnnualUnitQuota * 11.0 / 12, 0) AS decimal(5,0)) AS PctOfProRatedQuota,
       RANK() OVER (PARTITION BY r.DivisionName ORDER BY r.Closings DESC) AS RankInDivision
FROM rep_sales r
JOIN dw.DimEmployee cur ON cur.EmployeeID = r.EmployeeID AND cur.IsCurrent = 1
ORDER BY r.Closings DESC, r.Revenue DESC;
GO

-- Q08. Realtor vs direct sales: share of orders, pricing and cancellations.
SELECT s.SalesChannel,
       COUNT(*)                                                                    AS Contracts,
       CAST(100.0 * COUNT(*) / SUM(COUNT(*)) OVER () AS decimal(5,1))              AS SharePct,
       CAST(AVG(s.NetSalesPrice) AS decimal(12,0))                                 AS AvgNetPrice,
       CAST(100.0 * SUM(s.IncentiveAmount) / SUM(s.GrossSalesPrice) AS decimal(5,2)) AS IncentivePct,
       CAST(100.0 * AVG(CAST(s.IsCancelled AS decimal(5,2))) AS decimal(5,1))      AS CancelRatePct
FROM rpt.vw_SalesDetail s
GROUP BY s.SalesChannel;
GO

/* ========================== PRICING & INCENTIVES =========================== */

-- Q09. Net price per square foot by series and contract year (cancelled contracts excluded).
SELECT s.Series,
       CAST(AVG(CASE WHEN YEAR(s.ContractDate) = 2020 THEN s.NetPricePerSqFt END) AS decimal(7,0)) AS [2020],
       CAST(AVG(CASE WHEN YEAR(s.ContractDate) = 2021 THEN s.NetPricePerSqFt END) AS decimal(7,0)) AS [2021],
       CAST(AVG(CASE WHEN YEAR(s.ContractDate) = 2022 THEN s.NetPricePerSqFt END) AS decimal(7,0)) AS [2022],
       CAST(AVG(CASE WHEN YEAR(s.ContractDate) = 2023 THEN s.NetPricePerSqFt END) AS decimal(7,0)) AS [2023],
       CAST(AVG(CASE WHEN YEAR(s.ContractDate) = 2024 THEN s.NetPricePerSqFt END) AS decimal(7,0)) AS [2024],
       CAST(AVG(CASE WHEN YEAR(s.ContractDate) = 2025 THEN s.NetPricePerSqFt END) AS decimal(7,0)) AS [2025],
       CAST(AVG(CASE WHEN YEAR(s.ContractDate) = 2026 THEN s.NetPricePerSqFt END) AS decimal(7,0)) AS [2026]
FROM rpt.vw_SalesDetail s
WHERE s.IsCancelled = 0
GROUP BY s.Series
ORDER BY [2026] DESC;
GO

-- Q10. Incentives as a % of gross price by contract year and sale type.
SELECT YEAR(s.ContractDate) AS ContractYear,
       CAST(100.0 * SUM(CASE WHEN s.SaleType = 'Presale' THEN s.IncentiveAmount END)
                  / SUM(CASE WHEN s.SaleType = 'Presale' THEN s.GrossSalesPrice END) AS decimal(5,2)) AS PresalePct,
       CAST(100.0 * SUM(CASE WHEN s.SaleType = 'Spec' THEN s.IncentiveAmount END)
                  / SUM(CASE WHEN s.SaleType = 'Spec' THEN s.GrossSalesPrice END) AS decimal(5,2))    AS SpecPct,
       CAST(100.0 * SUM(s.IncentiveAmount) / SUM(s.GrossSalesPrice) AS decimal(5,2))                AS AllPct,
       CAST(SUM(s.IncentiveAmount) / 1e6 AS decimal(9,2))                                           AS IncentivesM
FROM rpt.vw_SalesDetail s
GROUP BY YEAR(s.ContractDate)
ORDER BY ContractYear;
GO

-- Q11. Base-price changes by year: how many increases vs reductions, and their average size.
SELECT d.YearNumber AS [Year],
       SUM(CASE WHEN f.PriceChangeAmount > 0 THEN 1 ELSE 0 END)                         AS Increases,
       SUM(CASE WHEN f.PriceChangeAmount < 0 THEN 1 ELSE 0 END)                         AS Reductions,
       CAST(100 * AVG(CASE WHEN f.PriceChangeAmount > 0 THEN f.PriceChangePct END) AS decimal(5,2)) AS AvgIncreasePct,
       CAST(100 * AVG(CASE WHEN f.PriceChangeAmount < 0 THEN f.PriceChangePct END) AS decimal(5,2)) AS AvgReductionPct
FROM dw.FactPriceChange f
JOIN dw.DimDate d ON d.DateKey = f.EffectiveDateKey
WHERE f.IsInitialPrice = 0
GROUP BY d.YearNumber
ORDER BY [Year];
GO

-- Q12. Spec homes: does waiting longer after completion cost more in incentives?
SELECT x.TimingBucket,
       COUNT(*)                                                                 AS SpecSales,
       CAST(100.0 * SUM(x.IncentiveAmount) / SUM(x.GrossSalesPrice) AS decimal(5,2)) AS IncentivePct,
       CAST(100.0 * SUM(x.GrossProfit) / NULLIF(SUM(CASE WHEN x.IsClosed = 1 THEN x.NetSalesPrice END), 0) AS decimal(5,1)) AS GrossMarginPct
FROM (
    SELECT s.*, h.ActualCompletionDate,
           CASE WHEN h.ActualCompletionDate IS NULL OR s.ContractDate < h.ActualCompletionDate THEN '1. Sold before completion'
                WHEN DATEDIFF(DAY, h.ActualCompletionDate, s.ContractDate) <= 30  THEN '2. 0-30 days after'
                WHEN DATEDIFF(DAY, h.ActualCompletionDate, s.ContractDate) <= 90  THEN '3. 31-90 days after'
                WHEN DATEDIFF(DAY, h.ActualCompletionDate, s.ContractDate) <= 180 THEN '4. 91-180 days after'
                ELSE '5. 180+ days after' END AS TimingBucket
    FROM rpt.vw_SalesDetail s
    JOIN dw.DimHome h ON h.HomeCode = s.HomeCode
    WHERE s.SaleType = 'Spec' AND s.IsCancelled = 0
) x
GROUP BY x.TimingBucket
ORDER BY x.TimingBucket;
GO

-- Q13. Lot premiums by community type.
SELECT s.CommunityType,
       COUNT(*)                                                                      AS Contracts,
       CAST(100.0 * AVG(CASE WHEN s.LotPremium > 0 THEN 1.0 ELSE 0 END) AS decimal(5,1)) AS PctWithPremium,
       CAST(AVG(NULLIF(s.LotPremium, 0)) AS decimal(10,0))                           AS AvgPremiumWhenCharged,
       CAST(100.0 * SUM(s.LotPremium) / SUM(s.BasePrice) AS decimal(5,2))            AS PremiumPctOfBase
FROM rpt.vw_SalesDetail s
WHERE s.IsCancelled = 0
GROUP BY s.CommunityType
ORDER BY PremiumPctOfBase DESC;
GO

-- Q14. Design options: options as a % of base price by series, and the ten options
--      that bring in the most revenue (buyer selections on non-cancelled contracts).
SELECT s.Series,
       CAST(AVG(s.OptionsRevenue) AS decimal(10,0))                          AS AvgOptionsPerHome,
       CAST(100.0 * SUM(s.OptionsRevenue) / SUM(s.BasePrice) AS decimal(5,2)) AS OptionsPctOfBase
FROM rpt.vw_SalesDetail s
WHERE s.IsCancelled = 0
GROUP BY s.Series
ORDER BY OptionsPctOfBase DESC;

SELECT TOP (10) o.OptionName, o.OptionCategory,
       COUNT(*)                                                               AS TimesSelected,
       CAST(SUM(f.ExtendedPrice) / 1e6 AS decimal(9,2))                        AS RevenueM,
       CAST(100.0 * SUM(f.OptionMargin) / SUM(f.ExtendedPrice) AS decimal(5,1)) AS OptionMarginPct
FROM dw.FactDesignSelection f
JOIN dw.DimDesignOption o ON o.OptionKey = f.OptionKey
JOIN dw.FactSales s ON s.ContractNumber = f.ContractNumber AND s.IsCancelled = 0
WHERE f.SelectedBy = 'Buyer'
GROUP BY o.OptionName, o.OptionCategory
ORDER BY RevenueM DESC;
GO

/* ============================== CANCELLATIONS ============================== */

-- Q15. Cancellation rate by contract-year cohort, split by reason category.
--      (Cohort view: a 2022 contract cancelled in 2023 counts against 2022.)
SELECT YEAR(s.ContractDate) AS ContractYear,
       COUNT(*)                                                                          AS Contracts,
       CAST(100.0 * AVG(CAST(s.IsCancelled AS decimal(5,2))) AS decimal(5,1))            AS CancelRatePct,
       SUM(CASE WHEN s.CancellationCategory = 'Financial'       THEN 1 ELSE 0 END)       AS Financial,
       SUM(CASE WHEN s.CancellationCategory = 'Market'          THEN 1 ELSE 0 END)       AS Market,
       SUM(CASE WHEN s.CancellationCategory = 'Personal'        THEN 1 ELSE 0 END)       AS Personal,
       SUM(CASE WHEN s.CancellationCategory = 'Builder-Related' THEN 1 ELSE 0 END)       AS BuilderRelated
FROM rpt.vw_SalesDetail s
GROUP BY YEAR(s.ContractDate)
ORDER BY ContractYear;
GO

-- Q16. Cancellation rate by financing type and by buyer type.
SELECT 'Financing type' AS Dimension, s.FinancingType AS Value, COUNT(*) AS Contracts,
       CAST(100.0 * AVG(CAST(s.IsCancelled AS decimal(5,2))) AS decimal(5,1)) AS CancelRatePct
FROM rpt.vw_SalesDetail s GROUP BY s.FinancingType
UNION ALL
SELECT 'Buyer type', s.BuyerType, COUNT(*),
       CAST(100.0 * AVG(CAST(s.IsCancelled AS decimal(5,2))) AS decimal(5,1))
FROM rpt.vw_SalesDetail s GROUP BY s.BuyerType
ORDER BY Dimension, CancelRatePct DESC;
GO

-- Q17. How long after signing do cancellations happen?
SELECT CASE WHEN s.DaysToCancel <= 14  THEN '1. 0-14 days'
            WHEN s.DaysToCancel <= 45  THEN '2. 15-45 days'
            WHEN s.DaysToCancel <= 90  THEN '3. 46-90 days'
            WHEN s.DaysToCancel <= 180 THEN '4. 91-180 days'
            ELSE '5. 180+ days' END                                   AS TimeToCancel,
       COUNT(*)                                                       AS Cancellations,
       CAST(100.0 * COUNT(*) / SUM(COUNT(*)) OVER () AS decimal(5,1)) AS SharePct
FROM rpt.vw_SalesDetail s
WHERE s.IsCancelled = 1
GROUP BY CASE WHEN s.DaysToCancel <= 14  THEN '1. 0-14 days'
              WHEN s.DaysToCancel <= 45  THEN '2. 15-45 days'
              WHEN s.DaysToCancel <= 90  THEN '3. 46-90 days'
              WHEN s.DaysToCancel <= 180 THEN '4. 91-180 days'
              ELSE '5. 180+ days' END
ORDER BY TimeToCancel;
GO

-- Q18. Reps whose cancellation rate is furthest above the company rate (30+ contracts).
WITH r AS (
    SELECT e.EmployeeID, COUNT(*) AS Contracts, SUM(CAST(f.IsCancelled AS int)) AS Cancels
    FROM dw.FactSales f JOIN dw.DimEmployee e ON e.EmployeeKey = f.SalesRepKey
    GROUP BY e.EmployeeID
    HAVING COUNT(*) >= 30
)
SELECT TOP (10) cur.FullName AS SalesRep, cur.DivisionName, r.Contracts, r.Cancels,
       CAST(100.0 * r.Cancels / r.Contracts AS decimal(5,1))                                  AS CancelRatePct,
       CAST(100.0 * (SELECT AVG(CAST(IsCancelled AS decimal(5,2))) FROM dw.FactSales) AS decimal(5,1)) AS CompanyPct
FROM r JOIN dw.DimEmployee cur ON cur.EmployeeID = r.EmployeeID AND cur.IsCurrent = 1
ORDER BY CancelRatePct DESC, r.Contracts DESC, SalesRep;
GO

-- Q19. Deposits on cancelled contracts: how much was refunded vs kept, by reason.
WITH dep AS (
    SELECT p.SalesID,
           SUM(CASE WHEN t.PaymentTypeCode IN ('EMD','ODP','COP') AND p.PaymentStatus = 'Completed' THEN p.Amount ELSE 0 END) AS Paid,
           SUM(CASE WHEN t.PaymentTypeCode = 'REF' THEN p.Amount ELSE 0 END)                                                  AS Refunded
    FROM dw.FactPayment p JOIN dw.DimPaymentType t ON t.PaymentTypeKey = p.PaymentTypeKey
    GROUP BY p.SalesID
)
SELECT s.CancellationReason, COUNT(*) AS Cancellations,
       CAST(SUM(d.Paid) AS decimal(12,0))                                  AS DepositsPaid,
       CAST(SUM(d.Refunded) AS decimal(12,0))                              AS Refunded,
       CAST(SUM(d.Paid - d.Refunded) AS decimal(12,0))                     AS Retained,
       CAST(100.0 * SUM(d.Refunded) / NULLIF(SUM(d.Paid), 0) AS decimal(5,1)) AS RefundPct
FROM rpt.vw_SalesDetail s
JOIN dep d ON d.SalesID = s.SalesID
WHERE s.IsCancelled = 1
GROUP BY s.CancellationReason
ORDER BY Cancellations DESC;
GO

/* ============================= MARGIN & COST =============================== */

-- Q20. What drives margin differences between divisions? 2026 closings.
SELECT s.DivisionName,
       COUNT(*)                                                                  AS Closings,
       CAST(AVG(s.NetSalesPrice) AS decimal(12,0))                               AS AvgNetPrice,
       CAST(SUM(s.NetSalesPrice) / SUM(s.SquareFeet) AS decimal(7,2))            AS NetPricePerSqFt,
       CAST(SUM(s.HomeCost) / SUM(s.SquareFeet) AS decimal(7,2))                 AS CostPerSqFt,
       CAST(100.0 * SUM(s.IncentiveAmount) / SUM(s.GrossSalesPrice) AS decimal(5,2)) AS IncentivePct,
       CAST(100.0 * SUM(s.GrossProfit) / SUM(s.NetSalesPrice) AS decimal(5,1))   AS GrossMarginPct
FROM rpt.vw_SalesDetail s
WHERE s.IsClosed = 1 AND s.CloseDate >= '2026-01-01'
GROUP BY s.DivisionName
ORDER BY GrossMarginPct DESC;
GO

-- Q21. Most and least profitable plans, 2024-2026 closings (20+ closings).
WITH p AS (
    SELECT s.Series, s.ModelName, s.SquareFeet, COUNT(*) AS Closings,
           CAST(100.0 * SUM(s.GrossProfit) / SUM(s.NetSalesPrice) AS decimal(5,1)) AS GrossMarginPct,
           CAST(AVG(s.NetSalesPrice) AS decimal(12,0)) AS AvgNetPrice
    FROM rpt.vw_SalesDetail s
    WHERE s.IsClosed = 1 AND s.CloseDate >= '2024-01-01'
    GROUP BY s.Series, s.ModelName, s.SquareFeet
    HAVING COUNT(*) >= 20
),
ranked AS (
    SELECT p.*, ROW_NUMBER() OVER (ORDER BY GrossMarginPct DESC, ModelName) AS TopRank,
                ROW_NUMBER() OVER (ORDER BY GrossMarginPct ASC, ModelName)  AS BottomRank
    FROM p
)
SELECT CASE WHEN TopRank <= 5 THEN 'Top 5' ELSE 'Bottom 5' END AS [Group], Series, ModelName, SquareFeet,
       Closings, AvgNetPrice, GrossMarginPct
FROM ranked
WHERE TopRank <= 5 OR BottomRank <= 5
ORDER BY GrossMarginPct DESC;
GO

-- Q22. Job cost per square foot by closing year, with year-over-year change.
WITH y AS (
    SELECT YEAR(s.CloseDate) AS CloseYear, SUM(s.HomeCost) / SUM(s.SquareFeet) AS CostPerSqFt,
           SUM(s.NetSalesPrice) / SUM(s.SquareFeet) AS PricePerSqFt
    FROM rpt.vw_SalesDetail s WHERE s.IsClosed = 1
    GROUP BY YEAR(s.CloseDate)
)
SELECT CloseYear, CAST(CostPerSqFt AS decimal(7,2)) AS CostPerSqFt,
       CAST(100 * (CostPerSqFt / LAG(CostPerSqFt) OVER (ORDER BY CloseYear) - 1) AS decimal(5,1))   AS CostYoYPct,
       CAST(PricePerSqFt AS decimal(7,2)) AS PricePerSqFt,
       CAST(100 * (PricePerSqFt / LAG(PricePerSqFt) OVER (ORDER BY CloseYear) - 1) AS decimal(5,1)) AS PriceYoYPct
FROM y ORDER BY CloseYear;
GO

-- Q23. Budget vs actual by cost category (final cost lines only).
SELECT c.CategoryName AS CostCategory,
       COUNT(*)                                                                    AS FinalLines,
       CAST(SUM(f.BudgetAmount) / 1e6 AS decimal(9,1))                             AS BudgetM,
       CAST(SUM(f.ActualAmount) / 1e6 AS decimal(9,1))                             AS ActualM,
       CAST(SUM(f.VarianceAmount) / 1e6 AS decimal(9,2))                           AS VarianceM,
       CAST(100.0 * SUM(f.VarianceAmount) / SUM(f.BudgetAmount) AS decimal(5,2))   AS VariancePct,
       CAST(100.0 * AVG(CAST(f.IsOverBudget AS decimal(5,2))) AS decimal(5,1))     AS PctLinesOverBudget
FROM dw.FactConstructionCost f
JOIN dw.DimCostCategory c ON c.CostCategoryKey = f.CostCategoryKey
WHERE f.CostStatus = 'Final'
GROUP BY c.CategoryName, c.SortOrder
ORDER BY c.SortOrder;
GO

-- Q24. Variance purchase orders: why they happen and how the rate has moved.
SELECT f.VarianceReason, COUNT(*) AS VariancePOs,
       CAST(SUM(f.POAmount) / 1e6 AS decimal(9,2))          AS AmountM,
       CAST(AVG(f.POAmount) AS decimal(10,0))               AS AvgAmount
FROM dw.FactPurchaseOrder f
WHERE f.IsVariancePO = 1
GROUP BY f.VarianceReason
ORDER BY AmountM DESC;

SELECT d.YearNumber AS IssueYear,
       SUM(CAST(f.IsVariancePO AS int))                                            AS VariancePOs,
       SUM(1 - CAST(f.IsVariancePO AS int))                                        AS OriginalPOs,
       CAST(100.0 * SUM(CASE WHEN f.IsVariancePO = 1 THEN f.POAmount END)
                  / SUM(CASE WHEN f.IsVariancePO = 0 THEN f.POAmount END) AS decimal(5,2)) AS VarianceDollarsPctOfOriginal
FROM dw.FactPurchaseOrder f JOIN dw.DimDate d ON d.DateKey = f.IssueDateKey
GROUP BY d.YearNumber ORDER BY IssueYear;
GO

-- Q25. Margin by sale type (presale vs spec vs model), 2024-2026 closings.
SELECT s.SaleType, COUNT(*) AS Closings,
       CAST(AVG(s.NetSalesPrice) AS decimal(12,0))                               AS AvgNetPrice,
       CAST(100.0 * SUM(s.IncentiveAmount) / SUM(s.GrossSalesPrice) AS decimal(5,2)) AS IncentivePct,
       CAST(100.0 * SUM(s.GrossProfit) / SUM(s.NetSalesPrice) AS decimal(5,1))   AS GrossMarginPct
FROM rpt.vw_SalesDetail s
WHERE s.IsClosed = 1 AND s.CloseDate >= '2024-01-01'
GROUP BY s.SaleType
ORDER BY GrossMarginPct DESC;
GO

-- Q26. Options margin compared with whole-home margin, by option category.
SELECT o.OptionCategory,
       CAST(SUM(f.ExtendedPrice) / 1e6 AS decimal(9,2))                          AS RevenueM,
       CAST(100.0 * SUM(f.OptionMargin) / SUM(f.ExtendedPrice) AS decimal(5,1))  AS OptionMarginPct,
       (SELECT CAST(100.0 * SUM(GrossProfit) / SUM(NetSalesPrice) AS decimal(5,1)) FROM dw.FactSales WHERE IsClosed = 1) AS HomeMarginPct
FROM dw.FactDesignSelection f
JOIN dw.DimDesignOption o ON o.OptionKey = f.OptionKey
GROUP BY o.OptionCategory
ORDER BY OptionMarginPct DESC;
GO

/* ============================== CONSTRUCTION =============================== */

-- Q27. Build time (start to completion) by start year: average, median and 90th percentile.
SELECT DISTINCT YEAR(h.ConstructionStartDate) AS StartYear,
       COUNT(*) OVER (PARTITION BY YEAR(h.ConstructionStartDate))                                       AS HomesCompleted,
       CAST(AVG(h.BuildDays * 1.0) OVER (PARTITION BY YEAR(h.ConstructionStartDate)) AS decimal(6,1))   AS AvgBuildDays,
       CAST(PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY h.BuildDays) OVER (PARTITION BY YEAR(h.ConstructionStartDate)) AS decimal(6,1)) AS MedianBuildDays,
       CAST(PERCENTILE_CONT(0.9) WITHIN GROUP (ORDER BY h.BuildDays) OVER (PARTITION BY YEAR(h.ConstructionStartDate)) AS decimal(6,1)) AS P90BuildDays
FROM rpt.vw_Home h
WHERE h.ActualCompletionDate IS NOT NULL
ORDER BY StartYear;
GO

-- Q28. Where do schedules slip? Average cumulative delay at each milestone, and new-delay causes.
SELECT t.SequenceNumber, t.MilestoneName,
       COUNT(*)                                                               AS Completed,
       CAST(AVG(f.DelayDays * 1.0) AS decimal(5,1))                           AS AvgCumulativeDelayDays,
       CAST(100.0 * AVG(CAST(f.IsLate AS decimal(5,2))) AS decimal(5,1))      AS PctLate,
       SUM(CASE WHEN f.DelayReason IS NOT NULL THEN 1 ELSE 0 END)             AS NewDelaysLogged
FROM dw.FactConstructionMilestone f
JOIN dw.DimMilestoneType t ON t.MilestoneTypeKey = f.MilestoneTypeKey
WHERE f.IsCompleted = 1
GROUP BY t.SequenceNumber, t.MilestoneName
ORDER BY t.SequenceNumber;

SELECT f.DelayReason, COUNT(*) AS Occurrences,
       CAST(100.0 * COUNT(*) / SUM(COUNT(*)) OVER () AS decimal(5,1)) AS SharePct
FROM dw.FactConstructionMilestone f
WHERE f.DelayReason IS NOT NULL
GROUP BY f.DelayReason
ORDER BY Occurrences DESC;
GO

-- Q29. Divisions with the most late completions (completion more than 14 days behind plan), 2025-2026.
SELECT d.DivisionName,
       COUNT(*)                                                                    AS Completions,
       SUM(CASE WHEN f.DelayDays > 14 THEN 1 ELSE 0 END)                           AS LateOver14Days,
       CAST(100.0 * AVG(CASE WHEN f.DelayDays > 14 THEN 1.0 ELSE 0 END) AS decimal(5,1)) AS PctLate,
       CAST(AVG(f.DelayDays * 1.0) AS decimal(5,1))                                AS AvgDelayDays
FROM dw.FactConstructionMilestone f
JOIN dw.DimMilestoneType t ON t.MilestoneTypeKey = f.MilestoneTypeKey
                          AND t.SequenceNumber = (SELECT MAX(SequenceNumber) FROM dw.DimMilestoneType)   -- completion / CO
JOIN dw.DimDivision d      ON d.DivisionKey = f.DivisionKey
WHERE f.IsCompleted = 1 AND f.ActualDateKey >= 20250101
GROUP BY d.DivisionName
ORDER BY PctLate DESC;
GO

-- Q30. Do slower builds earn less? Margin by build-time quartile (closed homes).
--      Bigger plans take longer to build, so the quartiles are taken within each
--      series and closing year; otherwise the comparison mostly measures home size
--      and the cost/price cycle.
WITH b AS (
    SELECT s.NetSalesPrice, s.GrossProfit, h.BuildDays,
           NTILE(4) OVER (PARTITION BY s.Series, YEAR(s.CloseDate) ORDER BY h.BuildDays, s.SalesID) AS Quartile   -- SalesID breaks ties so reruns match
    FROM rpt.vw_SalesDetail s JOIN rpt.vw_Home h ON h.HomeCode = s.HomeCode
    WHERE s.IsClosed = 1 AND h.BuildDays IS NOT NULL
)
SELECT Quartile, COUNT(*) AS Homes, CAST(AVG(BuildDays * 1.0) AS decimal(6,1)) AS AvgBuildDays,
       CAST(100.0 * SUM(GrossProfit) / SUM(NetSalesPrice) AS decimal(5,1)) AS GrossMarginPct
FROM b GROUP BY Quartile ORDER BY Quartile;
GO

-- Q31. Contract-to-close days by sale type and contract year (closed sales).
SELECT YEAR(s.ContractDate) AS ContractYear,
       CAST(AVG(CASE WHEN s.SaleType = 'Presale' THEN s.DaysToClose * 1.0 END) AS decimal(6,0)) AS Presale,
       CAST(AVG(CASE WHEN s.SaleType = 'Spec'    THEN s.DaysToClose * 1.0 END) AS decimal(6,0)) AS Spec,
       CAST(AVG(CASE WHEN s.SaleType = 'Model'   THEN s.DaysToClose * 1.0 END) AS decimal(6,0)) AS Model
FROM rpt.vw_SalesDetail s
WHERE s.IsClosed = 1
GROUP BY YEAR(s.ContractDate)
ORDER BY ContractYear;
GO

/* ========================= VENDORS & PURCHASING ============================ */

-- Q32. Top 10 vendors by spend, flagging variance spend more than twice their trade's average.
WITH v AS (
    SELECT sc.*, AVG(sc.VarianceToOriginalPct) OVER (PARTITION BY sc.Trade) AS TradeAvgVariancePct
    FROM rpt.vw_VendorScorecard sc
)
SELECT TOP (10) VendorName, Trade, DivisionName, PurchaseOrders,
       CAST(TotalSpend / 1e6 AS decimal(9,2))               AS SpendM,
       CAST(100 * OnTimeRate AS decimal(5,1))               AS OnTimePct,
       CAST(100 * VarianceToOriginalPct AS decimal(5,2))    AS VariancePct,
       CAST(100 * TradeAvgVariancePct AS decimal(5,2))      AS TradeAvgVariancePct,
       CASE WHEN VarianceToOriginalPct > 2 * TradeAvgVariancePct THEN 'Review' ELSE '' END AS Flag
FROM v
ORDER BY TotalSpend DESC;
GO

-- Q33. On-time completion by trade (original POs with a completion date).
WITH po AS (
    SELECT c.CategoryName AS CostCategory, c.SortOrder, f.IsOnTime, f.CompletionDaysLate,
           PERCENTILE_DISC(0.9) WITHIN GROUP (ORDER BY f.CompletionDaysLate) OVER (PARTITION BY c.CategoryName) AS P90DaysLate
    FROM dw.FactPurchaseOrder f
    JOIN dw.DimCostCategory c ON c.CostCategoryKey = f.CostCategoryKey
    WHERE f.IsVariancePO = 0 AND f.IsOnTime IS NOT NULL
)
SELECT CostCategory AS Trade, COUNT(*) AS CompletedPOs,
       CAST(100.0 * AVG(CAST(IsOnTime AS decimal(5,2))) AS decimal(5,1)) AS OnTimePct,
       CAST(AVG(CompletionDaysLate * 1.0) AS decimal(5,1))               AS AvgDaysLate,
       MAX(P90DaysLate)                                                  AS P90DaysLate
FROM po
GROUP BY CostCategory, SortOrder
ORDER BY SortOrder;
GO

-- Q34. Vendor concentration: share of each division's trade spend held by its top 3 vendors
--      (highest concentrations first).
WITH spend AS (
    SELECT d.DivisionName, c.CategoryName AS Trade, f.VendorKey, SUM(f.POAmount) AS Spend
    FROM dw.FactPurchaseOrder f
    JOIN dw.DimDivision d     ON d.DivisionKey = f.DivisionKey
    JOIN dw.DimCostCategory c ON c.CostCategoryKey = f.CostCategoryKey
    WHERE f.IssueDateKey >= 20250101
    GROUP BY d.DivisionName, c.CategoryName, f.VendorKey
),
ranked AS (
    SELECT s.*, ROW_NUMBER() OVER (PARTITION BY DivisionName, Trade ORDER BY Spend DESC, VendorKey) AS rn,
           COUNT(*) OVER (PARTITION BY DivisionName, Trade) AS VendorsUsed
    FROM spend s
)
SELECT TOP (10) DivisionName, Trade, MAX(VendorsUsed) AS VendorsUsed,
       CAST(100.0 * SUM(CASE WHEN rn <= 3 THEN Spend END) / SUM(Spend) AS decimal(5,1)) AS Top3SharePct,
       CAST(100.0 * MAX(CASE WHEN rn = 1 THEN Spend END) / SUM(Spend) AS decimal(5,1))  AS TopVendorSharePct
FROM ranked
GROUP BY DivisionName, Trade
ORDER BY TopVendorSharePct DESC;
GO

-- Q35. Vendors with open (issued, not completed) POs whose insurance has already expired
--      or expires within 90 days of 2026-11-30. Summary first, then the list.
SELECT CASE WHEN dv.InsuranceExpirationDate < '2026-11-30' THEN 'Expired' ELSE 'Expires by 2027-02-28' END AS InsuranceStatus,
       COUNT(DISTINCT f.VendorKey) AS Vendors, COUNT(*) AS OpenPOs, CAST(SUM(f.POAmount) / 1e6 AS decimal(9,2)) AS OpenPOAmountM
FROM dw.FactPurchaseOrder f
JOIN dw.DimVendor dv ON dv.VendorKey = f.VendorKey
WHERE f.POStatus = 'Issued' AND dv.InsuranceExpirationDate <= '2027-02-28'
GROUP BY CASE WHEN dv.InsuranceExpirationDate < '2026-11-30' THEN 'Expired' ELSE 'Expires by 2027-02-28' END;

SELECT v.VendorNumber, v.VendorName, v.Trade, v.DivisionName, dv.InsuranceExpirationDate,
       COUNT(*)                                            AS OpenPOs,
       CAST(SUM(f.POAmount) AS decimal(12,0))              AS OpenPOAmount
FROM dw.FactPurchaseOrder f
JOIN rpt.vw_Vendor v ON v.VendorKey = f.VendorKey
JOIN dw.DimVendor dv ON dv.VendorKey = f.VendorKey
WHERE f.POStatus = 'Issued' AND dv.InsuranceExpirationDate <= '2027-02-28'
GROUP BY v.VendorNumber, v.VendorName, v.Trade, v.DivisionName, dv.InsuranceExpirationDate
ORDER BY dv.InsuranceExpirationDate;
GO

/* ================================ INVENTORY ================================ */

-- Q36. Unsold inventory at each quarter-end (month-end snapshot), 2024-2026.
SELECT d.FullDate AS QuarterEnd,
       SUM(CASE WHEN s.InventoryStatus = 'Available Lot'             THEN 1 ELSE 0 END) AS AvailableLots,
       SUM(CASE WHEN s.InventoryStatus = 'Spec - Under Construction' THEN 1 ELSE 0 END) AS SpecsUnderConstruction,
       SUM(CASE WHEN s.InventoryStatus = 'Spec - Completed'          THEN 1 ELSE 0 END) AS CompletedSpecs,
       SUM(CASE WHEN s.InventoryStatus = 'Under Contract'            THEN 1 ELSE 0 END) AS UnderContract
FROM dw.FactInventorySnapshot f
JOIN dw.DimDate d             ON d.DateKey = f.SnapshotDateKey
JOIN dw.DimInventoryStatus s  ON s.InventoryStatusKey = f.InventoryStatusKey
WHERE d.FullDate >= '2024-01-01' AND (d.MonthNumber IN (3, 6, 9, 12) OR d.FullDate = '2026-11-30')
GROUP BY d.FullDate
ORDER BY d.FullDate;
GO

-- Q37. Completed specs unsold for more than 90 days at 2026-11-30, by division.
SELECT dv.DivisionName,
       COUNT(*)                                                       AS AgedSpecs,
       CAST(AVG(f.DaysSinceCompletion * 1.0) AS decimal(6,0))         AS AvgDaysSinceCompletion,
       CAST(SUM(f.ListPrice) / 1e6 AS decimal(9,2))                   AS ListValueM
FROM dw.FactInventorySnapshot f
JOIN dw.DimDivision dv ON dv.DivisionKey = f.DivisionKey
WHERE f.SnapshotDateKey = 20261130 AND f.IsCompletedUnsold = 1 AND f.DaysSinceCompletion > 90
GROUP BY dv.DivisionName
ORDER BY AgedSpecs DESC;
GO

-- Q38. Months of supply at 2026-11-30: unsold started homes divided by the
--      average monthly net orders of Sep-Nov 2026.
WITH supply AS (
    SELECT dv.DivisionName, COUNT(*) AS UnsoldStartedHomes
    FROM dw.FactInventorySnapshot f
    JOIN dw.DimDivision dv ON dv.DivisionKey = f.DivisionKey
    JOIN dw.DimInventoryStatus s ON s.InventoryStatusKey = f.InventoryStatusKey
    WHERE f.SnapshotDateKey = 20261130 AND s.InventoryStatus IN ('Spec - Under Construction', 'Spec - Completed')
    GROUP BY dv.DivisionName
),
pace AS (
    SELECT DivisionName, AVG(NetOrders * 1.0) AS AvgMonthlyNetOrders
    FROM rpt.vw_MonthlyDivisionKPIs WHERE MonthStartDate BETWEEN '2026-09-01' AND '2026-11-01'
    GROUP BY DivisionName
)
SELECT p.DivisionName, ISNULL(s.UnsoldStartedHomes, 0) AS UnsoldStartedHomes,
       CAST(p.AvgMonthlyNetOrders AS decimal(6,1)) AS AvgMonthlyNetOrders,
       CAST(ISNULL(s.UnsoldStartedHomes, 0) / NULLIF(p.AvgMonthlyNetOrders, 0) AS decimal(6,1)) AS MonthsOfSupply
FROM pace p LEFT JOIN supply s ON s.DivisionName = p.DivisionName
ORDER BY MonthsOfSupply DESC;
GO

-- Q39. Spec starts as a share of all starts, by year.
SELECT YEAR(h.ConstructionStartDate) AS StartYear,
       COUNT(*)                                                        AS Starts,
       SUM(CASE WHEN h.HomeType = 'Spec' THEN 1 ELSE 0 END)            AS SpecStarts,
       CAST(100.0 * AVG(CASE WHEN h.HomeType = 'Spec' THEN 1.0 ELSE 0 END) AS decimal(5,1)) AS SpecSharePct
FROM rpt.vw_Home h
WHERE h.ConstructionStartDate IS NOT NULL AND h.HomeType <> 'Model'
GROUP BY YEAR(h.ConstructionStartDate)
ORDER BY StartYear;
GO

/* ================================ CUSTOMERS ================================ */

-- Q40. Buyer mix by contract year (% of contracts).
SELECT YEAR(s.ContractDate) AS ContractYear,
       CAST(100.0 * AVG(CASE WHEN s.BuyerType = 'First-Time Buyer' THEN 1.0 ELSE 0 END) AS decimal(5,1)) AS FirstTimePct,
       CAST(100.0 * AVG(CASE WHEN s.BuyerType = 'Move-Up Buyer'    THEN 1.0 ELSE 0 END) AS decimal(5,1)) AS MoveUpPct,
       CAST(100.0 * AVG(CASE WHEN s.BuyerType = 'Empty Nester'     THEN 1.0 ELSE 0 END) AS decimal(5,1)) AS EmptyNesterPct,
       CAST(100.0 * AVG(CASE WHEN s.BuyerType = 'Relocation'       THEN 1.0 ELSE 0 END) AS decimal(5,1)) AS RelocationPct,
       CAST(100.0 * AVG(CASE WHEN s.BuyerType = 'Investor'         THEN 1.0 ELSE 0 END) AS decimal(5,1)) AS InvestorPct
FROM rpt.vw_SalesDetail s
GROUP BY YEAR(s.ContractDate)
ORDER BY ContractYear;
GO

-- Q41. Lead sources: volume, price and how often those contracts cancel.
SELECT s.LeadSource,
       COUNT(*)                                                                AS Contracts,
       CAST(100.0 * COUNT(*) / SUM(COUNT(*)) OVER () AS decimal(5,1))          AS SharePct,
       CAST(AVG(s.NetSalesPrice) AS decimal(12,0))                             AS AvgNetPrice,
       CAST(100.0 * AVG(CAST(s.IsCancelled AS decimal(5,2))) AS decimal(5,1))  AS CancelRatePct
FROM rpt.vw_SalesDetail s
GROUP BY s.LeadSource
ORDER BY Contracts DESC;
GO

-- Q42. Buyer age band (at first purchase): price point and options spend.
SELECT s.AgeBand,
       COUNT(*)                                                               AS Contracts,
       CAST(AVG(s.NetSalesPrice) AS decimal(12,0))                            AS AvgNetPrice,
       CAST(AVG(s.SquareFeet * 1.0) AS decimal(7,0))                          AS AvgSqFt,
       CAST(100.0 * SUM(s.OptionsRevenue) / SUM(s.BasePrice) AS decimal(5,2)) AS OptionsPctOfBase
FROM rpt.vw_SalesDetail s
WHERE s.IsCancelled = 0
GROUP BY s.AgeBand
ORDER BY s.AgeBand;
GO

-- Q43. Customers with more than one closed purchase.
SELECT c.BuyerType, COUNT(*) AS Customers, SUM(x.Closings) AS Closings,
       CAST(SUM(x.Revenue) / 1e6 AS decimal(9,2)) AS RevenueM
FROM (SELECT cu.CustomerID, COUNT(*) AS Closings, SUM(f.NetSalesPrice) AS Revenue
      FROM dw.FactSales f JOIN dw.DimCustomer cu ON cu.CustomerKey = f.CustomerKey
      WHERE f.IsClosed = 1
      GROUP BY cu.CustomerID HAVING COUNT(*) > 1) x
JOIN dw.DimCustomer c ON c.CustomerID = x.CustomerID AND c.IsCurrent = 1
GROUP BY c.BuyerType
ORDER BY Customers DESC;
GO

/* ================================ PAYMENTS ================================= */

-- Q44. Money still to come in, as of 2026-11-30: overdue deposits and scheduled closing funds.
SELECT t.PaymentTypeName, p.PaymentStatus,
       COUNT(*)                                                       AS Payments,
       CAST(SUM(p.Amount) / 1e6 AS decimal(9,2))                      AS AmountM,
       SUM(CASE WHEN p.DueDateKey <= 20270228 THEN 1 ELSE 0 END)      AS DueByFeb2027
FROM dw.FactPayment p
JOIN dw.DimPaymentType t ON t.PaymentTypeKey = p.PaymentTypeKey
WHERE p.PaymentStatus IN ('Overdue', 'Scheduled')
GROUP BY t.PaymentTypeName, p.PaymentStatus
ORDER BY p.PaymentStatus, AmountM DESC;
GO

-- Q45. Payment timeliness by payment type (completed inflows).
SELECT t.PaymentTypeName,
       COUNT(*)                                                                AS Payments,
       CAST(100.0 * AVG(CASE WHEN p.DaysLate <= 0 THEN 1.0 ELSE 0 END) AS decimal(5,1)) AS OnOrBeforeDuePct,
       CAST(AVG(p.DaysLate * 1.0) AS decimal(5,1))                             AS AvgDaysLate,
       MAX(p.DaysLate)                                                         AS MaxDaysLate
FROM dw.FactPayment p
JOIN dw.DimPaymentType t ON t.PaymentTypeKey = p.PaymentTypeKey
WHERE p.PaymentStatus = 'Completed' AND p.SignedAmount > 0
GROUP BY t.PaymentTypeName
ORDER BY Payments DESC;
GO

-- Q46. Returned (bounced) earnest-money payments by method.
SELECT ISNULL(p.PaymentMethod, '(none)') AS PaymentMethod,
       COUNT(*)                                                                  AS EarnestMoneyPayments,
       SUM(CASE WHEN p.PaymentStatus = 'Returned' THEN 1 ELSE 0 END)             AS Returned,
       CAST(100.0 * AVG(CASE WHEN p.PaymentStatus = 'Returned' THEN 1.0 ELSE 0 END) AS decimal(5,2)) AS ReturnedPct
FROM dw.FactPayment p
JOIN dw.DimPaymentType t ON t.PaymentTypeKey = p.PaymentTypeKey
WHERE t.PaymentTypeCode = 'EMD'
GROUP BY p.PaymentMethod
ORDER BY ReturnedPct DESC;
GO
