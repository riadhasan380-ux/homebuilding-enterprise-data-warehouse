/* =============================================================================
   Script  : 05_Staging_and_ODS/01_Staging_Tables.sql
   Purpose : Landing zone for source extracts. One table per source table.
   Design  : - Every business column is NVARCHAR, exactly as a flat-file or API
               extract would arrive. Typing and validation happen on the way to
               the ODS, so a bad value can be rejected and logged instead of
               failing the whole load.
             - Computed source columns (e.g. NetSalesPrice) are not extracted;
               the ODS recalculates them.
             - Staging is transient: each batch truncates and reloads the tables
               it extracts. StgRowID gives every landed row a stable id for
               duplicate/reject logging.
   ============================================================================= */
USE Homebuilding_Analytics;
GO
SET NOCOUNT ON;
GO

DROP TABLE IF EXISTS stg.Region;
CREATE TABLE stg.Region (
    StgRowID                int IDENTITY(1,1) NOT NULL CONSTRAINT PK_stg_Region PRIMARY KEY CLUSTERED,
    BatchID                 int NOT NULL,
    ExtractedAt             datetime2(3) NOT NULL CONSTRAINT DF_stg_Region_ExtractedAt DEFAULT (SYSDATETIME()),
    RegionID                nvarchar(10) NULL,
    RegionCode              nvarchar(33) NULL,
    RegionName              nvarchar(80) NULL,
    CreatedDate             nvarchar(40) NULL,
    ModifiedDate            nvarchar(40) NULL
);
GO

DROP TABLE IF EXISTS stg.Division;
CREATE TABLE stg.Division (
    StgRowID                int IDENTITY(1,1) NOT NULL CONSTRAINT PK_stg_Division PRIMARY KEY CLUSTERED,
    BatchID                 int NOT NULL,
    ExtractedAt             datetime2(3) NOT NULL CONSTRAINT DF_stg_Division_ExtractedAt DEFAULT (SYSDATETIME()),
    DivisionID              nvarchar(10) NULL,
    DivisionCode            nvarchar(33) NULL,
    DivisionName            nvarchar(90) NULL,
    RegionID                nvarchar(10) NULL,
    MarketCity              nvarchar(80) NULL,
    StateCode               nvarchar(32) NULL,
    TimeZone                nvarchar(60) NULL,
    EstablishedDate         nvarchar(30) NULL,
    IsActive                nvarchar(10) NULL,
    CreatedDate             nvarchar(40) NULL,
    ModifiedDate            nvarchar(40) NULL
);
GO

DROP TABLE IF EXISTS stg.CancellationReason;
CREATE TABLE stg.CancellationReason (
    StgRowID                int IDENTITY(1,1) NOT NULL CONSTRAINT PK_stg_CancellationReason PRIMARY KEY CLUSTERED,
    BatchID                 int NOT NULL,
    ExtractedAt             datetime2(3) NOT NULL CONSTRAINT DF_stg_CancellationReason_ExtractedAt DEFAULT (SYSDATETIME()),
    CancellationReasonID    nvarchar(10) NULL,
    ReasonCode              nvarchar(40) NULL,
    ReasonName              nvarchar(90) NULL,
    ReasonCategory          nvarchar(50) NULL,
    CreatedDate             nvarchar(40) NULL,
    ModifiedDate            nvarchar(40) NULL
);
GO

DROP TABLE IF EXISTS stg.PaymentType;
CREATE TABLE stg.PaymentType (
    StgRowID                int IDENTITY(1,1) NOT NULL CONSTRAINT PK_stg_PaymentType PRIMARY KEY CLUSTERED,
    BatchID                 int NOT NULL,
    ExtractedAt             datetime2(3) NOT NULL CONSTRAINT DF_stg_PaymentType_ExtractedAt DEFAULT (SYSDATETIME()),
    PaymentTypeID           nvarchar(10) NULL,
    PaymentTypeCode         nvarchar(35) NULL,
    PaymentTypeName         nvarchar(70) NULL,
    CashFlowDirection       nvarchar(10) NULL,
    CreatedDate             nvarchar(40) NULL,
    ModifiedDate            nvarchar(40) NULL
);
GO

