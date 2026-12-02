/* =============================================================================
   Script  : 11_Testing_and_Validation/03_Dashboard_KPI_Checks.sql
   Purpose : Recomputes every KPI card on the Power BI report in SQL, so the DAX
             can be checked against an independent calculation.

   Reads the same rpt views the Power BI model imports and applies the same rules
   as the measures in 09_Power_BI/DAX_Measures.md:
     - Year slicer = @Year, all regions/divisions (the report's default view)
     - revenue, closings, margin, price/cost per sq ft: closing date
     - orders and incentive/options %: contract date; cancellations: cancellation date
     - YoY: same calendar days of the prior year, capped at the data's as-of date
     - construction milestones: date reached; job cost: last posting date;
       purchase orders: issue date
     - inventory: last month-end snapshot in the year; months of supply uses net
       orders over the three months ending on that snapshot

   Compare the KpiValue column with the cards on each page. Read-only.
   ============================================================================= */
USE Homebuilding_Analytics;
GO
SET NOCOUNT ON;

DECLARE @Year int = 2026;
DECLARE @From int = @Year * 10000 + 101, @To int = @Year * 10000 + 1231;
DECLARE @AsOf int = (SELECT MAX(ContractDateKey) FROM rpt.vw_FactSales);          -- [Data As Of Key]
DECLARE @CapTo int = CASE WHEN @AsOf < @To THEN @AsOf ELSE @To END;
DECLARE @LYFrom int = @From - 10000, @LYTo int = @CapTo - 10000;                    -- same days last year
DECLARE @Snap int = (SELECT MAX(SnapshotDateKey) FROM rpt.vw_FactInventorySnapshot WHERE SnapshotDateKey BETWEEN @From AND @To);
DECLARE @SnapDate date = CONVERT(date, CAST(@Snap AS char(8)), 112);
DECLARE @M3From int = CONVERT(int, CONVERT(char(8), DATEADD(DAY, 1, EOMONTH(@SnapDate, -3)), 112));

DECLARE @k TABLE (SortOrder int IDENTITY, Page varchar(30), Kpi varchar(40), KpiValue float, Shown varchar(20));

WITH s AS (SELECT * FROM rpt.vw_FactSales),
closed AS (SELECT s.*, m.SquareFeet FROM s JOIN rpt.vw_HomeModel m ON m.HomeModelKey = s.HomeModelKey
           WHERE s.IsClosed = 1 AND s.CloseDateKey BETWEEN @From AND @To),
