/* =============================================================================
   Script  : 07_Data_Warehouse/02_DW_Fact_Tables.sql
   Purpose : Fact tables. Each one has a single, explicit grain.

   Fact                        Grain                                  Type
   --------------------------  -------------------------------------  -----------------------
   FactSales                   one row per sales contract             accumulating snapshot
                               (updated as it closes or cancels)      (contract -> close/cancel)
   FactConstructionCost        home x cost category                   snapshot of job cost
   FactPriceChange             one row per base-price change          transaction
   FactInventorySnapshot       home x month-end while not closed      periodic snapshot
   FactPayment                 one row per customer payment           transaction
   FactPurchaseOrder           one row per purchase order             transaction
   FactConstructionMilestone   home x milestone                       accumulating snapshot
   FactDesignSelection         one row per option selected            transaction

   Revenue rule: homebuilders recognize revenue at closing. "Orders" are counted
   on ContractDateKey; "Revenue/closings" on ActualCloseDateKey.
   Dates that haven't happened yet (e.g. close date of a pending sale) use the
   -1 'Unknown' date member instead of NULL so every foreign key is valid.
   ============================================================================= */
USE Homebuilding_Analytics;
GO
SET NOCOUNT ON;
GO

DROP TABLE IF EXISTS dw.FactSales, dw.FactConstructionCost, dw.FactPriceChange, dw.FactInventorySnapshot, dw.FactPayment,
                     dw.FactPurchaseOrder, dw.FactConstructionMilestone, dw.FactDesignSelection;
GO

CREATE TABLE dw.FactSales (
    SalesID                int           NOT NULL CONSTRAINT PK_FactSales PRIMARY KEY,
    ContractNumber         varchar(20)   NOT NULL,                       -- degenerate dimension
    ContractDateKey        int           NOT NULL CONSTRAINT FK_FactSales_ContractDate  REFERENCES dw.DimDate (DateKey),
    ScheduledCloseDateKey  int           NOT NULL CONSTRAINT FK_FactSales_SchedClose    REFERENCES dw.DimDate (DateKey),
    ActualCloseDateKey     int           NOT NULL CONSTRAINT FK_FactSales_ActualClose   REFERENCES dw.DimDate (DateKey),
    CancellationDateKey    int           NOT NULL CONSTRAINT FK_FactSales_CancelDate    REFERENCES dw.DimDate (DateKey),
    CustomerKey            int           NOT NULL CONSTRAINT FK_FactSales_Customer      REFERENCES dw.DimCustomer (CustomerKey),
    HomeKey                int           NOT NULL CONSTRAINT FK_FactSales_Home          REFERENCES dw.DimHome (HomeKey),
    HomeModelKey           int           NOT NULL CONSTRAINT FK_FactSales_HomeModel     REFERENCES dw.DimHomeModel (HomeModelKey),
    CommunityKey           int           NOT NULL CONSTRAINT FK_FactSales_Community     REFERENCES dw.DimCommunity (CommunityKey),
    DivisionKey            int           NOT NULL CONSTRAINT FK_FactSales_Division      REFERENCES dw.DimDivision (DivisionKey),
    SalesRepKey            int           NOT NULL CONSTRAINT FK_FactSales_SalesRep      REFERENCES dw.DimEmployee (EmployeeKey),
    SaleProfileKey         int           NOT NULL CONSTRAINT FK_FactSales_SaleProfile   REFERENCES dw.DimSaleProfile (SaleProfileKey),
    CancellationReasonKey  int           NOT NULL CONSTRAINT FK_FactSales_CancelReason  REFERENCES dw.DimCancellationReason (CancellationReasonKey),
    SaleStatus             varchar(10)   NOT NULL,
    BasePrice              decimal(12,2) NOT NULL,
    LotPremium             decimal(10,2) NOT NULL,
    OptionsRevenue         decimal(12,2) NOT NULL,
    GrossSalesPrice        decimal(12,2) NOT NULL,      -- base + lot + options
    IncentiveAmount        decimal(12,2) NOT NULL,      -- discounts / concessions
    NetSalesPrice          decimal(12,2) NOT NULL,
    EarnestMoneyAmount     decimal(10,2) NOT NULL,
    HomeCost               decimal(12,2) NULL,          -- total actual job cost; closed sales only
    GrossProfit            decimal(12,2) NULL,          -- net price - job cost; closed sales only
    SalesCommission        decimal(12,2) NULL,          -- net price x rep commission rate; closed sales only
    IsClosed               bit           NOT NULL,
    IsCancelled            bit           NOT NULL,
    IsBacklog              bit           NOT NULL,      -- signed, not yet closed or cancelled
    DaysToClose            int           NULL,
    DaysToCancel           int           NULL,
    DW_InsertedBatchID     int           NOT NULL,
    DW_UpdatedBatchID      int           NOT NULL,
    DW_InsertedAt          datetime2(3)  NOT NULL CONSTRAINT DF_FactSales_InsertedAt DEFAULT (SYSDATETIME()),
    DW_UpdatedAt           datetime2(3)  NOT NULL CONSTRAINT DF_FactSales_UpdatedAt  DEFAULT (SYSDATETIME())
);
CREATE INDEX IX_FactSales_ContractDate ON dw.FactSales (ContractDateKey);
CREATE INDEX IX_FactSales_ActualClose  ON dw.FactSales (ActualCloseDateKey);
CREATE INDEX IX_FactSales_Community    ON dw.FactSales (CommunityKey);
CREATE INDEX IX_FactSales_Customer     ON dw.FactSales (CustomerKey);
CREATE INDEX IX_FactSales_SalesRep     ON dw.FactSales (SalesRepKey);
CREATE INDEX IX_FactSales_Home         ON dw.FactSales (HomeKey);

