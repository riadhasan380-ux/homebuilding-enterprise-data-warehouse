/* =============================================================================
   Script  : 03_Fictional_Data_Generation/06_Validate_Generated_Data.sql
   Purpose : Business-logic checks on the generated source data. Constraints
             already guarantee keys, domains and single-row rules; these checks
             cover rules that span tables (dates in the right order, money that
             adds up, timelines that agree with each other).
             Every check returns the number of violating rows; 0 = pass.
   ============================================================================= */
USE Homebuilding_Analytics;
GO
SET NOCOUNT ON;
GO

CREATE OR ALTER PROCEDURE gen.usp_ValidateSourceData
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @End date = (SELECT CAST(ConfigValue AS date) FROM gen.Config WHERE ConfigKey = 'DataEndDate');
    DECLARE @r TABLE (CheckID int IDENTITY(1,1), CheckName varchar(120), Violations int);

    INSERT @r SELECT 'Contract signed before the community opened (non-model)', COUNT(*)
    FROM src.SalesTransaction s JOIN src.Home h ON h.HomeID = s.HomeID JOIN src.Community c ON c.CommunityID = h.CommunityID
    WHERE s.ContractDate < c.OpenDate AND s.SaleType <> 'Model';

    INSERT @r SELECT 'Any business date after the snapshot date', COUNT(*)
    FROM (SELECT ContractDate AS d FROM src.SalesTransaction UNION ALL SELECT ActualClosingDate FROM src.SalesTransaction
          UNION ALL SELECT CancellationDate FROM src.SalesCancellation UNION ALL SELECT PaymentDate FROM src.CustomerPayment
          UNION ALL SELECT ActualDate FROM src.ConstructionMilestone UNION ALL SELECT SelectionDate FROM src.DesignSelection
          UNION ALL SELECT StatusStartDate FROM src.HomeInventory) x
    WHERE x.d > @End;

    INSERT @r SELECT 'Cancellation not between contract date and scheduled closing', COUNT(*)
    FROM src.SalesCancellation sc JOIN src.SalesTransaction s ON s.SalesID = sc.SalesID
    WHERE sc.CancellationDate < s.ContractDate OR sc.CancellationDate > s.ScheduledClosingDate OR s.SaleStatus <> 'Cancelled';

    INSERT @r SELECT 'Cancelled contract without a cancellation record', COUNT(*)
    FROM src.SalesTransaction s LEFT JOIN src.SalesCancellation sc ON sc.SalesID = s.SalesID
    WHERE s.SaleStatus = 'Cancelled' AND sc.SalesID IS NULL;

    INSERT @r SELECT 'Closed before construction was completed', COUNT(*)
    FROM src.SalesTransaction s JOIN src.Home h ON h.HomeID = s.HomeID
    WHERE s.SaleStatus = 'Closed' AND (h.ActualCompletionDate IS NULL OR h.ActualCompletionDate > s.ActualClosingDate);

    INSERT @r SELECT 'Resale signed before the previous contract was cancelled', COUNT(*)
    FROM src.SalesTransaction s
    JOIN src.SalesTransaction p ON p.HomeID = s.HomeID AND p.ContractDate < s.ContractDate
    JOIN src.SalesCancellation pc ON pc.SalesID = p.SalesID
    WHERE pc.CancellationDate > s.ContractDate;

    INSERT @r SELECT 'Contract base price differs from the price effective on the contract date', COUNT(*)
    FROM src.SalesTransaction s JOIN src.Home h ON h.HomeID = s.HomeID
    CROSS APPLY (SELECT TOP (1) ph.BasePrice FROM src.HomePriceHistory ph
                 WHERE ph.CommunityID = h.CommunityID AND ph.HomeModelID = h.HomeModelID AND ph.EffectiveDate <= s.ContractDate
                 ORDER BY ph.EffectiveDate DESC) p
    WHERE p.BasePrice <> s.BasePrice;

    INSERT @r SELECT 'Consecutive price-history rows with the same price', COUNT(*)
    FROM (SELECT BasePrice, LAG(BasePrice) OVER (PARTITION BY CommunityID, HomeModelID ORDER BY EffectiveDate) AS Prev
          FROM src.HomePriceHistory) x WHERE x.BasePrice = x.Prev;

    INSERT @r SELECT 'Sales rep not employed on the contract date', COUNT(*)
    FROM src.SalesTransaction s JOIN src.Employee e ON e.EmployeeID = s.SalesRepEmployeeID
    WHERE e.HireDate > s.ContractDate OR e.TerminationDate < s.ContractDate;

    INSERT @r SELECT 'Closed sale where completed inflows <> net sales price', COUNT(*)
    FROM src.SalesTransaction s
    CROSS APPLY (SELECT SUM(p.Amount) AS Paid FROM src.CustomerPayment p JOIN src.PaymentType pt ON pt.PaymentTypeID = p.PaymentTypeID
                 WHERE p.SalesID = s.SalesID AND p.PaymentStatus = 'Completed' AND pt.CashFlowDirection = 1) x
    WHERE s.SaleStatus = 'Closed' AND ISNULL(x.Paid, 0) <> s.NetSalesPrice;

    INSERT @r SELECT 'Refund larger than deposits paid', COUNT(*)
    FROM src.SalesCancellation sc
    CROSS APPLY (SELECT SUM(p.Amount) AS Paid FROM src.CustomerPayment p
                 WHERE p.SalesID = sc.SalesID AND p.PaymentStatus = 'Completed' AND p.PaymentTypeID IN (1,2,3)) x
    WHERE sc.DepositRefundAmount > ISNULL(x.Paid, 0);

    INSERT @r SELECT 'Contract options amount <> sum of its design selections', COUNT(*)
    FROM src.SalesTransaction s
    OUTER APPLY (SELECT SUM(ds.ExtendedPrice) AS Amt FROM src.DesignSelection ds WHERE ds.SalesID = s.SalesID) b
    OUTER APPLY (SELECT SUM(ds.ExtendedPrice) AS Amt FROM src.DesignSelection ds
                 WHERE ds.HomeID = s.HomeID AND ds.SelectedBy = 'Builder' AND ds.SelectionDate <= s.ContractDate) bl
    WHERE s.OptionsAmount <> ISNULL(b.Amt, 0) + CASE WHEN s.SaleType IN ('Spec','Model') THEN ISNULL(bl.Amt, 0) ELSE 0 END;

    INSERT @r SELECT 'Buyer selection dated before its contract or after its cancellation', COUNT(*)
    FROM src.DesignSelection ds JOIN src.SalesTransaction s ON s.SalesID = ds.SalesID
    LEFT JOIN src.SalesCancellation sc ON sc.SalesID = s.SalesID
    WHERE ds.SelectionDate < s.ContractDate OR ds.SelectionDate >= sc.CancellationDate;

    INSERT @r SELECT 'Milestone actual dates out of sequence', COUNT(*)
    FROM (SELECT cm.ActualDate, LAG(cm.ActualDate) OVER (PARTITION BY cm.HomeID ORDER BY mt.SequenceNumber) AS PrevActual
          FROM src.ConstructionMilestone cm JOIN src.MilestoneType mt ON mt.MilestoneTypeID = cm.MilestoneTypeID) x
    WHERE x.ActualDate < x.PrevActual;

    INSERT @r SELECT 'Started home without exactly 8 milestones', COUNT(*)
    FROM src.Home h LEFT JOIN src.ConstructionMilestone cm ON cm.HomeID = h.HomeID
    WHERE h.ConstructionStartDate IS NOT NULL GROUP BY h.HomeID HAVING COUNT(cm.MilestoneID) <> 8;

    INSERT @r SELECT 'Completion date on home <> final milestone actual date', COUNT(*)
    FROM src.Home h JOIN src.ConstructionMilestone cm ON cm.HomeID = h.HomeID AND cm.MilestoneTypeID = 8
    WHERE ISNULL(h.ActualCompletionDate, '1900-01-01') <> ISNULL(cm.ActualDate, '1900-01-01');

    INSERT @r SELECT 'Final cost posted before the related milestone was reached', COUNT(*)
    FROM src.ConstructionCost cc
    JOIN src.MilestoneType mt ON mt.RelatedCostCategoryID = cc.CostCategoryID AND mt.MilestoneTypeID IN (2,3,4,5,7,8)
    JOIN src.ConstructionMilestone cm ON cm.HomeID = cc.HomeID AND cm.MilestoneTypeID = mt.MilestoneTypeID
    WHERE cc.CostStatus = 'Final' AND cc.CostCategoryID >= 3 AND (cm.ActualDate IS NULL OR cm.ActualDate > cc.LastPostedDate)
      AND NOT (cc.CostCategoryID = 7 AND mt.MilestoneTypeID = 6);

    INSERT @r SELECT 'Variance PO on a category that is not final', COUNT(*)
    FROM src.PurchaseOrder po JOIN src.ConstructionCost cc ON cc.HomeID = po.HomeID AND cc.CostCategoryID = po.CostCategoryID
    WHERE po.POType = 'Variance' AND cc.CostStatus <> 'Final';

    INSERT @r SELECT 'Inventory status periods overlap or leave gaps', COUNT(*)
    FROM (SELECT StatusEndDate, LEAD(StatusStartDate) OVER (PARTITION BY HomeID ORDER BY StatusStartDate) AS NextStart
          FROM src.HomeInventory) x
    WHERE x.NextStart IS NOT NULL AND x.StatusEndDate <> x.NextStart;

    INSERT @r SELECT 'Current inventory status disagrees with the contract status', COUNT(*)
    FROM src.HomeInventory i
    LEFT JOIN src.SalesTransaction s ON s.HomeID = i.HomeID AND s.SaleStatus IN ('Pending','Closed')
    WHERE i.StatusEndDate IS NULL
      AND NOT ((s.SaleStatus = 'Closed'  AND i.InventoryStatus = 'Closed')
            OR (s.SaleStatus = 'Pending' AND i.InventoryStatus = 'Under Contract')
            OR (s.SalesID IS NULL        AND i.InventoryStatus IN ('Available Lot','Spec - Under Construction','Spec - Completed','Model Home')));

    INSERT @r SELECT 'Closed non-investor buyer whose address is not the home address', COUNT(*)
    FROM src.SalesTransaction s JOIN src.Customer c ON c.CustomerID = s.CustomerID JOIN src.Home h ON h.HomeID = s.HomeID
    WHERE s.SaleStatus = 'Closed' AND c.BuyerType <> 'Investor'
      AND (c.AddressLine1 <> h.StreetAddress);

    INSERT @r SELECT 'ModifiedDate earlier than CreatedDate (transaction tables)', COUNT(*)
    FROM (SELECT CreatedDate, ModifiedDate FROM src.SalesTransaction UNION ALL SELECT CreatedDate, ModifiedDate FROM src.Home
          UNION ALL SELECT CreatedDate, ModifiedDate FROM src.Customer UNION ALL SELECT CreatedDate, ModifiedDate FROM src.CustomerPayment
          UNION ALL SELECT CreatedDate, ModifiedDate FROM src.ConstructionCost UNION ALL SELECT CreatedDate, ModifiedDate FROM src.PurchaseOrder
          UNION ALL SELECT CreatedDate, ModifiedDate FROM src.DesignSelection UNION ALL SELECT CreatedDate, ModifiedDate FROM src.HomeInventory
          UNION ALL SELECT CreatedDate, ModifiedDate FROM src.ConstructionMilestone UNION ALL SELECT CreatedDate, ModifiedDate FROM src.SalesCancellation) x
    WHERE x.ModifiedDate < x.CreatedDate;

    INSERT @r SELECT 'CreatedDate after the snapshot date', COUNT(*)
    FROM (SELECT CreatedDate FROM src.SalesTransaction UNION ALL SELECT CreatedDate FROM src.CustomerPayment
          UNION ALL SELECT CreatedDate FROM src.ConstructionCost UNION ALL SELECT CreatedDate FROM src.PurchaseOrder
          UNION ALL SELECT CreatedDate FROM src.DesignSelection UNION ALL SELECT CreatedDate FROM src.HomeInventory) x
    WHERE x.CreatedDate >= DATEADD(DAY, 1, CAST(@End AS datetime2(3)));

    SELECT CheckID, CheckName, Violations, CASE WHEN Violations = 0 THEN 'PASS' ELSE 'FAIL' END AS Result
    FROM @r ORDER BY CheckID;