k AS (
    SELECT
      (SELECT COUNT(*) FROM closed)                                               AS Closings,
      (SELECT SUM(NetSalesPrice) FROM closed)                                     AS Revenue,
      (SELECT SUM(GrossProfit) FROM closed)                                       AS GrossProfit,
      (SELECT SUM(HomeCost) FROM closed)                                          AS HomeCost,
      (SELECT SUM(1.0 * SquareFeet) FROM closed)                                  AS ClosedSqFt,
      (SELECT AVG(1.0 * DaysToClose) FROM closed)                                 AS AvgDaysToClose,
      (SELECT COUNT(*) FROM s WHERE ContractDateKey BETWEEN @From AND @To)        AS GrossOrders,
      (SELECT COUNT(*) FROM s WHERE IsCancelled = 1 AND CancellationDateKey BETWEEN @From AND @To) AS Cancels,
      (SELECT COUNT(*) FROM s WHERE ContractDateKey BETWEEN @LYFrom AND @LYTo)
        - (SELECT COUNT(*) FROM s WHERE IsCancelled = 1 AND CancellationDateKey BETWEEN @LYFrom AND @LYTo) AS NetOrdersLY,
      (SELECT SUM(NetSalesPrice) FROM s WHERE IsClosed = 1 AND CloseDateKey BETWEEN @LYFrom AND @LYTo) AS RevenueLY,
      (SELECT SUM(IncentiveAmount) / SUM(GrossSalesPrice) FROM s WHERE ContractDateKey BETWEEN @From AND @To) AS IncentivePct,
      (SELECT SUM(OptionsRevenue) / SUM(BasePrice) FROM s WHERE IsCancelled = 0 AND ContractDateKey BETWEEN @From AND @To) AS OptionsPct,
      (SELECT COUNT(*) FROM s WHERE ContractDateKey <= @CapTo
              AND (CloseDateKey IS NULL OR CloseDateKey > @CapTo)
              AND (CancellationDateKey IS NULL OR CancellationDateKey > @CapTo)) AS BacklogUnits
)
INSERT @k (Page, Kpi, KpiValue, Shown)
SELECT v.Page, v.Kpi, v.Val, v.Shown FROM k CROSS APPLY (VALUES
    ('1 Executive Overview', 'Revenue',                         CAST(Revenue AS float),                                         '$'),
    ('1 Executive Overview', 'Closings',                        CAST(Closings AS float),                                        '#'),
    ('1 Executive Overview', 'Gross Margin %',                  CAST(GrossProfit / Revenue AS float),                           '%'),
    ('1 Executive Overview', 'Net Orders',                      CAST(GrossOrders - Cancels AS float),                           '#'),
    ('1 Executive Overview', 'Cancellation Rate',               CAST(1.0 * Cancels / GrossOrders AS float),                     '%'),
    ('1 Executive Overview', 'Backlog Units',                   CAST(BacklogUnits AS float),                                    '#'),
    ('1 Executive Overview', 'Revenue YoY % (scorecard total)', CAST(Revenue / RevenueLY - 1 AS float),                         '%'),
    ('2 Sales & Orders', 'Gross Orders',                    CAST(GrossOrders AS float),                                     '#'),
    ('2 Sales & Orders', 'Cancellations',                   CAST(Cancels AS float),                                         '#'),
    ('2 Sales & Orders', 'Net Orders',                      CAST(GrossOrders - Cancels AS float),                           '#'),
    ('2 Sales & Orders', 'Net Orders YoY %',                CAST(1.0 * (GrossOrders - Cancels) / NetOrdersLY - 1 AS float), '%'),
    ('2 Sales & Orders', 'Cancellation Rate',               CAST(1.0 * Cancels / GrossOrders AS float),                     '%'),
    ('2 Sales & Orders', 'Avg Days to Close',               CAST(AvgDaysToClose AS float),                                  '#'),
    ('3 Pricing & Margin', 'Avg Closing Price',               CAST(Revenue / Closings AS float),                              '$'),
    ('3 Pricing & Margin', 'Revenue per Sq Ft',               CAST(Revenue / ClosedSqFt AS float),                            '$'),
    ('3 Pricing & Margin', 'Cost per Sq Ft',                  CAST(HomeCost / ClosedSqFt AS float),                           '$'),
    ('3 Pricing & Margin', 'Gross Margin %',                  CAST(GrossProfit / Revenue AS float),                           '%'),
    ('3 Pricing & Margin', 'Incentive %',                     CAST(IncentivePct AS float),                                    '%'),
    ('3 Pricing & Margin', 'Options % of Base',               CAST(OptionsPct AS float),                                      '%')
) v(Page, Kpi, Val, Shown);

-- Construction: milestones by the date reached, job cost by last posting date
WITH ms AS (
    SELECT f.*, t.SequenceNumber, h.BuildDays
    FROM rpt.vw_FactConstructionMilestone f
    JOIN rpt.vw_MilestoneType t ON t.MilestoneTypeKey = f.MilestoneTypeKey
    JOIN rpt.vw_Home h          ON h.HomeKey = f.HomeKey
    WHERE f.ActualDateKey BETWEEN @From AND @To
),
cc AS (SELECT * FROM rpt.vw_FactConstructionCost WHERE LastPostedDateKey BETWEEN @From AND @To)
INSERT @k (Page, Kpi, KpiValue, Shown)
SELECT v.Page, v.Kpi, v.Val, v.Shown FROM (SELECT
      (SELECT AVG(1.0 * BuildDays) FROM ms WHERE IsCompleted = 1 AND SequenceNumber = 80) AS AvgBuildDays,
      (SELECT COUNT(*) FROM ms WHERE IsCompleted = 1)                                     AS Completed,
      (SELECT AVG(1.0 * DelayDays) FROM ms WHERE IsCompleted = 1)                         AS AvgDelay,
      (SELECT COUNT(*) FROM ms WHERE IsLate = 1)                                          AS LateCnt,
      (SELECT SUM(VarianceAmount) FROM cc)                                                AS CostVar,
      (SELECT SUM(BudgetAmount) FROM cc WHERE CostStatus = 'Final')                       AS FinalBudget
) x CROSS APPLY (VALUES
    ('4 Construction', 'Avg Build Days',                  CAST(AvgBuildDays AS float),                                    '#'),
    ('4 Construction', 'Milestones Completed',            CAST(Completed AS float),                                       '#'),
    ('4 Construction', 'Avg Delay Days',                  CAST(AvgDelay AS float),                                        '#'),
    ('4 Construction', 'Late Milestone %',                CAST(1.0 * LateCnt / Completed AS float),                       '%'),
    ('4 Construction', 'Cost Variance',                   CAST(CostVar AS float),                                         '$'),
    ('4 Construction', 'Cost Variance %',                 CAST(CostVar / FinalBudget AS float),                           '%')
) v(Page, Kpi, Val, Shown);