CREATE TABLE dw.FactConstructionCost (
    ConstructionCostID     int           NOT NULL CONSTRAINT PK_FactConstructionCost PRIMARY KEY,
    HomeKey                int           NOT NULL CONSTRAINT FK_FactCC_Home          REFERENCES dw.DimHome (HomeKey),
    CommunityKey           int           NOT NULL CONSTRAINT FK_FactCC_Community     REFERENCES dw.DimCommunity (CommunityKey),
    DivisionKey            int           NOT NULL CONSTRAINT FK_FactCC_Division      REFERENCES dw.DimDivision (DivisionKey),
    HomeModelKey           int           NOT NULL CONSTRAINT FK_FactCC_HomeModel     REFERENCES dw.DimHomeModel (HomeModelKey),
    CostCategoryKey        int           NOT NULL CONSTRAINT FK_FactCC_CostCategory  REFERENCES dw.DimCostCategory (CostCategoryKey),
    StartDateKey           int           NOT NULL CONSTRAINT FK_FactCC_StartDate     REFERENCES dw.DimDate (DateKey),
    LastPostedDateKey      int           NOT NULL CONSTRAINT FK_FactCC_PostedDate    REFERENCES dw.DimDate (DateKey),
    CostStatus             varchar(12)   NOT NULL,
    BudgetAmount           decimal(12,2) NOT NULL,
    CommittedAmount        decimal(12,2) NOT NULL,      -- original + variance purchase orders
    ActualAmount           decimal(12,2) NULL,
    VarianceAmount         decimal(12,2) NULL,          -- actual - budget, final costs only
    IsOverBudget           bit           NULL,
    DW_InsertedBatchID     int           NOT NULL,
    DW_UpdatedBatchID      int           NOT NULL,
    DW_InsertedAt          datetime2(3)  NOT NULL CONSTRAINT DF_FactCC_InsertedAt DEFAULT (SYSDATETIME()),
    DW_UpdatedAt           datetime2(3)  NOT NULL CONSTRAINT DF_FactCC_UpdatedAt  DEFAULT (SYSDATETIME())
);
CREATE INDEX IX_FactCC_Home         ON dw.FactConstructionCost (HomeKey);
CREATE INDEX IX_FactCC_CostCategory ON dw.FactConstructionCost (CostCategoryKey) INCLUDE (BudgetAmount, ActualAmount, CostStatus);