END;
GO

EXEC gen.usp_ValidateSourceData;
GO

/* Profile of the generated business (sanity check of the trends the analysis should find) */
DECLARE @End date = (SELECT CAST(ConfigValue AS date) FROM gen.Config WHERE ConfigKey = 'DataEndDate');

SELECT YEAR(s.ContractDate) AS ContractYear,
       COUNT(*) AS GrossOrders,
       SUM(CASE WHEN s.SaleStatus = 'Cancelled' THEN 1 ELSE 0 END) AS Cancellations,
       CAST(100.0 * SUM(CASE WHEN s.SaleStatus = 'Cancelled' THEN 1 ELSE 0 END) / COUNT(*) AS decimal(5,1)) AS CancelRatePct,
       CAST(AVG(s.BasePrice + s.LotPremium + s.OptionsAmount) AS decimal(12,0)) AS AvgGrossPrice,
       CAST(100.0 * SUM(s.IncentiveAmount) / SUM(s.BasePrice + s.LotPremium + s.OptionsAmount) AS decimal(5,2)) AS IncentivePct,
       CAST(100.0 * SUM(s.OptionsAmount) / SUM(s.BasePrice) AS decimal(5,2)) AS OptionsPctOfBase
FROM src.SalesTransaction s
GROUP BY YEAR(s.ContractDate) ORDER BY ContractYear;