-- Vendors & purchasing: purchase orders by issue date
WITH po AS (SELECT * FROM rpt.vw_FactPurchaseOrder WHERE IssueDateKey BETWEEN @From AND @To)
INSERT @k (Page, Kpi, KpiValue, Shown)
SELECT v.Page, v.Kpi, v.Val, v.Shown FROM (SELECT
      (SELECT SUM(POAmount) FROM po)                                   AS Spend,
      (SELECT SUM(POAmount) FROM po WHERE IsVariancePO = 1)            AS VarSpend,
      (SELECT SUM(POAmount) FROM po WHERE IsVariancePO = 0)            AS OrigSpend,
      (SELECT 1.0 * SUM(CASE WHEN IsOnTime = 1 THEN 1 ELSE 0 END) / COUNT(IsOnTime) FROM po) AS OnTime,
      (SELECT AVG(1.0 * CompletionDaysLate) FROM po)                   AS DaysLate
) x CROSS APPLY (VALUES
    ('5 Vendors & Purchasing', 'PO Spend',                        CAST(Spend AS float),                                           '$'),
    ('5 Vendors & Purchasing', 'Variance PO Spend',               CAST(VarSpend AS float),                                        '$'),
    ('5 Vendors & Purchasing', 'Variance % of Original',          CAST(VarSpend / OrigSpend AS float),                            '%'),
    ('5 Vendors & Purchasing', 'PO On-Time %',                    CAST(OnTime AS float),                                          '%'),
    ('5 Vendors & Purchasing', 'Avg Days Late',                   CAST(DaysLate AS float),                                        '#')
) v(Page, Kpi, Val, Shown);

-- Inventory: last month-end snapshot in the year
WITH inv AS (
    SELECT f.*, st.InventoryStatus
    FROM rpt.vw_FactInventorySnapshot f
    JOIN rpt.vw_InventoryStatus st ON st.InventoryStatusKey = f.InventoryStatusKey
    WHERE f.SnapshotDateKey = @Snap
)
INSERT @k (Page, Kpi, KpiValue, Shown)
SELECT v.Page, v.Kpi, v.Val, v.Shown FROM (SELECT
      (SELECT SUM(HomeCount) FROM inv)                                                    AS Homes,
      (SELECT SUM(HomeCount) FROM inv WHERE IsUnsold = 1)                                 AS Unsold,
      (SELECT SUM(HomeCount) FROM inv WHERE InventoryStatus IN ('Spec - Under Construction', 'Spec - Completed')) AS UnsoldStarted,
      (SELECT SUM(HomeCount) FROM inv WHERE IsCompletedUnsold = 1)                        AS CompletedUnsold,
      (SELECT SUM(HomeCount) FROM inv WHERE IsCompletedUnsold = 1 AND DaysSinceCompletion > 90) AS Aged,
      (SELECT COUNT(*) FROM rpt.vw_FactSales WHERE ContractDateKey BETWEEN @M3From AND @Snap)
        - (SELECT COUNT(*) FROM rpt.vw_FactSales WHERE IsCancelled = 1 AND CancellationDateKey BETWEEN @M3From AND @Snap) AS NetOrders3M
) x CROSS APPLY (VALUES
    ('6 Inventory', 'Homes in Inventory',              CAST(Homes AS float),                                           '#'),
    ('6 Inventory', 'Unsold Homes',                    CAST(Unsold AS float),                                          '#'),
    ('6 Inventory', 'Unsold Started Homes',            CAST(UnsoldStarted AS float),                                   '#'),
    ('6 Inventory', 'Completed Unsold Specs',          CAST(CompletedUnsold AS float),                                 '#'),
    ('6 Inventory', 'Aged Specs 90+ Days',             CAST(Aged AS float),                                            '#'),
    ('6 Inventory', 'Months of Supply',                CAST(UnsoldStarted / (NetOrders3M / 3.0) AS float),             '#')
) v(Page, Kpi, Val, Shown);

-- Customers page: gross orders by buyer type (bar chart)
INSERT @k (Page, Kpi, KpiValue, Shown)
SELECT '7 Customers & Sales Reps', 'Gross Orders - ' + c.BuyerType, COUNT(*), '#'
FROM rpt.vw_FactSales f
JOIN rpt.vw_Customer c ON c.CustomerKey = f.CustomerKey
WHERE f.ContractDateKey BETWEEN @From AND @To
GROUP BY c.BuyerType
ORDER BY COUNT(*) DESC;

SELECT @Year AS ReportYear, @AsOf AS DataAsOfKey, @LYFrom AS PriorYearFrom, @LYTo AS PriorYearTo, @Snap AS InventorySnapshotKey;

SELECT Page, Kpi,
       CASE Shown WHEN '%' THEN FORMAT(KpiValue, 'P2')
                  WHEN '$' THEN FORMAT(KpiValue, 'C2', 'en-US')
                  ELSE FORMAT(KpiValue, 'N2') END AS KpiValue
FROM @k
ORDER BY SortOrder;
GO
