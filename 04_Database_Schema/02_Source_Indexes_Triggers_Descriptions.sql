/* =============================================================================
   Script  : 04_Database_Schema/02_Source_Indexes_Triggers_Descriptions.sql
   Purpose : 1) Nonclustered indexes on the source tables:
                - every foreign-key column (join + FK-check performance)
                - business-rule filtered UNIQUE indexes
                - ModifiedDate indexes that support watermark (incremental) extraction
             2) AFTER UPDATE triggers that stamp ModifiedDate automatically
                (generated with dynamic SQL from catalog metadata)
             3) MS_Description extended properties (source for the data dictionary)
   ============================================================================= */
USE Homebuilding_Analytics;
GO
SET NOCOUNT ON;
GO

/* ------------------------------- 1. INDEXES -------------------------------- */
-- Foreign-key support indexes
CREATE NONCLUSTERED INDEX IX_Division_RegionID                 ON src.Division (RegionID);
CREATE NONCLUSTERED INDEX IX_Community_DivisionID              ON src.Community (DivisionID) INCLUDE (CommunityName, CommunityType);
CREATE NONCLUSTERED INDEX IX_CommunityHomeModel_HomeModelID    ON src.CommunityHomeModel (HomeModelID);
CREATE NONCLUSTERED INDEX IX_Employee_DivisionID               ON src.Employee (DivisionID);
CREATE NONCLUSTERED INDEX IX_Employee_ManagerEmployeeID        ON src.Employee (ManagerEmployeeID);
CREATE NONCLUSTERED INDEX IX_SalesRepresentative_Community     ON src.SalesRepresentative (PrimaryCommunityID);
CREATE NONCLUSTERED INDEX IX_Home_CommunityID_HomeModelID      ON src.Home (CommunityID, HomeModelID);
CREATE NONCLUSTERED INDEX IX_HomePriceHistory_ApprovedBy       ON src.HomePriceHistory (ApprovedByEmployeeID);
CREATE NONCLUSTERED INDEX IX_SalesTransaction_HomeID           ON src.SalesTransaction (HomeID);
CREATE NONCLUSTERED INDEX IX_SalesTransaction_CustomerID       ON src.SalesTransaction (CustomerID);
CREATE NONCLUSTERED INDEX IX_SalesTransaction_SalesRep         ON src.SalesTransaction (SalesRepEmployeeID);
CREATE NONCLUSTERED INDEX IX_SalesTransaction_ContractDate     ON src.SalesTransaction (ContractDate) INCLUDE (HomeID, SaleStatus, BasePrice, IncentiveAmount);
CREATE NONCLUSTERED INDEX IX_SalesCancellation_Reason          ON src.SalesCancellation (CancellationReasonID);
CREATE NONCLUSTERED INDEX IX_DesignSelection_HomeID            ON src.DesignSelection (HomeID);
CREATE NONCLUSTERED INDEX IX_DesignSelection_SalesID           ON src.DesignSelection (SalesID) WHERE SalesID IS NOT NULL;
CREATE NONCLUSTERED INDEX IX_DesignSelection_OptionID          ON src.DesignSelection (OptionID);
CREATE NONCLUSTERED INDEX IX_CustomerPayment_SalesID           ON src.CustomerPayment (SalesID);
CREATE NONCLUSTERED INDEX IX_CustomerPayment_PaymentTypeID     ON src.CustomerPayment (PaymentTypeID);
CREATE NONCLUSTERED INDEX IX_Vendor_PrimaryCostCategoryID      ON src.Vendor (PrimaryCostCategoryID);
CREATE NONCLUSTERED INDEX IX_Vendor_DivisionID                 ON src.Vendor (DivisionID);
CREATE NONCLUSTERED INDEX IX_PurchaseOrder_HomeID              ON src.PurchaseOrder (HomeID);
CREATE NONCLUSTERED INDEX IX_PurchaseOrder_VendorID            ON src.PurchaseOrder (VendorID);
CREATE NONCLUSTERED INDEX IX_PurchaseOrder_CostCategoryID      ON src.PurchaseOrder (CostCategoryID);
CREATE NONCLUSTERED INDEX IX_ConstructionCost_CostCategoryID   ON src.ConstructionCost (CostCategoryID);
CREATE NONCLUSTERED INDEX IX_ConstructionMilestone_TypeID      ON src.ConstructionMilestone (MilestoneTypeID);