SELECT YEAR(s.ActualClosingDate) AS CloseYear, COUNT(*) AS Closings,
       CAST(SUM(s.NetSalesPrice) / 1e6 AS decimal(10,1)) AS RevenueMM,
       CAST(100.0 * (SUM(s.NetSalesPrice) - SUM(c.TotalCost)) / SUM(s.NetSalesPrice) AS decimal(5,1)) AS GrossMarginPct,
       CAST(AVG(DATEDIFF(DAY, h.ConstructionStartDate, h.ActualCompletionDate) * 1.0) AS decimal(6,1)) AS AvgBuildDays
FROM src.SalesTransaction s
JOIN src.Home h ON h.HomeID = s.HomeID
CROSS APPLY (SELECT SUM(cc.ActualAmount) AS TotalCost FROM src.ConstructionCost cc WHERE cc.HomeID = s.HomeID) c
WHERE s.SaleStatus = 'Closed'
GROUP BY YEAR(s.ActualClosingDate) ORDER BY CloseYear;

SELECT i.InventoryStatus, COUNT(*) AS HomesNow,
       CAST(AVG(DATEDIFF(DAY, i.StatusStartDate, @End) * 1.0) AS decimal(6,1)) AS AvgDaysInStatus
FROM src.HomeInventory i WHERE i.StatusEndDate IS NULL
GROUP BY i.InventoryStatus ORDER BY HomesNow DESC;
GO
