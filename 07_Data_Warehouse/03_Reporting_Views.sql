/* =============================================================================
   Script  : 07_Data_Warehouse/03_Reporting_Views.sql
   Purpose : The rpt schema is the only thing Power BI and ad-hoc users read.
             * One view per dimension and fact, with friendly column names and
               no ETL audit columns.
             * Fact date keys of -1 ("hasn't happened yet") become NULL so Power BI
               relationships don't need an unknown date row. The -1 row is also
               left out of the date view so the date table is contiguous.
             * A few flattened views (sales detail, monthly KPIs, vendor
               scorecard, current inventory) for SQL analysis.
   ============================================================================= */
USE Homebuilding_Analytics;
GO
SET NOCOUNT ON;
GO

/* ------------------------------ dimensions --------------------------------- */
CREATE OR ALTER VIEW rpt.vw_Date AS
SELECT DateKey, FullDate AS [Date], YearNumber AS [Year], QuarterName AS [Quarter], YearQuarter, MonthNumber,
       MonthName, MonthShortName, YearMonth, YearMonthKey, MonthStartDate, MonthEndDate, IsMonthEnd,
       DayOfMonth, DayName, DayOfWeekNumber, IsWeekend, ISOWeek, SellingSeason, IsUSHoliday, HolidayName
FROM dw.DimDate
WHERE DateKey <> -1;
GO

CREATE OR ALTER VIEW rpt.vw_Division AS
SELECT DivisionKey, DivisionCode, DivisionName, RegionName, MarketCity, StateCode, TimeZone, EstablishedDate, IsActive
FROM dw.DimDivision;
GO

CREATE OR ALTER VIEW rpt.vw_Community AS
SELECT CommunityKey, CommunityID, CommunityCode, CommunityName, DivisionName, RegionName, City, StateCode, ZipCode,
       CommunityType, OpenDate, CloseOutDate, TotalLots, HOAMonthlyFee, CommunityStatus,
       EffectiveFrom, EffectiveTo, IsCurrent
FROM dw.DimCommunity;
GO

CREATE OR ALTER VIEW rpt.vw_HomeModel AS
SELECT HomeModelKey, ModelCode, ModelName, Series, SquareFeet, SizeBand, Bedrooms, Bathrooms, Stories, GarageSpaces,
       IntroducedDate, RetiredDate, IsActive
FROM dw.DimHomeModel;
GO

CREATE OR ALTER VIEW rpt.vw_Home AS
SELECT HomeKey, HomeCode, CommunityName, ModelName, LotNumber, StreetAddress, LotSizeSqFt, LotPremium, Elevation,
       HomeType, ReleaseDate, ConstructionStartDate, PlannedCompletionDate, ActualCompletionDate,
       ConstructionStatus, CurrentListPrice,
       DATEDIFF(DAY, ConstructionStartDate, ActualCompletionDate) AS BuildDays
FROM dw.DimHome;
GO

CREATE OR ALTER VIEW rpt.vw_Customer AS
SELECT CustomerKey, CustomerID, CustomerNumber, FullName AS CustomerName, City, StateCode, ZipCode, BuyerType,
       LeadSource, AgeBand, CustomerSince, EffectiveFrom, EffectiveTo, IsCurrent
FROM dw.DimCustomer;
GO

CREATE OR ALTER VIEW rpt.vw_SalesRep AS
SELECT EmployeeKey AS SalesRepKey, EmployeeID, EmployeeNumber, FullName AS SalesRepName, JobTitle, DivisionName,
       ManagerName, PrimaryCommunityName, HireDate, TerminationDate, EmploymentStatus, CommissionRate, AnnualUnitQuota,
       EffectiveFrom, EffectiveTo, IsCurrent
FROM dw.DimEmployee;
GO

CREATE OR ALTER VIEW rpt.vw_SaleProfile AS
SELECT SaleProfileKey, SaleType, FinancingType, FinancingGroup,
       CASE WHEN RealtorInvolved = 1 THEN 'Realtor' ELSE 'No realtor' END AS RealtorFlag, SalesChannel
FROM dw.DimSaleProfile;
GO

CREATE OR ALTER VIEW rpt.vw_CancellationReason AS
SELECT CancellationReasonKey, ReasonName AS CancellationReason, ReasonCategory AS CancellationCategory
FROM dw.DimCancellationReason;
GO