-- Business-rule filtered unique indexes
-- (a) a customer e-mail may be missing, but when present it must be unique
CREATE UNIQUE NONCLUSTERED INDEX UX_Customer_Email ON src.Customer (Email) WHERE Email IS NOT NULL;
-- (b) a home can have many cancelled contracts but at most ONE live (pending/closed) contract
CREATE UNIQUE NONCLUSTERED INDEX UX_SalesTransaction_OneLiveContractPerHome
    ON src.SalesTransaction (HomeID) WHERE SaleStatus IN ('Pending','Closed');
-- (c) exactly one open (current) inventory status per home
CREATE UNIQUE NONCLUSTERED INDEX UX_HomeInventory_CurrentStatus ON src.HomeInventory (HomeID) WHERE StatusEndDate IS NULL;
GO

-- Watermark indexes: incremental extraction filters on ModifiedDate > @LastWatermark
DECLARE @sql nvarchar(max) = N'';
SELECT @sql += N'CREATE NONCLUSTERED INDEX ' + QUOTENAME(N'IX_' + t.name + N'_ModifiedDate')
             + N' ON src.' + QUOTENAME(t.name) + N' (ModifiedDate);' + CHAR(10)
FROM sys.tables t
WHERE t.schema_id = SCHEMA_ID(N'src')
  AND EXISTS (SELECT 1 FROM sys.columns c WHERE c.object_id = t.object_id AND c.name = N'ModifiedDate');
EXEC sys.sp_executesql @sql;
GO

/* --------------------- 2. ModifiedDate STAMPING TRIGGERS -------------------- */
/* For each src table, generate:
       CREATE TRIGGER src.trg_<Table>_SetModifiedDate ON src.<Table> AFTER UPDATE
   that sets ModifiedDate = SYSDATETIME() for updated rows unless the UPDATE
   statement set ModifiedDate itself.  The PK join is built from sys.index_columns. */
DECLARE @tbl sysname, @pkJoin nvarchar(max), @trg nvarchar(max);
DECLARE t CURSOR LOCAL FAST_FORWARD FOR
    SELECT t.name FROM sys.tables t WHERE t.schema_id = SCHEMA_ID(N'src') ORDER BY t.name;
OPEN t; FETCH NEXT FROM t INTO @tbl;
WHILE @@FETCH_STATUS = 0
BEGIN
    SELECT @pkJoin = STRING_AGG(N't.' + QUOTENAME(c.name) + N' = i.' + QUOTENAME(c.name), N' AND ')
                     WITHIN GROUP (ORDER BY ic.key_ordinal)
    FROM sys.indexes ix
    JOIN sys.index_columns ic ON ic.object_id = ix.object_id AND ic.index_id = ix.index_id
    JOIN sys.columns c        ON c.object_id = ic.object_id AND c.column_id = ic.column_id
    WHERE ix.object_id = OBJECT_ID(N'src.' + QUOTENAME(@tbl)) AND ix.is_primary_key = 1;

    SET @trg = N'CREATE OR ALTER TRIGGER src.' + QUOTENAME(N'trg_' + @tbl + N'_SetModifiedDate')
             + N' ON src.' + QUOTENAME(@tbl) + N' AFTER UPDATE AS
BEGIN
    SET NOCOUNT ON;
    IF UPDATE(ModifiedDate) RETURN;   -- caller stamped it explicitly
    UPDATE t SET ModifiedDate = SYSDATETIME()
    FROM src.' + QUOTENAME(@tbl) + N' AS t JOIN inserted AS i ON ' + @pkJoin + N';
END;';
    EXEC sys.sp_executesql @trg;
    FETCH NEXT FROM t INTO @tbl;
END
CLOSE t; DEALLOCATE t;
GO