CREATE TABLE dw.FactPriceChange (
    PriceHistoryID          int           NOT NULL CONSTRAINT PK_FactPriceChange PRIMARY KEY,
    CommunityKey            int           NOT NULL CONSTRAINT FK_FactPC_Community REFERENCES dw.DimCommunity (CommunityKey),
    DivisionKey             int           NOT NULL CONSTRAINT FK_FactPC_Division  REFERENCES dw.DimDivision (DivisionKey),
    HomeModelKey            int           NOT NULL CONSTRAINT FK_FactPC_HomeModel REFERENCES dw.DimHomeModel (HomeModelKey),
    EffectiveDateKey        int           NOT NULL CONSTRAINT FK_FactPC_Date      REFERENCES dw.DimDate (DateKey),
    ChangeReason            varchar(30)   NOT NULL,
    BasePrice               decimal(12,2) NOT NULL,
    PreviousBasePrice       decimal(12,2) NULL,
    PriceChangeAmount       decimal(12,2) NULL,
    PriceChangePct          decimal(9,4)  NULL,
    DaysSincePreviousChange int           NULL,
    IsInitialPrice          bit           NOT NULL,
    DW_InsertedBatchID      int           NOT NULL,
    DW_UpdatedBatchID       int           NOT NULL,
    DW_InsertedAt           datetime2(3)  NOT NULL CONSTRAINT DF_FactPC_InsertedAt DEFAULT (SYSDATETIME()),
    DW_UpdatedAt            datetime2(3)  NOT NULL CONSTRAINT DF_FactPC_UpdatedAt  DEFAULT (SYSDATETIME())
);
CREATE INDEX IX_FactPC_Date ON dw.FactPriceChange (EffectiveDateKey);

CREATE TABLE dw.FactInventorySnapshot (
    SnapshotDateKey        int           NOT NULL CONSTRAINT FK_FactInv_Date      REFERENCES dw.DimDate (DateKey),
    HomeKey                int           NOT NULL CONSTRAINT FK_FactInv_Home      REFERENCES dw.DimHome (HomeKey),
    CommunityKey           int           NOT NULL CONSTRAINT FK_FactInv_Community REFERENCES dw.DimCommunity (CommunityKey),
    DivisionKey            int           NOT NULL CONSTRAINT FK_FactInv_Division  REFERENCES dw.DimDivision (DivisionKey),
    HomeModelKey           int           NOT NULL CONSTRAINT FK_FactInv_HomeModel REFERENCES dw.DimHomeModel (HomeModelKey),
    InventoryStatusKey     int           NOT NULL CONSTRAINT FK_FactInv_Status    REFERENCES dw.DimInventoryStatus (InventoryStatusKey),
    ListPrice              decimal(12,2) NULL,
    DaysInStatus           int           NOT NULL,
    DaysSinceCompletion    int           NULL,          -- only for completed homes
    IsUnsold               bit           NOT NULL,
    IsCompletedUnsold      bit           NOT NULL,      -- finished spec homes without a buyer (aging risk)
    HomeCount              tinyint       NOT NULL CONSTRAINT DF_FactInv_HomeCount DEFAULT (1),
    DW_InsertedBatchID     int           NOT NULL,
    DW_InsertedAt          datetime2(3)  NOT NULL CONSTRAINT DF_FactInv_InsertedAt DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_FactInventorySnapshot PRIMARY KEY (SnapshotDateKey, HomeKey)
);

CREATE TABLE dw.FactPayment (
    PaymentID              int           NOT NULL CONSTRAINT PK_FactPayment PRIMARY KEY,
    PaymentReference       varchar(16)   NOT NULL,
    ContractNumber         varchar(20)   NOT NULL,
    SalesID                int           NOT NULL,
    CustomerKey            int           NOT NULL CONSTRAINT FK_FactPay_Customer    REFERENCES dw.DimCustomer (CustomerKey),
    CommunityKey           int           NOT NULL CONSTRAINT FK_FactPay_Community   REFERENCES dw.DimCommunity (CommunityKey),
    DivisionKey            int           NOT NULL CONSTRAINT FK_FactPay_Division    REFERENCES dw.DimDivision (DivisionKey),
    PaymentTypeKey         int           NOT NULL CONSTRAINT FK_FactPay_PaymentType REFERENCES dw.DimPaymentType (PaymentTypeKey),
    DueDateKey             int           NOT NULL CONSTRAINT FK_FactPay_DueDate     REFERENCES dw.DimDate (DateKey),
    PaymentDateKey         int           NOT NULL CONSTRAINT FK_FactPay_PayDate     REFERENCES dw.DimDate (DateKey),
    PaymentStatus          varchar(10)   NOT NULL,
    PaymentMethod          varchar(15)   NULL,
    Amount                 decimal(12,2) NOT NULL,
    SignedAmount           decimal(12,2) NOT NULL,      -- refunds negative
    DaysLate               int           NULL,          -- payment date - due date (positive = late)
    DW_InsertedBatchID     int           NOT NULL,
    DW_UpdatedBatchID      int           NOT NULL,
    DW_InsertedAt          datetime2(3)  NOT NULL CONSTRAINT DF_FactPay_InsertedAt DEFAULT (SYSDATETIME()),
    DW_UpdatedAt           datetime2(3)  NOT NULL CONSTRAINT DF_FactPay_UpdatedAt  DEFAULT (SYSDATETIME())
);
CREATE INDEX IX_FactPay_Sales ON dw.FactPayment (SalesID);
CREATE INDEX IX_FactPay_Due   ON dw.FactPayment (DueDateKey);