DROP TABLE IF EXISTS stg.CostCategory;
CREATE TABLE stg.CostCategory (
    StgRowID                int IDENTITY(1,1) NOT NULL CONSTRAINT PK_stg_CostCategory PRIMARY KEY CLUSTERED,
    BatchID                 int NOT NULL,
    ExtractedAt             datetime2(3) NOT NULL CONSTRAINT DF_stg_CostCategory_ExtractedAt DEFAULT (SYSDATETIME()),
    CostCategoryID          nvarchar(10) NULL,
    CostCode                nvarchar(34) NULL,
    CategoryName            nvarchar(70) NULL,
    IsVendorPerformed       nvarchar(10) NULL,
    SortOrder               nvarchar(10) NULL,
    CreatedDate             nvarchar(40) NULL,
    ModifiedDate            nvarchar(40) NULL
);
GO

DROP TABLE IF EXISTS stg.MilestoneType;
CREATE TABLE stg.MilestoneType (
    StgRowID                int IDENTITY(1,1) NOT NULL CONSTRAINT PK_stg_MilestoneType PRIMARY KEY CLUSTERED,
    BatchID                 int NOT NULL,
    ExtractedAt             datetime2(3) NOT NULL CONSTRAINT DF_stg_MilestoneType_ExtractedAt DEFAULT (SYSDATETIME()),
    MilestoneTypeID         nvarchar(10) NULL,
    MilestoneCode           nvarchar(40) NULL,
    MilestoneName           nvarchar(80) NULL,
    SequenceNumber          nvarchar(10) NULL,
    StandardDayOffset       nvarchar(10) NULL,
    ConstructionPhase       nvarchar(50) NULL,
    RelatedCostCategoryID   nvarchar(10) NULL,
    CreatedDate             nvarchar(40) NULL,
    ModifiedDate            nvarchar(40) NULL
);
GO

DROP TABLE IF EXISTS stg.DesignOptionCategory;
CREATE TABLE stg.DesignOptionCategory (
    StgRowID                int IDENTITY(1,1) NOT NULL CONSTRAINT PK_stg_DesignOptionCategory PRIMARY KEY CLUSTERED,
    BatchID                 int NOT NULL,
    ExtractedAt             datetime2(3) NOT NULL CONSTRAINT DF_stg_DesignOptionCategory_ExtractedAt DEFAULT (SYSDATETIME()),
    OptionCategoryID        nvarchar(10) NULL,
    CategoryCode            nvarchar(33) NULL,
    CategoryName            nvarchar(70) NULL,
    CreatedDate             nvarchar(40) NULL,
    ModifiedDate            nvarchar(40) NULL
);
GO

DROP TABLE IF EXISTS stg.DesignOption;
CREATE TABLE stg.DesignOption (
    StgRowID                int IDENTITY(1,1) NOT NULL CONSTRAINT PK_stg_DesignOption PRIMARY KEY CLUSTERED,
    BatchID                 int NOT NULL,
    ExtractedAt             datetime2(3) NOT NULL CONSTRAINT DF_stg_DesignOption_ExtractedAt DEFAULT (SYSDATETIME()),
    OptionID                nvarchar(10) NULL,
    OptionCode              nvarchar(40) NULL,
    OptionName              nvarchar(110) NULL,
    OptionCategoryID        nvarchar(10) NULL,
    UnitOfMeasure           nvarchar(40) NULL,
    StandardPrice           nvarchar(40) NULL,
    StandardCost            nvarchar(40) NULL,
    IsStructural            nvarchar(10) NULL,
    IsActive                nvarchar(10) NULL,
    CreatedDate             nvarchar(40) NULL,
    ModifiedDate            nvarchar(40) NULL
);
GO