CREATE OR ALTER VIEW rpt.vw_Vendor AS
SELECT VendorKey, VendorNumber, VendorName, Trade, DivisionName, City, StateCode, PaymentTerms, IsActive
FROM dw.DimVendor;
GO

CREATE OR ALTER VIEW rpt.vw_CostCategory AS
SELECT CostCategoryKey, CostCode, CategoryName AS CostCategory, IsVendorPerformed, SortOrder
FROM dw.DimCostCategory;
GO

CREATE OR ALTER VIEW rpt.vw_MilestoneType AS
SELECT MilestoneTypeKey, MilestoneName, SequenceNumber, StandardDayOffset, ConstructionPhase
FROM dw.DimMilestoneType;
GO

CREATE OR ALTER VIEW rpt.vw_DesignOption AS
SELECT OptionKey, OptionCode, OptionName, OptionCategory, UnitOfMeasure, StandardPrice, StandardCost, IsStructural
FROM dw.DimDesignOption;
GO

CREATE OR ALTER VIEW rpt.vw_PaymentType AS
SELECT PaymentTypeKey, PaymentTypeName FROM dw.DimPaymentType;
GO

CREATE OR ALTER VIEW rpt.vw_InventoryStatus AS
SELECT InventoryStatusKey, InventoryStatus, StatusGroup, IsUnsold, SortOrder FROM dw.DimInventoryStatus;
GO

/* -------------------------------- facts ------------------------------------ */
CREATE OR ALTER VIEW rpt.vw_FactSales AS
SELECT SalesID, ContractNumber,
       NULLIF(ContractDateKey, -1)       AS ContractDateKey,
       NULLIF(ScheduledCloseDateKey, -1) AS ScheduledCloseDateKey,
       NULLIF(ActualCloseDateKey, -1)    AS CloseDateKey,
       NULLIF(CancellationDateKey, -1)   AS CancellationDateKey,
       CustomerKey, HomeKey, HomeModelKey, CommunityKey, DivisionKey, SalesRepKey, SaleProfileKey, CancellationReasonKey,
       SaleStatus, BasePrice, LotPremium, OptionsRevenue, GrossSalesPrice, IncentiveAmount, NetSalesPrice,
       EarnestMoneyAmount, HomeCost, GrossProfit, SalesCommission,
       IsClosed, IsCancelled, IsBacklog, DaysToClose, DaysToCancel
FROM dw.FactSales;
GO

CREATE OR ALTER VIEW rpt.vw_FactConstructionCost AS
SELECT ConstructionCostID, HomeKey, CommunityKey, DivisionKey, HomeModelKey, CostCategoryKey,
       NULLIF(StartDateKey, -1) AS StartDateKey, NULLIF(LastPostedDateKey, -1) AS LastPostedDateKey,
       CostStatus, BudgetAmount, CommittedAmount, ActualAmount, VarianceAmount, IsOverBudget
FROM dw.FactConstructionCost;
GO

CREATE OR ALTER VIEW rpt.vw_FactPriceChange AS
SELECT PriceHistoryID, CommunityKey, DivisionKey, HomeModelKey, EffectiveDateKey, ChangeReason, BasePrice,
       PreviousBasePrice, PriceChangeAmount, PriceChangePct, DaysSincePreviousChange, IsInitialPrice
FROM dw.FactPriceChange;
GO

CREATE OR ALTER VIEW rpt.vw_FactInventorySnapshot AS
SELECT SnapshotDateKey, HomeKey, CommunityKey, DivisionKey, HomeModelKey, InventoryStatusKey, ListPrice,
       DaysInStatus, DaysSinceCompletion, IsUnsold, IsCompletedUnsold, HomeCount
FROM dw.FactInventorySnapshot;
GO

CREATE OR ALTER VIEW rpt.vw_FactPayment AS
SELECT PaymentID, PaymentReference, ContractNumber, SalesID, CustomerKey, CommunityKey, DivisionKey, PaymentTypeKey,
       NULLIF(DueDateKey, -1) AS DueDateKey, NULLIF(PaymentDateKey, -1) AS PaymentDateKey,
       PaymentStatus, PaymentMethod, Amount, SignedAmount, DaysLate
FROM dw.FactPayment;
GO

