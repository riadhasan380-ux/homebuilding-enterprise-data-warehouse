/* =============================================================================
   Script  : 08_SQL_Analytics/01_SQL_Fundamentals.sql
   Purpose : Core SQL on the project data, from single-table queries to joins.
             Each example answers a small, real question about the business.
             Most use the ods schema (cleaned operational data) because its
             tables look like a typical application database.
   ============================================================================= */
USE Homebuilding_Analytics;
GO
SET NOCOUNT ON;
GO

/* ------------------------------ selecting ---------------------------------- */
-- 1.01 SELECT / ORDER BY / TOP: the ten most expensive plans by square footage.
SELECT TOP (10) ModelCode, ModelName, Series, SquareFeet, Bedrooms, Bathrooms
FROM ods.HomeModel
ORDER BY SquareFeet DESC, ModelCode;

-- 1.02 DISTINCT: which community types exist?
SELECT DISTINCT CommunityType FROM ods.Community ORDER BY CommunityType;

-- 1.03 WHERE with AND / OR / IN / BETWEEN: 2025 FHA or VA contracts between $300k and $400k.
SELECT ContractNumber, ContractDate, FinancingType, NetSalesPrice
FROM ods.SalesTransaction
WHERE ContractDate >= '2025-01-01' AND ContractDate < '2026-01-01'
  AND FinancingType IN ('FHA', 'VA')
  AND NetSalesPrice BETWEEN 300000 AND 400000
ORDER BY ContractDate;

-- 1.04 LIKE: vendors whose name says they do roofing.
SELECT VendorNumber, VendorName, City, StateCode
FROM ods.Vendor
WHERE VendorName LIKE '%Roofing%'
ORDER BY VendorName;

-- 1.05 IS NULL: started homes that aren't finished yet.
SELECT HomeCode, ConstructionStartDate, PlannedCompletionDate
FROM ods.Home
WHERE ConstructionStartDate IS NOT NULL AND ActualCompletionDate IS NULL
ORDER BY PlannedCompletionDate;

-- 1.06 Calculated columns and aliases: price per square foot of every plan's base price
--      in one community.
SELECT TOP (10) c.CommunityName, m.ModelName, p.BasePrice, m.SquareFeet,
       CAST(p.BasePrice / m.SquareFeet AS decimal(7,2)) AS PricePerSqFt
FROM ods.HomePriceHistory p
JOIN ods.HomeModel m ON m.HomeModelID = p.HomeModelID
JOIN ods.Community c ON c.CommunityID = p.CommunityID
WHERE p.CommunityID = 1
ORDER BY p.EffectiveDate DESC;

/* ------------------------- functions on values ----------------------------- */
-- 1.07 String functions: build a display name and pull the area code out of a phone number.
SELECT TOP (5) CustomerNumber,
       CONCAT(LastName, ', ', FirstName)             AS DisplayName,
       SUBSTRING(Phone, 2, 3)                         AS AreaCode,
       UPPER(LEFT(Email, CHARINDEX('@', Email) - 1)) AS EmailUser,
       LEN(AddressLine1)                              AS AddressLength
FROM ods.Customer
WHERE Email IS NOT NULL
ORDER BY CustomerID;

-- 1.08 Date functions: how long did the first ten closed sales take to close?
SELECT TOP (10) ContractNumber, ContractDate, ActualClosingDate,
       DATEDIFF(DAY, ContractDate, ActualClosingDate)          AS DaysToClose,
       DATENAME(WEEKDAY, ActualClosingDate)                    AS ClosingWeekday,
       EOMONTH(ActualClosingDate)                              AS ClosingMonthEnd,
       DATEADD(YEAR, 1, ActualClosingDate)                     AS OneYearWarrantyEnds
FROM ods.SalesTransaction
WHERE SaleStatus = 'Closed'
ORDER BY ActualClosingDate;

-- 1.09 CASE: label each contract by price band.
SELECT TOP (10) ContractNumber, NetSalesPrice,
       CASE WHEN NetSalesPrice < 400000 THEN 'Entry'
            WHEN NetSalesPrice < 600000 THEN 'Move-up'
            WHEN NetSalesPrice < 800000 THEN 'Upper move-up'
            ELSE 'Luxury' END AS PriceBand