DROP TABLE IF EXISTS stg.HomeModel;
CREATE TABLE stg.HomeModel (
    StgRowID                int IDENTITY(1,1) NOT NULL CONSTRAINT PK_stg_HomeModel PRIMARY KEY CLUSTERED,
    BatchID                 int NOT NULL,
    ExtractedAt             datetime2(3) NOT NULL CONSTRAINT DF_stg_HomeModel_ExtractedAt DEFAULT (SYSDATETIME()),
    HomeModelID             nvarchar(10) NULL,
    ModelCode               nvarchar(40) NULL,
    ModelName               nvarchar(80) NULL,
    Series                  nvarchar(50) NULL,
    SquareFeet              nvarchar(10) NULL,
    Bedrooms                nvarchar(10) NULL,
    Bathrooms               nvarchar(40) NULL,
    Stories                 nvarchar(10) NULL,
    GarageSpaces            nvarchar(10) NULL,
    IntroducedDate          nvarchar(30) NULL,
    RetiredDate             nvarchar(30) NULL,
    IsActive                nvarchar(10) NULL,
    CreatedDate             nvarchar(40) NULL,
    ModifiedDate            nvarchar(40) NULL
);
GO

DROP TABLE IF EXISTS stg.Community;
CREATE TABLE stg.Community (
    StgRowID                int IDENTITY(1,1) NOT NULL CONSTRAINT PK_stg_Community PRIMARY KEY CLUSTERED,
    BatchID                 int NOT NULL,
    ExtractedAt             datetime2(3) NOT NULL CONSTRAINT DF_stg_Community_ExtractedAt DEFAULT (SYSDATETIME()),
    CommunityID             nvarchar(20) NULL,
    CommunityCode           nvarchar(40) NULL,
    CommunityName           nvarchar(110) NULL,
    DivisionID              nvarchar(10) NULL,
    City                    nvarchar(80) NULL,
    StateCode               nvarchar(32) NULL,
    ZipCode                 nvarchar(35) NULL,
    CommunityType           nvarchar(50) NULL,
    OpenDate                nvarchar(30) NULL,
    CloseOutDate            nvarchar(30) NULL,
    TotalLots               nvarchar(10) NULL,
    HOAMonthlyFee           nvarchar(40) NULL,
    CommunityStatus         nvarchar(45) NULL,
    CreatedDate             nvarchar(40) NULL,
    ModifiedDate            nvarchar(40) NULL
);
GO

DROP TABLE IF EXISTS stg.CommunityHomeModel;
CREATE TABLE stg.CommunityHomeModel (
    StgRowID                int IDENTITY(1,1) NOT NULL CONSTRAINT PK_stg_CommunityHomeModel PRIMARY KEY CLUSTERED,
    BatchID                 int NOT NULL,
    ExtractedAt             datetime2(3) NOT NULL CONSTRAINT DF_stg_CommunityHomeModel_ExtractedAt DEFAULT (SYSDATETIME()),
    CommunityID             nvarchar(20) NULL,
    HomeModelID             nvarchar(10) NULL,
    AddedDate               nvarchar(30) NULL,
    IsActive                nvarchar(10) NULL,
    CreatedDate             nvarchar(40) NULL,
    ModifiedDate            nvarchar(40) NULL
);
GO