/* --------------------------- 3. DESCRIPTIONS -------------------------------- */
DECLARE @d TABLE (Seq int IDENTITY, TableName sysname, ColumnName sysname NULL, Description nvarchar(1000));
INSERT @d (TableName, ColumnName, Description) VALUES
 (N'Region',NULL,N'Operating regions that group divisions (Texas, Southeast, Florida, Mountain West, Midwest & Plains).'),
 (N'Division',NULL,N'The 20 homebuilding divisions (metro markets). Each division runs its own land, sales and construction operations.'),
 (N'Division',N'DivisionCode',N'Three-letter market code (airport-style), e.g. AUS = Austin.'),
 (N'Community',NULL,N'Master-planned communities / subdivisions where homes are sold and built.'),
 (N'Community',N'CommunityType',N'Product segment: Single-Family, Townhome, Active Adult (55+), Luxury Estates.'),
 (N'Community',N'CommunityStatus',N'Coming Soon, Active (selling), Closeout (all lots sold, homes still closing), Sold Out.'),
 (N'Community',N'HOAMonthlyFee',N'Current homeowners association fee per month (USD).'),
 (N'HomeModel',NULL,N'Library of floor plans (home models) offered across the company.'),
 (N'HomeModel',N'Series',N'Product series: Townhome, Classic, Signature, Estate, Villa (55+).'),
 (N'CommunityHomeModel',NULL,N'Bridge table (many-to-many): floor plans offered in each community.'),
 (N'HomePriceHistory',NULL,N'Base-price history per community and floor plan. A new row is written whenever a price changes (effective-dated).'),
 (N'HomePriceHistory',N'EffectiveDate',N'Date the base price takes effect. The price is valid until the next EffectiveDate for the same community/plan.'),
 (N'Home',NULL,N'Every lot/home in the system. A home is built from one floor plan on one lot in one community.'),
 (N'Home',N'HomeCode',N'Business key: <DivisionCode>-<CommunitySeq>-L<LotNumber>.'),
 (N'Home',N'IsSpecHome',N'1 = started by the builder without a buyer (speculative / quick move-in inventory).'),
 (N'Home',N'IsModelHome',N'1 = model home used for marketing; sold at community closeout.'),
 (N'Home',N'ListPrice',N'Current asking price for unsold inventory; NULL when the home is under contract or closed.'),
 (N'HomeInventory',NULL,N'Inventory register: status history of each home as builder inventory (Available Lot, Spec, Model, Under Contract, Closed).'),
 (N'HomeInventory',N'StatusEndDate',N'Date the next status began (exclusive end). NULL = current status.'),
 (N'Employee',NULL,N'Employees across corporate and divisions with a self-referencing manager hierarchy.'),
 (N'Employee',N'ManagerEmployeeID',N'Self-referencing FK to the employee''s manager (supports recursive org-chart queries).'),
 (N'SalesRepresentative',NULL,N'Subtype of Employee holding sales-specific attributes (commission, quota, license, primary community).'),
 (N'Customer',NULL,N'Home buyers (CRM). Address is the current mailing address; it is updated to the new home address at closing.'),
 (N'Customer',N'BuyerType',N'Buyer segment: First-Time Buyer, Move-Up Buyer, Empty Nester, Investor, Relocation.'),
 (N'SalesTransaction',NULL,N'Purchase contracts. One row per contract; a home can have cancelled contracts followed by a new contract.'),
 (N'SalesTransaction',N'SaleType',N'Presale (sold before construction), Spec (builder-started home), Model (model home sale).'),
 (N'SalesTransaction',N'IncentiveAmount',N'Discounts/incentives given to the buyer (price reductions, closing-cost or rate buy-down credits).'),
 (N'SalesTransaction',N'NetSalesPrice',N'Computed: BasePrice + LotPremium + OptionsAmount - IncentiveAmount. Recognized as revenue at closing.'),
 (N'SalesTransaction',N'SaleStatus',N'Pending (in backlog), Closed (revenue recognized), Cancelled.'),
 (N'SalesCancellation',NULL,N'Contract cancellations with reason and deposit refund/forfeiture.'),
 (N'CancellationReason',NULL,N'Lookup of standardized cancellation reasons.'),
 (N'DesignOptionCategory',NULL,N'Design studio option categories (flooring, cabinetry, structural, etc.).'),
 (N'DesignOption',NULL,N'Catalog of design options/upgrades with standard price and cost.'),
 (N'DesignSelection',NULL,N'Options selected for a home: by the buyer (linked to a contract) or by the builder for spec/model homes.'),
 (N'DesignSelection',N'IsChangeOrder',N'1 = selection added after the initial design appointment (change order).'),
 (N'PaymentType',NULL,N'Lookup of customer payment types with cash-flow direction (+1 inflow, -1 refund).'),
 (N'CustomerPayment',NULL,N'Customer deposits, option deposits, change-order payments, closing funds and refunds.'),
 (N'CustomerPayment',N'PaymentStatus',N'Completed, Scheduled (due in the future), Overdue (past due, unpaid), Returned (failed payment).'),
 (N'CostCategory',NULL,N'Job-cost categories (cost codes) used for budgets, purchase orders and actual costs.'),
 (N'Vendor',NULL,N'Trade partners and suppliers. DivisionID NULL = national supplier.'),
 (N'PurchaseOrder',NULL,N'Purchase orders issued to vendors per home and cost category. Variance POs (VPOs) capture cost overruns.'),
 (N'PurchaseOrder',N'POType',N'Original = planned commitment at start; Variance = additional PO for an overrun (VPO).'),
 (N'ConstructionCost',NULL,N'Job-cost ledger: budget vs. actual cost per home per cost category.'),
 (N'ConstructionCost',N'CostStatus',N'Budgeted (no costs posted), In Progress (partially posted), Final (work complete).'),
 (N'MilestoneType',NULL,N'Standard construction schedule milestones and their planned day offsets.'),
 (N'ConstructionMilestone',NULL,N'Planned vs. actual date for each construction milestone of each home.'),
 (N'ConstructionMilestone',N'DelayDays',N'Computed: ActualDate - PlannedDate in days (negative = ahead of schedule).');

