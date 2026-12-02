/* =============================================================================
   Script  : 06_ETL_Pipelines/07_Incremental_Load_Demo.sql
   Purpose : Simulates source-system activity that arrives after the initial full
             load, runs an incremental batch, and shows what changed downstream.

   What it changes in src (business dates are 2026-11-30, i.e. entered late on the
   last day of the month after the full load ran; ModifiedDate is stamped with the
   current time by the source triggers, which is what the watermark sees):
     1. A pending contract closes. The buyer moves into the new home, so their
        address changes (DimCustomer Type 2) and their phone number is corrected
        (Type 1, applied to every version).
     2. The oldest unsold completed spec home goes under contract to a new buyer.
     3. That community raises its HOA fee (DimCommunity Type 2).
     4. A sales rep transfers to another division (DimEmployee Type 2).
     5. A base-price increase for one community/plan (new FactPriceChange row).
     6. A vendor renews its insurance (DimVendor Type 1).

   Run once, after a successful full load. A guard stops it from being applied
   twice. To start over, rerun the data generation and a full load.
   ============================================================================= */
USE Homebuilding_Analytics;
GO
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

IF NOT EXISTS (SELECT 1 FROM etl.BatchRun WHERE Status = 'Succeeded')
    THROW 50300, 'Run a full load first: EXEC etl.usp_RunPipeline @LoadType = ''Full'';', 1;
IF EXISTS (SELECT 1 FROM src.Customer WHERE Email = N'jordan.whitfield@example.com')
    THROW 50301, 'The demo changes are already in the source. Regenerate the data and run a full load to repeat the demo.', 1;
GO

/* ---------------------------- pick the records ----------------------------- */
DROP TABLE IF EXISTS #demo;
CREATE TABLE #demo (Item varchar(30) PRIMARY KEY, ID1 int NULL, ID2 int NULL, Note nvarchar(200) NULL);

DECLARE @Day date = '2026-11-30';

-- 1. pending sale on a finished home with every deposit collected and all costs final
INSERT #demo (Item, ID1, ID2, Note)
SELECT TOP (1) 'ClosingSale', s.SalesID, s.CustomerID, CONCAT(N'Buyer before: ', c.AddressLine1, N', ', c.City, N' / ', c.Phone)
FROM src.SalesTransaction s
JOIN src.Home h     ON h.HomeID = s.HomeID
JOIN src.Customer c ON c.CustomerID = s.CustomerID
WHERE s.SaleStatus = 'Pending' AND h.ActualCompletionDate <= @Day AND c.BuyerType <> 'Investor'
  AND NOT EXISTS (SELECT 1 FROM src.CustomerPayment p WHERE p.SalesID = s.SalesID AND p.PaymentTypeID IN (1,2,3) AND p.PaymentStatus <> 'Completed')
  AND NOT EXISTS (SELECT 1 FROM src.ConstructionCost cc WHERE cc.HomeID = s.HomeID AND cc.CostStatus <> 'Final')
ORDER BY s.ScheduledClosingDate, s.SalesID;

-- 2. oldest completed spec home still for sale
INSERT #demo (Item, ID1, ID2)
SELECT TOP (1) 'SpecHome', i.HomeID, h.CommunityID
FROM src.HomeInventory i JOIN src.Home h ON h.HomeID = i.HomeID
WHERE i.StatusEndDate IS NULL AND i.InventoryStatus = 'Spec - Completed'
ORDER BY i.StatusStartDate, i.HomeID;

-- 4. the active rep with the most 2026 contracts moves to another division in the same region
INSERT #demo (Item, ID1, ID2, Note)
SELECT TOP (1) 'TransferRep', e.EmployeeID, x.NewDivisionID, CONCAT(N'Rep before: ', d.DivisionName)
FROM src.Employee e
JOIN src.SalesRepresentative sr ON sr.EmployeeID = e.EmployeeID
JOIN src.Division d ON d.DivisionID = e.DivisionID
CROSS APPLY (SELECT TOP (1) d2.DivisionID AS NewDivisionID FROM src.Division d2
             WHERE d2.RegionID = d.RegionID AND d2.DivisionID <> d.DivisionID ORDER BY d2.DivisionID) x
WHERE e.EmploymentStatus = 'Active'
ORDER BY (SELECT COUNT(*) FROM src.SalesTransaction s WHERE s.SalesRepEmployeeID = e.EmployeeID AND s.ContractDate >= '2026-01-01') DESC, e.EmployeeID;