DROP TABLE IF EXISTS stg.Employee;
CREATE TABLE stg.Employee (
    StgRowID                int IDENTITY(1,1) NOT NULL CONSTRAINT PK_stg_Employee PRIMARY KEY CLUSTERED,
    BatchID                 int NOT NULL,
    ExtractedAt             datetime2(3) NOT NULL CONSTRAINT DF_stg_Employee_ExtractedAt DEFAULT (SYSDATETIME()),
    EmployeeID              nvarchar(20) NULL,
    EmployeeNumber          nvarchar(40) NULL,
    FirstName               nvarchar(80) NULL,
    LastName                nvarchar(80) NULL,
    Email                   nvarchar(150) NULL,
    Phone                   nvarchar(50) NULL,
    JobTitle                nvarchar(90) NULL,
    Department              nvarchar(60) NULL,
    DivisionID              nvarchar(10) NULL,
    ManagerEmployeeID       nvarchar(20) NULL,
    HireDate                nvarchar(30) NULL,
    TerminationDate         nvarchar(30) NULL,
    EmploymentStatus        nvarchar(42) NULL,
    CreatedDate             nvarchar(40) NULL,
    ModifiedDate            nvarchar(40) NULL
);
GO

DROP TABLE IF EXISTS stg.SalesRepresentative;
CREATE TABLE stg.SalesRepresentative (
    StgRowID                int IDENTITY(1,1) NOT NULL CONSTRAINT PK_stg_SalesRepresentative PRIMARY KEY CLUSTERED,
    BatchID                 int NOT NULL,
    ExtractedAt             datetime2(3) NOT NULL CONSTRAINT DF_stg_SalesRepresentative_ExtractedAt DEFAULT (SYSDATETIME()),
    EmployeeID              nvarchar(20) NULL,
    PrimaryCommunityID      nvarchar(20) NULL,
    CommissionRate          nvarchar(40) NULL,
    AnnualUnitQuota         nvarchar(10) NULL,
    LicenseNumber           nvarchar(50) NULL,
    CreatedDate             nvarchar(40) NULL,
    ModifiedDate            nvarchar(40) NULL
);
GO

DROP TABLE IF EXISTS stg.Customer;
CREATE TABLE stg.Customer (
    StgRowID                int IDENTITY(1,1) NOT NULL CONSTRAINT PK_stg_Customer PRIMARY KEY CLUSTERED,
    BatchID                 int NOT NULL,
    ExtractedAt             datetime2(3) NOT NULL CONSTRAINT DF_stg_Customer_ExtractedAt DEFAULT (SYSDATETIME()),
    CustomerID              nvarchar(20) NULL,
    CustomerNumber          nvarchar(40) NULL,
    FirstName               nvarchar(80) NULL,
    LastName                nvarchar(80) NULL,
    Email                   nvarchar(150) NULL,
    Phone                   nvarchar(50) NULL,
    AddressLine1            nvarchar(130) NULL,
    City                    nvarchar(80) NULL,
    StateCode               nvarchar(32) NULL,
    ZipCode                 nvarchar(35) NULL,
    BuyerType               nvarchar(50) NULL,
    LeadSource              nvarchar(50) NULL,
    BirthYear               nvarchar(10) NULL,
    CreatedDate             nvarchar(40) NULL,
    ModifiedDate            nvarchar(40) NULL
);
GO

DROP TABLE IF EXISTS stg.Home;
CREATE TABLE stg.Home (
    StgRowID                int IDENTITY(1,1) NOT NULL CONSTRAINT PK_stg_Home PRIMARY KEY CLUSTERED,
    BatchID                 int NOT NULL,
    ExtractedAt             datetime2(3) NOT NULL CONSTRAINT DF_stg_Home_ExtractedAt DEFAULT (SYSDATETIME()),
    HomeID                  nvarchar(20) NULL,
    HomeCode                nvarchar(46) NULL,
    CommunityID             nvarchar(20) NULL,
    HomeModelID             nvarchar(10) NULL,
    LotNumber               nvarchar(10) NULL,
    StreetAddress           nvarchar(130) NULL,
    LotSizeSqFt             nvarchar(20) NULL,
    LotPremium              nvarchar(40) NULL,
    Elevation               nvarchar(31) NULL,
    IsSpecHome              nvarchar(10) NULL,
    IsModelHome             nvarchar(10) NULL,
    ReleaseDate             nvarchar(30) NULL,
    ConstructionStartDate   nvarchar(30) NULL,
    PlannedCompletionDate   nvarchar(30) NULL,
    ActualCompletionDate    nvarchar(30) NULL,
    ConstructionStatus      nvarchar(50) NULL,
    ListPrice               nvarchar(40) NULL,
    CreatedDate             nvarchar(40) NULL,
    ModifiedDate            nvarchar(40) NULL
);
GO