DECLARE @i int = 1, @n int = (SELECT MAX(Seq) FROM @d), @tn sysname, @cn sysname, @ds nvarchar(1000);
WHILE @i <= @n
BEGIN
    SELECT @tn = TableName, @cn = ColumnName, @ds = Description FROM @d WHERE Seq = @i;
    EXEC dbo.usp_SetDescription @SchemaName = N'src', @ObjectName = @tn, @ColumnName = @cn, @Description = @ds;
    SET @i += 1;
END
GO

/* Standard audit-column descriptions on every src table */
DECLARE @tbl sysname;
DECLARE c CURSOR LOCAL FAST_FORWARD FOR SELECT name FROM sys.tables WHERE schema_id = SCHEMA_ID(N'src');
OPEN c; FETCH NEXT FROM c INTO @tbl;
WHILE @@FETCH_STATUS = 0
BEGIN
    EXEC dbo.usp_SetDescription N'src', @tbl, N'CreatedDate',  N'Timestamp the row was created in the source application.';
    EXEC dbo.usp_SetDescription N'src', @tbl, N'ModifiedDate', N'Timestamp of the last change. Watermark column for incremental extraction (maintained by trigger).';
    FETCH NEXT FROM c INTO @tbl;
END
CLOSE c; DEALLOCATE c;
GO

SELECT 'Indexes on src' AS Item, COUNT(*) AS Total
FROM sys.indexes i JOIN sys.tables t ON t.object_id = i.object_id
WHERE t.schema_id = SCHEMA_ID('src') AND i.type > 0
UNION ALL
SELECT 'Triggers on src', COUNT(*) FROM sys.triggers tr JOIN sys.tables t ON t.object_id = tr.parent_id WHERE t.schema_id = SCHEMA_ID('src')
UNION ALL
SELECT 'Foreign keys on src', COUNT(*) FROM sys.foreign_keys WHERE schema_id = SCHEMA_ID('src')
UNION ALL
SELECT 'Check constraints on src', COUNT(*) FROM sys.check_constraints WHERE schema_id = SCHEMA_ID('src');
GO