-- 5. community/plan with the most 2026 contracts (other than the spec home's) gets a price increase
INSERT #demo (Item, ID1, ID2)
SELECT TOP (1) 'PriceIncrease', h.CommunityID, h.HomeModelID
FROM src.SalesTransaction s JOIN src.Home h ON h.HomeID = s.HomeID
JOIN src.Community c ON c.CommunityID = h.CommunityID
WHERE s.ContractDate >= '2026-01-01' AND c.CommunityStatus = 'Active'
  AND NOT EXISTS (SELECT 1 FROM #demo d JOIN src.Home sh ON sh.HomeID = d.ID1
                  WHERE d.Item = 'SpecHome' AND sh.CommunityID = h.CommunityID AND sh.HomeModelID = h.HomeModelID)
GROUP BY h.CommunityID, h.HomeModelID
ORDER BY COUNT(*) DESC, h.CommunityID, h.HomeModelID;

-- 6. vendor whose insurance expires soonest
INSERT #demo (Item, ID1)
SELECT TOP (1) 'VendorRenewal', VendorID FROM src.Vendor WHERE IsActive = 1 ORDER BY InsuranceExpirationDate, VendorID;

SELECT * FROM #demo;
GO

/* ---------------------------- before snapshots ----------------------------- */
DROP TABLE IF EXISTS #before;
SELECT 'Nov-2026 inventory snapshot rows' AS Measure, COUNT(*) AS Value
INTO #before
FROM dw.FactInventorySnapshot WHERE SnapshotDateKey = 20261130
UNION ALL SELECT 'FactSales rows', COUNT(*) FROM dw.FactSales
UNION ALL SELECT 'Closed sales in FactSales', SUM(CAST(IsClosed AS int)) FROM dw.FactSales
UNION ALL SELECT 'FactPriceChange rows', COUNT(*) FROM dw.FactPriceChange
UNION ALL SELECT 'DimCustomer rows', COUNT(*) FROM dw.DimCustomer
UNION ALL SELECT 'DimCommunity rows', COUNT(*) FROM dw.DimCommunity
UNION ALL SELECT 'DimEmployee rows', COUNT(*) FROM dw.DimEmployee;
GO

/* ------------------------- apply the source changes ------------------------ */
BEGIN TRAN;

DECLARE @Day date = '2026-11-30', @Entered datetime2(3) = '2026-11-30 16:45';
DECLARE @SalesID int, @CustomerID int, @HomeID int, @CommunityID int, @RepID int, @NewDivisionID int,
        @NewCustomerID int, @NewSalesID int, @NewPaymentID int, @NewInventoryID int;

-- 1. closing --------------------------------------------------------------
SELECT @SalesID = ID1, @CustomerID = ID2 FROM #demo WHERE Item = 'ClosingSale';
SELECT @HomeID = HomeID FROM src.SalesTransaction WHERE SalesID = @SalesID;

UPDATE src.SalesTransaction SET SaleStatus = 'Closed', ActualClosingDate = @Day WHERE SalesID = @SalesID;

UPDATE src.CustomerPayment
SET DueDate = @Day, PaymentDate = @Day, PaymentStatus = 'Completed', PaymentMethod = 'Wire'
WHERE SalesID = @SalesID AND PaymentTypeID = 4;

UPDATE src.HomeInventory SET StatusEndDate = @Day WHERE HomeID = @HomeID AND StatusEndDate IS NULL;
SELECT @NewInventoryID = MAX(InventoryID) + 1 FROM src.HomeInventory;
INSERT src.HomeInventory (InventoryID, HomeID, InventoryStatus, StatusStartDate, StatusEndDate, ListPrice, CreatedDate)
VALUES (@NewInventoryID, @HomeID, 'Closed', @Day, NULL, NULL, @Entered);

-- the buyer now lives in the new home, and customer care corrects their phone number
UPDATE c
SET AddressLine1 = h.StreetAddress, City = co.City, StateCode = co.StateCode, ZipCode = co.ZipCode,
    Phone = STUFF(c.Phone, LEN(c.Phone) - 1, 2, RIGHT(CONCAT('0', (CAST(RIGHT(c.Phone, 2) AS int) + 7) % 100), 2))
FROM src.Customer c
JOIN src.Home h       ON h.HomeID = @HomeID
JOIN src.Community co ON co.CommunityID = h.CommunityID
WHERE c.CustomerID = @CustomerID;

-- 2. new contract on the aged spec home ----------------------------------
SELECT @HomeID = ID1, @CommunityID = ID2 FROM #demo WHERE Item = 'SpecHome';
SELECT @NewCustomerID = MAX(CustomerID) + 1 FROM src.Customer;
SELECT @NewSalesID    = MAX(SalesID) + 1    FROM src.SalesTransaction;

INSERT src.Customer (CustomerID, CustomerNumber, FirstName, LastName, Email, Phone, AddressLine1, City, StateCode, ZipCode,
                     BuyerType, LeadSource, BirthYear, CreatedDate)
SELECT @NewCustomerID, CONCAT('C', RIGHT(CONCAT('000000', @NewCustomerID), 6)), N'Jordan', N'Whitfield',
       N'jordan.whitfield@example.com',
       CONCAT(LEFT((SELECT TOP (1) cu.Phone FROM src.SalesTransaction s JOIN src.Home h2 ON h2.HomeID = s.HomeID
                    JOIN src.Customer cu ON cu.CustomerID = s.CustomerID WHERE h2.CommunityID = @CommunityID ORDER BY s.SalesID), 6),
              N'555-0142'),
       N'418 Cedar Run Dr', co.City, co.StateCode, co.ZipCode, 'Move-Up Buyer', 'Website', 1986, @Entered
FROM src.Community co WHERE co.CommunityID = @CommunityID;

INSERT src.SalesTransaction (SalesID, ContractNumber, HomeID, CustomerID, SalesRepEmployeeID, ContractDate, SaleType,
                             BasePrice, LotPremium, OptionsAmount, IncentiveAmount, FinancingType, RealtorInvolved,
                             EarnestMoneyAmount, ScheduledClosingDate, ActualClosingDate, SaleStatus, CreatedDate)
SELECT @NewSalesID, CONCAT('SC-2026-', RIGHT(CONCAT('000000', @NewSalesID), 6)), h.HomeID, @NewCustomerID, rep.EmployeeID,
       @Day, 'Spec', p.BasePrice, h.LotPremium, ISNULL(o.Amt, 0),
       -- sold at the current list price; the gap to full price is the incentive
       CASE WHEN p.BasePrice + h.LotPremium + ISNULL(o.Amt, 0) > i.ListPrice
            THEN p.BasePrice + h.LotPremium + ISNULL(o.Amt, 0) - i.ListPrice ELSE 0 END,
       'Conventional', 1, ROUND(i.ListPrice * 0.01, -2), DATEADD(DAY, 30, @Day), NULL, 'Pending', @Entered
FROM src.Home h
JOIN src.HomeInventory i ON i.HomeID = h.HomeID AND i.StatusEndDate IS NULL
CROSS APPLY (SELECT TOP (1) ph.BasePrice FROM src.HomePriceHistory ph
             WHERE ph.CommunityID = h.CommunityID AND ph.HomeModelID = h.HomeModelID AND ph.EffectiveDate <= @Day
             ORDER BY ph.EffectiveDate DESC) p
OUTER APPLY (SELECT SUM(ds.ExtendedPrice) AS Amt FROM src.DesignSelection ds
             WHERE ds.HomeID = h.HomeID AND ds.SelectedBy = 'Builder' AND ds.SelectionDate <= @Day) o
CROSS APPLY (SELECT TOP (1) e.EmployeeID FROM src.SalesRepresentative sr JOIN src.Employee e ON e.EmployeeID = sr.EmployeeID
             JOIN src.Community c2 ON c2.CommunityID = h.CommunityID
             WHERE e.EmploymentStatus = 'Active' AND e.DivisionID = c2.DivisionID
             ORDER BY CASE WHEN sr.PrimaryCommunityID = h.CommunityID THEN 0 ELSE 1 END, e.EmployeeID) rep
WHERE h.HomeID = @HomeID;

SELECT @NewPaymentID = MAX(PaymentID) + 1 FROM src.CustomerPayment;
INSERT src.CustomerPayment (PaymentID, PaymentReference, SalesID, PaymentTypeID, DueDate, PaymentDate, Amount, PaymentMethod,
                            PaymentStatus, CreatedDate)
SELECT @NewPaymentID, CONCAT('PMT-', RIGHT(CONCAT('00000000', @NewPaymentID), 8)), s.SalesID, 1, @Day, @Day,
       s.EarnestMoneyAmount, 'ACH', 'Completed', @Entered
FROM src.SalesTransaction s WHERE s.SalesID = @NewSalesID
UNION ALL
SELECT @NewPaymentID + 1, CONCAT('PMT-', RIGHT(CONCAT('00000000', @NewPaymentID + 1), 8)), s.SalesID, 4, s.ScheduledClosingDate,
       NULL, s.NetSalesPrice - s.EarnestMoneyAmount, NULL, 'Scheduled', @Entered
FROM src.SalesTransaction s WHERE s.SalesID = @NewSalesID;

UPDATE src.HomeInventory SET StatusEndDate = @Day WHERE HomeID = @HomeID AND StatusEndDate IS NULL;
SELECT @NewInventoryID = MAX(InventoryID) + 1 FROM src.HomeInventory;
INSERT src.HomeInventory (InventoryID, HomeID, InventoryStatus, StatusStartDate, StatusEndDate, ListPrice, CreatedDate)
VALUES (@NewInventoryID, @HomeID, 'Under Contract', @Day, NULL, NULL, @Entered);

-- 3. HOA fee increase in that community -----------------------------------
UPDATE src.Community SET HOAMonthlyFee = HOAMonthlyFee + 15 WHERE CommunityID = @CommunityID;

-- 4. rep transfer -----------------------------------------------------------
SELECT @RepID = ID1, @NewDivisionID = ID2 FROM #demo WHERE Item = 'TransferRep';
UPDATE e
SET DivisionID = @NewDivisionID,
    ManagerEmployeeID = (SELECT TOP (1) m.EmployeeID FROM src.Employee m
                         WHERE m.DivisionID = @NewDivisionID AND m.JobTitle = 'Sales Manager' AND m.EmploymentStatus = 'Active'
                         ORDER BY m.EmployeeID)
FROM src.Employee e WHERE e.EmployeeID = @RepID;

UPDATE src.SalesRepresentative
SET PrimaryCommunityID = (SELECT TOP (1) c.CommunityID FROM src.Community c
                          WHERE c.DivisionID = @NewDivisionID AND c.CommunityStatus = 'Active' ORDER BY c.CommunityID)
WHERE EmployeeID = @RepID;

-- 5. price increase -----------------------------------------------------------
INSERT src.HomePriceHistory (PriceHistoryID, CommunityID, HomeModelID, EffectiveDate, BasePrice, ChangeReason, ApprovedByEmployeeID, CreatedDate)
SELECT (SELECT MAX(PriceHistoryID) + 1 FROM src.HomePriceHistory), d.ID1, d.ID2, @Day,
       ROUND(p.BasePrice * 1.02, -2), 'Market Adjustment', p.ApprovedByEmployeeID, @Entered
FROM #demo d
CROSS APPLY (SELECT TOP (1) ph.BasePrice, ph.ApprovedByEmployeeID FROM src.HomePriceHistory ph
             WHERE ph.CommunityID = d.ID1 AND ph.HomeModelID = d.ID2 ORDER BY ph.EffectiveDate DESC) p
WHERE d.Item = 'PriceIncrease';

-- 6. vendor insurance renewal ------------------------------------------------
UPDATE v SET InsuranceExpirationDate = DATEADD(YEAR, 1, v.InsuranceExpirationDate)
FROM src.Vendor v JOIN #demo d ON d.ID1 = v.VendorID AND d.Item = 'VendorRenewal';

COMMIT;
PRINT 'Source changes applied.';
GO

-- The source data must still pass its own consistency checks after the changes.
EXEC gen.usp_ValidateSourceData;
GO

/* ------------------------- run the incremental batch ----------------------- */
EXEC etl.usp_RunPipeline @LoadType = 'Incremental', @Notes = N'Incremental demo: late activity on 2026-11-30';
GO

/* ------------------------------- evidence ---------------------------------- */
DECLARE @b int = (SELECT MAX(BatchID) FROM etl.BatchRun);

-- rows extracted per table in this batch (only tables with changes)
SELECT SourceTableName, LowWatermark, HighWatermark, RowsExtracted
FROM etl.BatchExtract WHERE BatchID = @b AND RowsExtracted > 0 ORDER BY SourceTableName;

-- warehouse steps that did work
SELECT StepName, RowsRead, RowsInserted, RowsUpdated, RowsDeleted, Message
FROM etl.vw_BatchSteps
WHERE BatchID = @b AND Layer IN ('DW Dimension', 'DW Fact') AND (ISNULL(RowsInserted, 0) + ISNULL(RowsUpdated, 0) + ISNULL(RowsDeleted, 0)) > 0
ORDER BY StepRunID;

-- before / after
SELECT b.Measure, b.Value AS Before,
       CASE b.Measure
            WHEN 'Nov-2026 inventory snapshot rows' THEN (SELECT COUNT(*) FROM dw.FactInventorySnapshot WHERE SnapshotDateKey = 20261130)
            WHEN 'FactSales rows'            THEN (SELECT COUNT(*) FROM dw.FactSales)
            WHEN 'Closed sales in FactSales' THEN (SELECT SUM(CAST(IsClosed AS int)) FROM dw.FactSales)
            WHEN 'FactPriceChange rows'      THEN (SELECT COUNT(*) FROM dw.FactPriceChange)
            WHEN 'DimCustomer rows'          THEN (SELECT COUNT(*) FROM dw.DimCustomer)
            WHEN 'DimCommunity rows'         THEN (SELECT COUNT(*) FROM dw.DimCommunity)
            WHEN 'DimEmployee rows'          THEN (SELECT COUNT(*) FROM dw.DimEmployee) END AS After
FROM #before b;
GO

-- SCD Type 2: the closing buyer has two versions; the sale still points at the version
-- that was current on the contract date, and the phone correction is on both versions.
SELECT c.CustomerKey, c.CustomerID, c.FullName, c.Phone, c.AddressLine1, c.City, c.EffectiveFrom, c.EffectiveTo, c.IsCurrent,
       (SELECT STRING_AGG(f.ContractNumber, ', ') FROM dw.FactSales f WHERE f.CustomerKey = c.CustomerKey) AS SalesOnThisVersion
FROM dw.DimCustomer c
WHERE c.CustomerID = (SELECT ID2 FROM #demo WHERE Item = 'ClosingSale')
ORDER BY c.EffectiveFrom;

SELECT c.CommunityKey, c.CommunityName, c.HOAMonthlyFee, c.EffectiveFrom, c.EffectiveTo, c.IsCurrent,
       (SELECT COUNT(*) FROM dw.FactSales f WHERE f.CommunityKey = c.CommunityKey) AS SalesOnThisVersion
FROM dw.DimCommunity c
WHERE c.CommunityID = (SELECT ID2 FROM #demo WHERE Item = 'SpecHome')
ORDER BY c.EffectiveFrom;

SELECT e.EmployeeKey, e.FullName, e.DivisionName, e.ManagerName, e.PrimaryCommunityName, e.EffectiveFrom, e.EffectiveTo, e.IsCurrent,
       (SELECT COUNT(*) FROM dw.FactSales f WHERE f.SalesRepKey = e.EmployeeKey) AS SalesOnThisVersion
FROM dw.DimEmployee e
WHERE e.EmployeeID = (SELECT ID1 FROM #demo WHERE Item = 'TransferRep')
ORDER BY e.EffectiveFrom;

-- the two contracts as they now look in the warehouse
SELECT f.ContractNumber, f.SaleStatus, f.ContractDateKey, f.ActualCloseDateKey, f.NetSalesPrice, f.IncentiveAmount,
       f.HomeCost, f.GrossProfit, f.IsClosed, f.IsBacklog, f.DW_InsertedBatchID, f.DW_UpdatedBatchID
FROM dw.FactSales f
WHERE f.SalesID IN ((SELECT ID1 FROM #demo WHERE Item = 'ClosingSale'), (SELECT MAX(SalesID) FROM dw.FactSales));

-- the new price row and the one before it
SELECT TOP (2) dc.CommunityName, dm.ModelName, f.EffectiveDateKey, f.BasePrice, f.PreviousBasePrice, f.PriceChangeAmount,
       f.PriceChangePct, f.DaysSincePreviousChange, f.ChangeReason
FROM dw.FactPriceChange f
JOIN dw.DimCommunity dc ON dc.CommunityKey = f.CommunityKey
JOIN dw.DimHomeModel dm ON dm.HomeModelKey = f.HomeModelKey
WHERE dc.CommunityID = (SELECT ID1 FROM #demo WHERE Item = 'PriceIncrease')
  AND dm.HomeModelID = (SELECT ID2 FROM #demo WHERE Item = 'PriceIncrease')
ORDER BY f.EffectiveDateKey DESC;
GO