DROP TABLE IF EXISTS stg.HomePriceHistory;
CREATE TABLE stg.HomePriceHistory (
    StgRowID                int IDENTITY(1,1) NOT NULL CONSTRAINT PK_stg_HomePriceHistory PRIMARY KEY CLUSTERED,
    BatchID                 int NOT NULL,
    ExtractedAt             datetime2(3) NOT NULL CONSTRAINT DF_stg_HomePriceHistory_ExtractedAt DEFAULT (SYSDATETIME()),
    PriceHistoryID          nvarchar(20) NULL,
    CommunityID             nvarchar(20) NULL,
    HomeModelID             nvarchar(10) NULL,
    EffectiveDate           nvarchar(30) NULL,
    BasePrice               nvarchar(40) NULL,
    ChangeReason            nvarchar(60) NULL,
    ApprovedByEmployeeID    nvarchar(20) NULL,
    CreatedDate             nvarchar(40) NULL,
    ModifiedDate            nvarchar(40) NULL
);
GO

DROP TABLE IF EXISTS stg.HomeInventory;
CREATE TABLE stg.HomeInventory (
    StgRowID                int IDENTITY(1,1) NOT NULL CONSTRAINT PK_stg_HomeInventory PRIMARY KEY CLUSTERED,
    BatchID                 int NOT NULL,
    ExtractedAt             datetime2(3) NOT NULL CONSTRAINT DF_stg_HomeInventory_ExtractedAt DEFAULT (SYSDATETIME()),
    InventoryID             nvarchar(20) NULL,
    HomeID                  nvarchar(20) NULL,
    InventoryStatus         nvarchar(60) NULL,
    StatusStartDate         nvarchar(30) NULL,
    StatusEndDate           nvarchar(30) NULL,
    ListPrice               nvarchar(40) NULL,
    CreatedDate             nvarchar(40) NULL,
    ModifiedDate            nvarchar(40) NULL
);
GO

DROP TABLE IF EXISTS stg.SalesTransaction;
CREATE TABLE stg.SalesTransaction (
    StgRowID                int IDENTITY(1,1) NOT NULL CONSTRAINT PK_stg_SalesTransaction PRIMARY KEY CLUSTERED,
    BatchID                 int NOT NULL,
    ExtractedAt             datetime2(3) NOT NULL CONSTRAINT DF_stg_SalesTransaction_ExtractedAt DEFAULT (SYSDATETIME()),
    SalesID                 nvarchar(20) NULL,
    ContractNumber          nvarchar(50) NULL,
    HomeID                  nvarchar(20) NULL,
    CustomerID              nvarchar(20) NULL,
    SalesRepEmployeeID      nvarchar(20) NULL,
    ContractDate            nvarchar(30) NULL,
    SaleType                nvarchar(40) NULL,
    BasePrice               nvarchar(40) NULL,
    LotPremium              nvarchar(40) NULL,
    OptionsAmount           nvarchar(40) NULL,
    IncentiveAmount         nvarchar(40) NULL,
    FinancingType           nvarchar(45) NULL,
    RealtorInvolved         nvarchar(10) NULL,
    EarnestMoneyAmount      nvarchar(40) NULL,
    ScheduledClosingDate    nvarchar(30) NULL,
    ActualClosingDate       nvarchar(30) NULL,
    SaleStatus              nvarchar(40) NULL,
    CreatedDate             nvarchar(40) NULL,
    ModifiedDate            nvarchar(40) NULL
);
GO