CREATE TABLE dw.FactPurchaseOrder (
    POID                       int           NOT NULL CONSTRAINT PK_FactPurchaseOrder PRIMARY KEY,
    PONumber                   varchar(12)   NOT NULL,
    HomeKey                    int           NOT NULL CONSTRAINT FK_FactPO_Home         REFERENCES dw.DimHome (HomeKey),
    VendorKey                  int           NOT NULL CONSTRAINT FK_FactPO_Vendor       REFERENCES dw.DimVendor (VendorKey),
    CostCategoryKey            int           NOT NULL CONSTRAINT FK_FactPO_CostCategory REFERENCES dw.DimCostCategory (CostCategoryKey),
    CommunityKey               int           NOT NULL CONSTRAINT FK_FactPO_Community    REFERENCES dw.DimCommunity (CommunityKey),
    DivisionKey                int           NOT NULL CONSTRAINT FK_FactPO_Division     REFERENCES dw.DimDivision (DivisionKey),
    IssueDateKey               int           NOT NULL CONSTRAINT FK_FactPO_IssueDate    REFERENCES dw.DimDate (DateKey),
    ScheduledCompletionDateKey int           NOT NULL CONSTRAINT FK_FactPO_SchedDate    REFERENCES dw.DimDate (DateKey),
    ActualCompletionDateKey    int           NOT NULL CONSTRAINT FK_FactPO_ActualDate   REFERENCES dw.DimDate (DateKey),
    POType                     varchar(8)    NOT NULL,
    VarianceReason             varchar(30)   NULL,
    POStatus                   varchar(10)   NOT NULL,
    POAmount                   decimal(12,2) NOT NULL,
    IsVariancePO               bit           NOT NULL,
    CompletionDaysLate         int           NULL,      -- actual - scheduled completion
    IsOnTime                   bit           NULL,
    DW_InsertedBatchID         int           NOT NULL,
    DW_UpdatedBatchID          int           NOT NULL,
    DW_InsertedAt              datetime2(3)  NOT NULL CONSTRAINT DF_FactPO_InsertedAt DEFAULT (SYSDATETIME()),
    DW_UpdatedAt               datetime2(3)  NOT NULL CONSTRAINT DF_FactPO_UpdatedAt  DEFAULT (SYSDATETIME())
);
CREATE INDEX IX_FactPO_Vendor ON dw.FactPurchaseOrder (VendorKey) INCLUDE (POAmount, IsVariancePO, IsOnTime, CompletionDaysLate);
CREATE INDEX IX_FactPO_Home   ON dw.FactPurchaseOrder (HomeKey, CostCategoryKey);