FROM ods.SalesTransaction
ORDER BY SalesID;

-- 1.10 NULL handling: ISNULL / COALESCE / NULLIF.
SELECT TOP (10) HomeCode,
       COALESCE(ActualCompletionDate, PlannedCompletionDate)     AS BestKnownCompletion,
       ISNULL(CONVERT(varchar(10), ActualCompletionDate, 23), 'not finished') AS CompletionText,
       LotPremium / NULLIF(LotSizeSqFt, 0)                        AS PremiumPerLotSqFt
FROM ods.Home
ORDER BY HomeID DESC;

/* ------------------------------ aggregation -------------------------------- */
-- 1.11 COUNT / SUM / AVG / MIN / MAX over the whole table.
SELECT COUNT(*)                         AS Contracts,
       COUNT(ActualClosingDate)         AS ContractsWithCloseDate,     -- COUNT(column) skips NULLs
       SUM(NetSalesPrice)               AS TotalContractValue,
       AVG(NetSalesPrice)               AS AvgContractValue,
       MIN(ContractDate)                AS FirstContract,
       MAX(ContractDate)                AS LastContract
FROM ods.SalesTransaction;

-- 1.12 GROUP BY: contracts and average price by sale status.
SELECT SaleStatus, COUNT(*) AS Contracts, CAST(AVG(NetSalesPrice) AS decimal(12,0)) AS AvgPrice
FROM ods.SalesTransaction
GROUP BY SaleStatus;

-- 1.13 GROUP BY with HAVING: plans sold more than 250 times.
SELECT m.ModelName, COUNT(*) AS Contracts
FROM ods.SalesTransaction s
JOIN ods.Home h      ON h.HomeID = s.HomeID
JOIN ods.HomeModel m ON m.HomeModelID = h.HomeModelID
GROUP BY m.ModelName
HAVING COUNT(*) > 250
ORDER BY Contracts DESC;

-- 1.14 Conditional aggregation: closed vs cancelled count per year in one row.
SELECT YEAR(ContractDate) AS ContractYear,
       SUM(CASE WHEN SaleStatus = 'Closed'    THEN 1 ELSE 0 END) AS Closed,
       SUM(CASE WHEN SaleStatus = 'Cancelled' THEN 1 ELSE 0 END) AS Cancelled,
       SUM(CASE WHEN SaleStatus = 'Pending'   THEN 1 ELSE 0 END) AS Pending
FROM ods.SalesTransaction
GROUP BY YEAR(ContractDate)
ORDER BY ContractYear;

/* --------------------------------- joins ----------------------------------- */
-- 1.15 INNER JOIN: contracts with the buyer and the community.
SELECT TOP (10) s.ContractNumber, CONCAT(c.FirstName, ' ', c.LastName) AS Buyer, co.CommunityName, s.NetSalesPrice
FROM ods.SalesTransaction s
INNER JOIN ods.Customer c   ON c.CustomerID = s.CustomerID
INNER JOIN ods.Home h       ON h.HomeID = s.HomeID
INNER JOIN ods.Community co ON co.CommunityID = h.CommunityID
ORDER BY s.SalesID;

-- 1.16 LEFT JOIN: every home with its contract, if it has one (unsold homes show NULLs).
SELECT TOP (10) h.HomeCode, h.ConstructionStatus, s.ContractNumber, s.SaleStatus
FROM ods.Home h
LEFT JOIN ods.SalesTransaction s ON s.HomeID = h.HomeID AND s.SaleStatus IN ('Pending', 'Closed')
ORDER BY h.HomeID DESC;

-- 1.17 LEFT JOIN ... IS NULL (anti-join): released homes that have never had a contract.
SELECT COUNT(*) AS NeverContracted
FROM ods.Home h
LEFT JOIN ods.SalesTransaction s ON s.HomeID = h.HomeID
WHERE s.SalesID IS NULL;