DROP TABLE IF EXISTS stg.SalesCancellation;
CREATE TABLE stg.SalesCancellation (
    StgRowID                int IDENTITY(1,1) NOT NULL CONSTRAINT PK_stg_SalesCancellation PRIMARY KEY CLUSTERED,
    BatchID                 int NOT NULL,
    ExtractedAt             datetime2(3) NOT NULL CONSTRAINT DF_stg_SalesCancellation_ExtractedAt DEFAULT (SYSDATETIME()),
    CancellationID          nvarchar(20) NULL,
    SalesID                 nvarchar(20) NULL,
    CancellationDate        nvarchar(30) NULL,
    CancellationReasonID    nvarchar(10) NULL,
    DepositRefundAmount     nvarchar(40) NULL,
    DepositForfeitedAmount  nvarchar(40) NULL,
    Notes                   nvarchar(230) NULL,
    CreatedDate             nvarchar(40) NULL,
    ModifiedDate            nvarchar(40) NULL
);
GO

DROP TABLE IF EXISTS stg.DesignSelection;
CREATE TABLE stg.DesignSelection (
    StgRowID                int IDENTITY(1,1) NOT NULL CONSTRAINT PK_stg_DesignSelection PRIMARY KEY CLUSTERED,
    BatchID                 int NOT NULL,
    ExtractedAt             datetime2(3) NOT NULL CONSTRAINT DF_stg_DesignSelection_ExtractedAt DEFAULT (SYSDATETIME()),
    SelectionID             nvarchar(20) NULL,
    HomeID                  nvarchar(20) NULL,
    SalesID                 nvarchar(20) NULL,
    OptionID                nvarchar(10) NULL,
    SelectionDate           nvarchar(30) NULL,
    Quantity                nvarchar(10) NULL,
    UnitPrice               nvarchar(40) NULL,
    UnitCost                nvarchar(40) NULL,
    SelectedBy              nvarchar(37) NULL,
    IsChangeOrder           nvarchar(10) NULL,
    CreatedDate             nvarchar(40) NULL,
    ModifiedDate            nvarchar(40) NULL
);
GO

DROP TABLE IF EXISTS stg.CustomerPayment;
CREATE TABLE stg.CustomerPayment (
    StgRowID                int IDENTITY(1,1) NOT NULL CONSTRAINT PK_stg_CustomerPayment PRIMARY KEY CLUSTERED,
    BatchID                 int NOT NULL,
    ExtractedAt             datetime2(3) NOT NULL CONSTRAINT DF_stg_CustomerPayment_ExtractedAt DEFAULT (SYSDATETIME()),
    PaymentID               nvarchar(20) NULL,
    PaymentReference        nvarchar(46) NULL,
    SalesID                 nvarchar(20) NULL,
    PaymentTypeID           nvarchar(10) NULL,
    DueDate                 nvarchar(30) NULL,
    PaymentDate             nvarchar(30) NULL,
    Amount                  nvarchar(40) NULL,
    PaymentMethod           nvarchar(45) NULL,
    PaymentStatus           nvarchar(40) NULL,
    CreatedDate             nvarchar(40) NULL,
    ModifiedDate            nvarchar(40) NULL
);
GO

DROP TABLE IF EXISTS stg.Vendor;
CREATE TABLE stg.Vendor (
    StgRowID                int IDENTITY(1,1) NOT NULL CONSTRAINT PK_stg_Vendor PRIMARY KEY CLUSTERED,
    BatchID                 int NOT NULL,
    ExtractedAt             datetime2(3) NOT NULL CONSTRAINT DF_stg_Vendor_ExtractedAt DEFAULT (SYSDATETIME()),
    VendorID                nvarchar(20) NULL,
    VendorNumber            nvarchar(38) NULL,
    VendorName              nvarchar(130) NULL,
    PrimaryCostCategoryID   nvarchar(10) NULL,
    DivisionID              nvarchar(10) NULL,
    ContactName             nvarchar(110) NULL,
    Phone                   nvarchar(50) NULL,
    Email                   nvarchar(150) NULL,
    City                    nvarchar(80) NULL,
    StateCode               nvarchar(32) NULL,
    PaymentTerms            nvarchar(40) NULL,
    InsuranceExpirationDate nvarchar(30) NULL,
    OnboardedDate           nvarchar(30) NULL,
    IsActive                nvarchar(10) NULL,
    CreatedDate             nvarchar(40) NULL,
    ModifiedDate            nvarchar(40) NULL
);
GO