CREATE OR ALTER VIEW rpt.vw_FactPurchaseOrder AS
SELECT POID, PONumber, HomeKey, VendorKey, CostCategoryKey, CommunityKey, DivisionKey,
       NULLIF(IssueDateKey, -1) AS IssueDateKey,
       NULLIF(ScheduledCompletionDateKey, -1) AS ScheduledCompletionDateKey,
       NULLIF(ActualCompletionDateKey, -1) AS ActualCompletionDateKey,
       POType, VarianceReason, POStatus, POAmount, IsVariancePO, CompletionDaysLate, IsOnTime
FROM dw.FactPurchaseOrder;
GO

CREATE OR ALTER VIEW rpt.vw_FactConstructionMilestone AS
SELECT MilestoneID, HomeKey, MilestoneTypeKey, CommunityKey, DivisionKey, HomeModelKey, VendorKey,
       NULLIF(PlannedDateKey, -1) AS PlannedDateKey, NULLIF(ActualDateKey, -1) AS ActualDateKey,
       DelayDays, DelayReason, IsCompleted, IsLate
FROM dw.FactConstructionMilestone;
GO

CREATE OR ALTER VIEW rpt.vw_FactDesignSelection AS
SELECT SelectionID, HomeKey, OptionKey, CommunityKey, DivisionKey, HomeModelKey, CustomerKey,
       NULLIF(SelectionDateKey, -1) AS SelectionDateKey, ContractNumber, SelectedBy, IsChangeOrder,
       Quantity, UnitPrice, ExtendedPrice, ExtendedCost, OptionMargin
FROM dw.FactDesignSelection;
GO

/* --------------------------- analysis views -------------------------------- */
-- One row per contract with the descriptive attributes most questions need.
CREATE OR ALTER VIEW rpt.vw_SalesDetail AS
SELECT f.SalesID, f.ContractNumber, f.SaleStatus,
       cd.FullDate AS ContractDate, sd.FullDate AS ScheduledCloseDate, ad.FullDate AS CloseDate, xd.FullDate AS CancellationDate,
       dv.RegionName, dv.DivisionName, c.CommunityName, c.CommunityType, c.HOAMonthlyFee AS HOAFeeAtContract,
       m.Series, m.ModelName, m.SquareFeet, m.SizeBand, h.HomeCode, h.HomeType,
       cu.CustomerNumber, cu.BuyerType, cu.LeadSource, cu.AgeBand, cu.City AS BuyerCityAtContract,
       r.FullName AS SalesRepName,
       p.SaleType, p.FinancingType, p.FinancingGroup, p.RealtorInvolved, p.SalesChannel,
       cr.ReasonName AS CancellationReason, cr.ReasonCategory AS CancellationCategory,
       f.BasePrice, f.LotPremium, f.OptionsRevenue, f.GrossSalesPrice, f.IncentiveAmount, f.NetSalesPrice,
       f.HomeCost, f.GrossProfit, f.SalesCommission,
       CAST(f.GrossProfit / NULLIF(f.NetSalesPrice, 0) AS decimal(9,4))       AS GrossMarginPct,
       CAST(f.IncentiveAmount / NULLIF(f.GrossSalesPrice, 0) AS decimal(9,4)) AS IncentivePct,
       CAST(f.NetSalesPrice / NULLIF(m.SquareFeet, 0) AS decimal(9,2))        AS NetPricePerSqFt,
       f.IsClosed, f.IsCancelled, f.IsBacklog, f.DaysToClose, f.DaysToCancel
FROM dw.FactSales f
JOIN dw.DimDate cd               ON cd.DateKey = f.ContractDateKey
LEFT JOIN dw.DimDate sd          ON sd.DateKey = NULLIF(f.ScheduledCloseDateKey, -1)
LEFT JOIN dw.DimDate ad          ON ad.DateKey = NULLIF(f.ActualCloseDateKey, -1)
LEFT JOIN dw.DimDate xd          ON xd.DateKey = NULLIF(f.CancellationDateKey, -1)
JOIN dw.DimDivision dv           ON dv.DivisionKey = f.DivisionKey
JOIN dw.DimCommunity c           ON c.CommunityKey = f.CommunityKey
JOIN dw.DimHomeModel m           ON m.HomeModelKey = f.HomeModelKey
JOIN dw.DimHome h                ON h.HomeKey = f.HomeKey
JOIN dw.DimCustomer cu           ON cu.CustomerKey = f.CustomerKey
JOIN dw.DimEmployee r            ON r.EmployeeKey = f.SalesRepKey
JOIN dw.DimSaleProfile p         ON p.SaleProfileKey = f.SaleProfileKey
JOIN dw.DimCancellationReason cr ON cr.CancellationReasonKey = f.CancellationReasonKey;
GO