-- 1.18 RIGHT JOIN: the same idea written from the other side - cost categories and
--      how many cost lines each has (categories with none would still show).
SELECT cc.CategoryName, COUNT(c.ConstructionCostID) AS CostLines
FROM ods.ConstructionCost c
RIGHT JOIN ods.CostCategory cc ON cc.CostCategoryID = c.CostCategoryID
GROUP BY cc.CategoryName, cc.SortOrder
ORDER BY cc.SortOrder;

-- 1.19 FULL OUTER JOIN: compare plans offered vs plans sold in community 1.
SELECT COALESCE(o.HomeModelID, s.HomeModelID) AS HomeModelID,
       CASE WHEN o.HomeModelID IS NULL THEN 'Sold, no longer offered'
            WHEN s.HomeModelID IS NULL THEN 'Offered, never sold'
            ELSE 'Offered and sold' END AS [Status]
FROM (SELECT HomeModelID FROM ods.CommunityHomeModel WHERE CommunityID = 1 AND IsActive = 1) o
FULL OUTER JOIN (SELECT DISTINCT h.HomeModelID FROM ods.SalesTransaction t JOIN ods.Home h ON h.HomeID = t.HomeID
                 WHERE h.CommunityID = 1) s ON s.HomeModelID = o.HomeModelID
ORDER BY HomeModelID;

-- 1.20 SELF JOIN: each employee with their manager.
SELECT TOP (10) CONCAT(e.FirstName, ' ', e.LastName) AS Employee, e.JobTitle,
       CONCAT(m.FirstName, ' ', m.LastName) AS Manager, m.JobTitle AS ManagerTitle
FROM ods.Employee e
LEFT JOIN ods.Employee m ON m.EmployeeID = e.ManagerEmployeeID
WHERE e.Department = 'Sales'
ORDER BY e.EmployeeID;

-- 1.21 CROSS JOIN: every division x selling season combination (a grid to fill in later).
SELECT d.DivisionCode, x.Season
FROM ods.Division d
CROSS JOIN (VALUES ('Spring'), ('Summer'), ('Fall'), ('Winter')) x(Season)
WHERE d.DivisionCode IN ('HOU', 'AUS')
ORDER BY d.DivisionCode, x.Season;

/* ---------------------------- set operations ------------------------------- */
-- 1.22 UNION vs UNION ALL: one list of every city we have a customer or a vendor in.
SELECT City, StateCode FROM ods.Customer WHERE StateCode = 'TX'
UNION                                               -- removes duplicates
SELECT City, StateCode FROM ods.Vendor WHERE StateCode = 'TX'
ORDER BY City;

-- 1.23 INTERSECT / EXCEPT: customers who signed in both 2024 and 2025, and in 2024 but not 2025.
SELECT CustomerID FROM ods.SalesTransaction WHERE YEAR(ContractDate) = 2024
INTERSECT
SELECT CustomerID FROM ods.SalesTransaction WHERE YEAR(ContractDate) = 2025;

SELECT COUNT(*) AS Signed2024Only
FROM (SELECT CustomerID FROM ods.SalesTransaction WHERE YEAR(ContractDate) = 2024
      EXCEPT
      SELECT CustomerID FROM ods.SalesTransaction WHERE YEAR(ContractDate) = 2025) x;

/* ------------------------------ data changes ------------------------------- */
-- 1.24 INSERT / UPDATE / DELETE, safely inside a transaction that is rolled back,
--      so the data stays untouched.
BEGIN TRAN;
    INSERT ods.CancellationReason (CancellationReasonID, ReasonCode, ReasonName, ReasonCategory, CreatedDate, ModifiedDate,
                                   RowHash, ODS_InsertedBatchID, ODS_UpdatedBatchID)
    VALUES (99, 'TEST', 'Example reason', 'Personal', SYSDATETIME(), SYSDATETIME(), 0x00, 0, 0);
    UPDATE ods.CancellationReason SET ReasonName = 'Example reason (edited)' WHERE CancellationReasonID = 99;
    SELECT CancellationReasonID, ReasonCode, ReasonName FROM ods.CancellationReason WHERE CancellationReasonID = 99;
    DELETE ods.CancellationReason WHERE CancellationReasonID = 99;
ROLLBACK;
SELECT COUNT(*) AS RowsWithID99AfterRollback FROM ods.CancellationReason WHERE CancellationReasonID = 99;
GO