CREATE TABLE dw.FactConstructionMilestone (
    MilestoneID            int           NOT NULL CONSTRAINT PK_FactConstructionMilestone PRIMARY KEY,
    HomeKey                int           NOT NULL CONSTRAINT FK_FactMS_Home          REFERENCES dw.DimHome (HomeKey),
    MilestoneTypeKey       int           NOT NULL CONSTRAINT FK_FactMS_MilestoneType REFERENCES dw.DimMilestoneType (MilestoneTypeKey),
    CommunityKey           int           NOT NULL CONSTRAINT FK_FactMS_Community     REFERENCES dw.DimCommunity (CommunityKey),
    DivisionKey            int           NOT NULL CONSTRAINT FK_FactMS_Division      REFERENCES dw.DimDivision (DivisionKey),
    HomeModelKey           int           NOT NULL CONSTRAINT FK_FactMS_HomeModel     REFERENCES dw.DimHomeModel (HomeModelKey),
    VendorKey              int           NOT NULL CONSTRAINT FK_FactMS_Vendor        REFERENCES dw.DimVendor (VendorKey),
    PlannedDateKey         int           NOT NULL CONSTRAINT FK_FactMS_PlannedDate   REFERENCES dw.DimDate (DateKey),
    ActualDateKey          int           NOT NULL CONSTRAINT FK_FactMS_ActualDate    REFERENCES dw.DimDate (DateKey),
    DelayDays              int           NULL,          -- cumulative slip vs. plan (negative = ahead)
    DelayReason            varchar(25)   NULL,          -- cause of a NEW delay at this milestone
    IsCompleted            bit           NOT NULL,
    IsLate                 bit           NULL,
    DW_InsertedBatchID     int           NOT NULL,
    DW_UpdatedBatchID      int           NOT NULL,
    DW_InsertedAt          datetime2(3)  NOT NULL CONSTRAINT DF_FactMS_InsertedAt DEFAULT (SYSDATETIME()),
    DW_UpdatedAt           datetime2(3)  NOT NULL CONSTRAINT DF_FactMS_UpdatedAt  DEFAULT (SYSDATETIME())
);
CREATE INDEX IX_FactMS_Home ON dw.FactConstructionMilestone (HomeKey);
CREATE INDEX IX_FactMS_Type ON dw.FactConstructionMilestone (MilestoneTypeKey) INCLUDE (DelayDays, IsCompleted, DelayReason);

CREATE TABLE dw.FactDesignSelection (
    SelectionID            int           NOT NULL CONSTRAINT PK_FactDesignSelection PRIMARY KEY,
    HomeKey                int           NOT NULL CONSTRAINT FK_FactDS_Home      REFERENCES dw.DimHome (HomeKey),
    OptionKey              int           NOT NULL CONSTRAINT FK_FactDS_Option    REFERENCES dw.DimDesignOption (OptionKey),
    CommunityKey           int           NOT NULL CONSTRAINT FK_FactDS_Community REFERENCES dw.DimCommunity (CommunityKey),
    DivisionKey            int           NOT NULL CONSTRAINT FK_FactDS_Division  REFERENCES dw.DimDivision (DivisionKey),
    HomeModelKey           int           NOT NULL CONSTRAINT FK_FactDS_HomeModel REFERENCES dw.DimHomeModel (HomeModelKey),
    CustomerKey            int           NOT NULL CONSTRAINT FK_FactDS_Customer  REFERENCES dw.DimCustomer (CustomerKey),
    SelectionDateKey       int           NOT NULL CONSTRAINT FK_FactDS_Date      REFERENCES dw.DimDate (DateKey),
    ContractNumber         varchar(20)   NULL,          -- NULL for builder selections on spec/model homes
    SelectedBy             varchar(7)    NOT NULL,
    IsChangeOrder          bit           NOT NULL,
    Quantity               smallint      NOT NULL,
    UnitPrice              decimal(10,2) NOT NULL,
    ExtendedPrice          decimal(12,2) NOT NULL,
    ExtendedCost           decimal(12,2) NOT NULL,
    OptionMargin           decimal(12,2) NOT NULL,
    DW_InsertedBatchID     int           NOT NULL,
    DW_UpdatedBatchID      int           NOT NULL,
    DW_InsertedAt          datetime2(3)  NOT NULL CONSTRAINT DF_FactDS_InsertedAt DEFAULT (SYSDATETIME()),
    DW_UpdatedAt           datetime2(3)  NOT NULL CONSTRAINT DF_FactDS_UpdatedAt  DEFAULT (SYSDATETIME())
);
CREATE INDEX IX_FactDS_Option ON dw.FactDesignSelection (OptionKey) INCLUDE (ExtendedPrice, ExtendedCost, Quantity);
CREATE INDEX IX_FactDS_Home   ON dw.FactDesignSelection (HomeKey);
GO

SELECT t.name AS FactTable, COUNT(fk.object_id) AS ForeignKeys
FROM sys.tables t LEFT JOIN sys.foreign_keys fk ON fk.parent_object_id = t.object_id
WHERE t.schema_id = SCHEMA_ID('dw') AND t.name LIKE 'Fact%'
GROUP BY t.name ORDER BY t.name;
GO