/* Monthly KPIs per division, using homebuilder definitions:
     gross orders  = contracts signed in the month
     cancellations = contracts cancelled in the month (whenever they were signed)
     net orders    = gross orders - cancellations
     closings      = contracts closed in the month (revenue is recognized here)
     backlog       = signed, not yet closed or cancelled at month-end
   Months run from the first contract through the month of the latest contract. */
CREATE OR ALTER VIEW rpt.vw_MonthlyDivisionKPIs AS
WITH s AS (
    SELECT f.DivisionKey, f.NetSalesPrice, f.GrossProfit, f.IncentiveAmount, f.GrossSalesPrice,
           cd.FullDate AS ContractDate, ad.FullDate AS CloseDate, xd.FullDate AS CancelDate
    FROM dw.FactSales f
    JOIN dw.DimDate cd      ON cd.DateKey = f.ContractDateKey
    LEFT JOIN dw.DimDate ad ON ad.DateKey = NULLIF(f.ActualCloseDateKey, -1)
    LEFT JOIN dw.DimDate xd ON xd.DateKey = NULLIF(f.CancellationDateKey, -1)
),
months AS (
    SELECT d.YearMonthKey, d.YearMonth, d.MonthStartDate, d.MonthEndDate
    FROM dw.DimDate d
    WHERE d.IsMonthEnd = 1
      AND d.MonthEndDate   >= (SELECT MIN(ContractDate) FROM s)
      AND d.MonthStartDate <= (SELECT MAX(ContractDate) FROM s)
),
orders AS (
    SELECT DivisionKey, EOMONTH(ContractDate) AS MonthEndDate, COUNT(*) AS GrossOrders,
           SUM(NetSalesPrice) AS OrderValue, SUM(IncentiveAmount) AS Incentives, SUM(GrossSalesPrice) AS GrossOrderValue
    FROM s GROUP BY DivisionKey, EOMONTH(ContractDate)
),
cancels AS (
    SELECT DivisionKey, EOMONTH(CancelDate) AS MonthEndDate, COUNT(*) AS Cancellations
    FROM s WHERE CancelDate IS NOT NULL GROUP BY DivisionKey, EOMONTH(CancelDate)
),
closings AS (
    SELECT DivisionKey, EOMONTH(CloseDate) AS MonthEndDate, COUNT(*) AS Closings,
           SUM(NetSalesPrice) AS Revenue, SUM(GrossProfit) AS GrossProfit
    FROM s WHERE CloseDate IS NOT NULL GROUP BY DivisionKey, EOMONTH(CloseDate)
),
backlog AS (
    SELECT s.DivisionKey, m.MonthEndDate, COUNT(*) AS BacklogUnits, SUM(s.NetSalesPrice) AS BacklogValue
    FROM months m
    JOIN s ON s.ContractDate <= m.MonthEndDate
          AND (s.CloseDate  IS NULL OR s.CloseDate  > m.MonthEndDate)
          AND (s.CancelDate IS NULL OR s.CancelDate > m.MonthEndDate)
    GROUP BY s.DivisionKey, m.MonthEndDate
)
SELECT m.YearMonthKey, m.YearMonth, m.MonthStartDate, m.MonthEndDate, dv.DivisionName, dv.RegionName,
       ISNULL(o.GrossOrders, 0)                                  AS GrossOrders,
       ISNULL(x.Cancellations, 0)                                AS Cancellations,
       ISNULL(o.GrossOrders, 0) - ISNULL(x.Cancellations, 0)     AS NetOrders,
       CAST(ISNULL(x.Cancellations, 0) * 1.0 / NULLIF(o.GrossOrders, 0) AS decimal(9,4)) AS CancellationRate,
       ISNULL(c.Closings, 0)                                     AS Closings,
       ISNULL(c.Revenue, 0)                                      AS Revenue,
       ISNULL(c.GrossProfit, 0)                                  AS GrossProfit,
       CAST(c.GrossProfit / NULLIF(c.Revenue, 0) AS decimal(9,4)) AS GrossMarginPct,
       ISNULL(o.OrderValue, 0)                                   AS OrderValue,
       CAST(o.Incentives / NULLIF(o.GrossOrderValue, 0) AS decimal(9,4)) AS IncentivePct,
       ISNULL(b.BacklogUnits, 0)                                 AS BacklogUnits,
       ISNULL(b.BacklogValue, 0)                                 AS BacklogValue