DROP TABLE IF EXISTS stg.PurchaseOrder;
CREATE TABLE stg.PurchaseOrder (
    StgRowID                int IDENTITY(1,1) NOT NULL CONSTRAINT PK_stg_PurchaseOrder PRIMARY KEY CLUSTERED,
    BatchID                 int NOT NULL,
    ExtractedAt             datetime2(3) NOT NULL CONSTRAINT DF_stg_PurchaseOrder_ExtractedAt DEFAULT (SYSDATETIME()),
    POID                    nvarchar(20) NULL,
    PONumber                nvarchar(42) NULL,
    HomeID                  nvarchar(20) NULL,
    VendorID                nvarchar(20) NULL,
    CostCategoryID          nvarchar(10) NULL,
    POType                  nvarchar(38) NULL,
    VarianceReason          nvarchar(60) NULL,
    IssueDate               nvarchar(30) NULL,
    ScheduledStartDate      nvarchar(30) NULL,
    ScheduledCompletionDate nvarchar(30) NULL,
    ActualCompletionDate    nvarchar(30) NULL,
    POAmount                nvarchar(40) NULL,
    POStatus                nvarchar(40) NULL,
    CreatedDate             nvarchar(40) NULL,
    ModifiedDate            nvarchar(40) NULL
);
GO

DROP TABLE IF EXISTS stg.ConstructionCost;
CREATE TABLE stg.ConstructionCost (
    StgRowID                int IDENTITY(1,1) NOT NULL CONSTRAINT PK_stg_ConstructionCost PRIMARY KEY CLUSTERED,
    BatchID                 int NOT NULL,
    ExtractedAt             datetime2(3) NOT NULL CONSTRAINT DF_stg_ConstructionCost_ExtractedAt DEFAULT (SYSDATETIME()),
    ConstructionCostID      nvarchar(20) NULL,
    HomeID                  nvarchar(20) NULL,
    CostCategoryID          nvarchar(10) NULL,
    BudgetAmount            nvarchar(40) NULL,
    ActualAmount            nvarchar(40) NULL,
    CostStatus              nvarchar(42) NULL,
    LastPostedDate          nvarchar(30) NULL,
    CreatedDate             nvarchar(40) NULL,
    ModifiedDate            nvarchar(40) NULL
);
GO

DROP TABLE IF EXISTS stg.ConstructionMilestone;
CREATE TABLE stg.ConstructionMilestone (
    StgRowID                int IDENTITY(1,1) NOT NULL CONSTRAINT PK_stg_ConstructionMilestone PRIMARY KEY CLUSTERED,
    BatchID                 int NOT NULL,
    ExtractedAt             datetime2(3) NOT NULL CONSTRAINT DF_stg_ConstructionMilestone_ExtractedAt DEFAULT (SYSDATETIME()),
    MilestoneID             nvarchar(20) NULL,
    HomeID                  nvarchar(20) NULL,
    MilestoneTypeID         nvarchar(10) NULL,
    PlannedDate             nvarchar(30) NULL,
    ActualDate              nvarchar(30) NULL,
    DelayReason             nvarchar(55) NULL,
    CreatedDate             nvarchar(40) NULL,
    ModifiedDate            nvarchar(40) NULL
);
GO

SELECT COUNT(*) AS StagingTables FROM sys.tables WHERE schema_id = SCHEMA_ID('stg');
GO