FROM months m
CROSS JOIN dw.DimDivision dv
LEFT JOIN orders o   ON o.DivisionKey = dv.DivisionKey AND o.MonthEndDate = m.MonthEndDate
LEFT JOIN cancels x  ON x.DivisionKey = dv.DivisionKey AND x.MonthEndDate = m.MonthEndDate
LEFT JOIN closings c ON c.DivisionKey = dv.DivisionKey AND c.MonthEndDate = m.MonthEndDate
LEFT JOIN backlog b  ON b.DivisionKey = dv.DivisionKey AND b.MonthEndDate = m.MonthEndDate
WHERE dv.DivisionKey <> -1;
GO

-- Vendor performance over completed purchase orders.
CREATE OR ALTER VIEW rpt.vw_VendorScorecard AS
SELECT v.VendorKey, v.VendorNumber, v.VendorName, v.Trade, v.DivisionName,
       COUNT(*)                                                         AS PurchaseOrders,
       SUM(CASE WHEN f.IsVariancePO = 1 THEN 1 ELSE 0 END)              AS VariancePOs,
       SUM(f.POAmount)                                                  AS TotalSpend,
       SUM(CASE WHEN f.IsVariancePO = 1 THEN f.POAmount ELSE 0 END)     AS VarianceSpend,
       CAST(SUM(CASE WHEN f.IsVariancePO = 1 THEN f.POAmount ELSE 0 END)
            / NULLIF(SUM(CASE WHEN f.IsVariancePO = 0 THEN f.POAmount ELSE 0 END), 0) AS decimal(9,4)) AS VarianceToOriginalPct,
       SUM(CASE WHEN f.IsOnTime IS NOT NULL THEN 1 ELSE 0 END)          AS CompletedOriginalPOs,
       CAST(AVG(CASE WHEN f.IsOnTime IS NOT NULL THEN CAST(f.IsOnTime AS decimal(5,2)) END) AS decimal(9,4)) AS OnTimeRate,
       CAST(AVG(CASE WHEN f.CompletionDaysLate IS NOT NULL THEN f.CompletionDaysLate * 1.0 END) AS decimal(9,2)) AS AvgDaysLate
FROM dw.FactPurchaseOrder f
JOIN dw.DimVendor v ON v.VendorKey = f.VendorKey
GROUP BY v.VendorKey, v.VendorNumber, v.VendorName, v.Trade, v.DivisionName;
GO

-- Current status of every home that isn't closed. This is an operational, right-now
-- question, so it reads the current status row from the ODS on purpose; the month-end
-- history lives in FactInventorySnapshot.
CREATE OR ALTER VIEW rpt.vw_CurrentInventory AS
SELECT h.HomeKey, h.HomeCode, dv.DivisionName, c.CommunityName, h.ModelName, h.HomeType,
       i.InventoryStatus, st.StatusGroup, i.StatusStartDate, i.ListPrice,
       h.ConstructionStartDate, h.ActualCompletionDate
FROM ods.HomeInventory i
JOIN dw.DimHome h              ON h.HomeID = i.HomeID
JOIN dw.DimCommunity c         ON c.CommunityID = h.CommunityID AND c.IsCurrent = 1
JOIN dw.DimDivision dv         ON dv.DivisionID = c.DivisionID
JOIN dw.DimInventoryStatus st  ON st.InventoryStatus = i.InventoryStatus
WHERE i.StatusEndDate IS NULL AND i.InventoryStatus <> 'Closed';
GO

SELECT s.name AS SchemaName, COUNT(*) AS Views
FROM sys.views v JOIN sys.schemas s ON s.schema_id = v.schema_id
WHERE s.name = 'rpt' GROUP BY s.name;
GO
