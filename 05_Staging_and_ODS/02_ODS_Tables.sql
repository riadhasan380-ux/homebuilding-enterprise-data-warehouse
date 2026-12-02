/* =============================================================================
   Script  : 05_Staging_and_ODS/02_ODS_Tables.sql
   Purpose : Operational Data Store - cleansed, typed, de-duplicated, current-state
             copy of every source entity, integrated in one place.
   Design  : - Same column names and data types as the source system, so
             source-to-ODS reconciliation is a straight column comparison.
             - Keys and relationships are enforced again (PK, UNIQUE, FK). The
               Employee -> Manager self-reference is validated by the ETL instead
               of a foreign key, so a manager and new report can arrive in the
               same batch without ordering problems.
             - Audit columns: RowHash (SHA2_256 of the business columns, used to
               skip unchanged rows), batch ids and timestamps of the insert and
               the last update.
             - ODS_UpdatedBatchID is indexed on the larger tables: the warehouse
               load reads only the rows changed since the last successful batch.
   ============================================================================= */
USE Homebuilding_Analytics;
GO
SET NOCOUNT ON;
GO

-- drop in reverse dependency order so the script can be re-run

DROP TABLE IF EXISTS ods.ConstructionMilestone;
DROP TABLE IF EXISTS ods.ConstructionCost;
DROP TABLE IF EXISTS ods.PurchaseOrder;
DROP TABLE IF EXISTS ods.Vendor;
DROP TABLE IF EXISTS ods.CustomerPayment;
DROP TABLE IF EXISTS ods.DesignSelection;
DROP TABLE IF EXISTS ods.SalesCancellation;
DROP TABLE IF EXISTS ods.SalesTransaction;
DROP TABLE IF EXISTS ods.HomeInventory;
DROP TABLE IF EXISTS ods.HomePriceHistory;
DROP TABLE IF EXISTS ods.Home;
DROP TABLE IF EXISTS ods.Customer;
DROP TABLE IF EXISTS ods.SalesRepresentative;
DROP TABLE IF EXISTS ods.Employee;
DROP TABLE IF EXISTS ods.CommunityHomeModel;
DROP TABLE IF EXISTS ods.Community;
DROP TABLE IF EXISTS ods.HomeModel;
DROP TABLE IF EXISTS ods.DesignOption;
DROP TABLE IF EXISTS ods.DesignOptionCategory;
DROP TABLE IF EXISTS ods.MilestoneType;
DROP TABLE IF EXISTS ods.CostCategory;
DROP TABLE IF EXISTS ods.PaymentType;
DROP TABLE IF EXISTS ods.CancellationReason;
DROP TABLE IF EXISTS ods.Division;
DROP TABLE IF EXISTS ods.Region;
GO

CREATE TABLE ods.Region (
    RegionID                tinyint NOT NULL,
    RegionCode              char(3) NOT NULL,
    RegionName              nvarchar(50) NOT NULL,
    CreatedDate             datetime2(3) NOT NULL,
    ModifiedDate            datetime2(3) NOT NULL,
    RowHash                 varbinary(32) NOT NULL,
    ODS_InsertedBatchID     int NOT NULL,
    ODS_UpdatedBatchID      int NOT NULL,
    ODS_InsertedAt          datetime2(3) NOT NULL CONSTRAINT DF_ods_Region_InsertedAt DEFAULT (SYSDATETIME()),
    ODS_UpdatedAt           datetime2(3) NOT NULL CONSTRAINT DF_ods_Region_UpdatedAt DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_ods_Region PRIMARY KEY CLUSTERED (RegionID),
    CONSTRAINT UQ_ods_Region_RegionName UNIQUE (RegionName),
    CONSTRAINT UQ_ods_Region_RegionCode UNIQUE (RegionCode)
);
GO

CREATE TABLE ods.Division (
    DivisionID              smallint NOT NULL,
    DivisionCode            char(3) NOT NULL,
    DivisionName            nvarchar(60) NOT NULL,
    RegionID                tinyint NOT NULL,
    MarketCity              nvarchar(50) NOT NULL,
    StateCode               char(2) NOT NULL,
    TimeZone                varchar(30) NOT NULL,
    EstablishedDate         date NOT NULL,
    IsActive                bit NOT NULL,
    CreatedDate             datetime2(3) NOT NULL,
    ModifiedDate            datetime2(3) NOT NULL,
    RowHash                 varbinary(32) NOT NULL,
    ODS_InsertedBatchID     int NOT NULL,
    ODS_UpdatedBatchID      int NOT NULL,
    ODS_InsertedAt          datetime2(3) NOT NULL CONSTRAINT DF_ods_Division_InsertedAt DEFAULT (SYSDATETIME()),
    ODS_UpdatedAt           datetime2(3) NOT NULL CONSTRAINT DF_ods_Division_UpdatedAt DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_ods_Division PRIMARY KEY CLUSTERED (DivisionID),
    CONSTRAINT UQ_ods_Division_DivisionCode UNIQUE (DivisionCode)
);
CREATE NONCLUSTERED INDEX IX_ods_Division_RegionID ON ods.Division (RegionID);
GO

CREATE TABLE ods.CancellationReason (
    CancellationReasonID    tinyint NOT NULL,
    ReasonCode              varchar(10) NOT NULL,
    ReasonName              nvarchar(60) NOT NULL,
    ReasonCategory          varchar(20) NOT NULL,
    CreatedDate             datetime2(3) NOT NULL,
    ModifiedDate            datetime2(3) NOT NULL,
    RowHash                 varbinary(32) NOT NULL,
    ODS_InsertedBatchID     int NOT NULL,
    ODS_UpdatedBatchID      int NOT NULL,
    ODS_InsertedAt          datetime2(3) NOT NULL CONSTRAINT DF_ods_CancellationReason_InsertedAt DEFAULT (SYSDATETIME()),
    ODS_UpdatedAt           datetime2(3) NOT NULL CONSTRAINT DF_ods_CancellationReason_UpdatedAt DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_ods_CancellationReason PRIMARY KEY CLUSTERED (CancellationReasonID),
    CONSTRAINT UQ_ods_CancellationReason_ReasonCode UNIQUE (ReasonCode)
);
GO

CREATE TABLE ods.PaymentType (
    PaymentTypeID           tinyint NOT NULL,
    PaymentTypeCode         varchar(5) NOT NULL,
    PaymentTypeName         nvarchar(40) NOT NULL,
    CashFlowDirection       smallint NOT NULL,
    CreatedDate             datetime2(3) NOT NULL,
    ModifiedDate            datetime2(3) NOT NULL,
    RowHash                 varbinary(32) NOT NULL,
    ODS_InsertedBatchID     int NOT NULL,
    ODS_UpdatedBatchID      int NOT NULL,
    ODS_InsertedAt          datetime2(3) NOT NULL CONSTRAINT DF_ods_PaymentType_InsertedAt DEFAULT (SYSDATETIME()),
    ODS_UpdatedAt           datetime2(3) NOT NULL CONSTRAINT DF_ods_PaymentType_UpdatedAt DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_ods_PaymentType PRIMARY KEY CLUSTERED (PaymentTypeID),
    CONSTRAINT UQ_ods_PaymentType_Code UNIQUE (PaymentTypeCode)
);
GO

CREATE TABLE ods.CostCategory (
    CostCategoryID          tinyint NOT NULL,
    CostCode                char(4) NOT NULL,
    CategoryName            nvarchar(40) NOT NULL,
    IsVendorPerformed       bit NOT NULL,
    SortOrder               tinyint NOT NULL,
    CreatedDate             datetime2(3) NOT NULL,
    ModifiedDate            datetime2(3) NOT NULL,
    RowHash                 varbinary(32) NOT NULL,
    ODS_InsertedBatchID     int NOT NULL,
    ODS_UpdatedBatchID      int NOT NULL,
    ODS_InsertedAt          datetime2(3) NOT NULL CONSTRAINT DF_ods_CostCategory_InsertedAt DEFAULT (SYSDATETIME()),
    ODS_UpdatedAt           datetime2(3) NOT NULL CONSTRAINT DF_ods_CostCategory_UpdatedAt DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_ods_CostCategory PRIMARY KEY CLUSTERED (CostCategoryID),
    CONSTRAINT UQ_ods_CostCategory_CostCode UNIQUE (CostCode)
);
GO

CREATE TABLE ods.MilestoneType (
    MilestoneTypeID         tinyint NOT NULL,
    MilestoneCode           varchar(10) NOT NULL,
    MilestoneName           nvarchar(50) NOT NULL,
    SequenceNumber          tinyint NOT NULL,
    StandardDayOffset       smallint NOT NULL,
    ConstructionPhase       varchar(20) NOT NULL,
    RelatedCostCategoryID   tinyint NULL,
    CreatedDate             datetime2(3) NOT NULL,
    ModifiedDate            datetime2(3) NOT NULL,
    RowHash                 varbinary(32) NOT NULL,
    ODS_InsertedBatchID     int NOT NULL,
    ODS_UpdatedBatchID      int NOT NULL,
    ODS_InsertedAt          datetime2(3) NOT NULL CONSTRAINT DF_ods_MilestoneType_InsertedAt DEFAULT (SYSDATETIME()),
    ODS_UpdatedAt           datetime2(3) NOT NULL CONSTRAINT DF_ods_MilestoneType_UpdatedAt DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_ods_MilestoneType PRIMARY KEY CLUSTERED (MilestoneTypeID),
    CONSTRAINT UQ_ods_MilestoneType_Sequence UNIQUE (SequenceNumber),
    CONSTRAINT UQ_ods_MilestoneType_Code UNIQUE (MilestoneCode)
);
GO

CREATE TABLE ods.DesignOptionCategory (
    OptionCategoryID        tinyint NOT NULL,
    CategoryCode            char(3) NOT NULL,
    CategoryName            nvarchar(40) NOT NULL,
    CreatedDate             datetime2(3) NOT NULL,
    ModifiedDate            datetime2(3) NOT NULL,
    RowHash                 varbinary(32) NOT NULL,
    ODS_InsertedBatchID     int NOT NULL,
    ODS_UpdatedBatchID      int NOT NULL,
    ODS_InsertedAt          datetime2(3) NOT NULL CONSTRAINT DF_ods_DesignOptionCategory_InsertedAt DEFAULT (SYSDATETIME()),
    ODS_UpdatedAt           datetime2(3) NOT NULL CONSTRAINT DF_ods_DesignOptionCategory_UpdatedAt DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_ods_DesignOptionCategory PRIMARY KEY CLUSTERED (OptionCategoryID),
    CONSTRAINT UQ_ods_DesignOptionCategory_Name UNIQUE (CategoryName),
    CONSTRAINT UQ_ods_DesignOptionCategory_Code UNIQUE (CategoryCode)
);
GO

CREATE TABLE ods.DesignOption (
    OptionID                smallint NOT NULL,
    OptionCode              varchar(10) NOT NULL,
    OptionName              nvarchar(80) NOT NULL,
    OptionCategoryID        tinyint NOT NULL,
    UnitOfMeasure           varchar(10) NOT NULL,
    StandardPrice           decimal(10,2) NOT NULL,
    StandardCost            decimal(10,2) NOT NULL,
    IsStructural            bit NOT NULL,
    IsActive                bit NOT NULL,
    CreatedDate             datetime2(3) NOT NULL,
    ModifiedDate            datetime2(3) NOT NULL,
    RowHash                 varbinary(32) NOT NULL,
    ODS_InsertedBatchID     int NOT NULL,
    ODS_UpdatedBatchID      int NOT NULL,
    ODS_InsertedAt          datetime2(3) NOT NULL CONSTRAINT DF_ods_DesignOption_InsertedAt DEFAULT (SYSDATETIME()),
    ODS_UpdatedAt           datetime2(3) NOT NULL CONSTRAINT DF_ods_DesignOption_UpdatedAt DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_ods_DesignOption PRIMARY KEY CLUSTERED (OptionID),
    CONSTRAINT UQ_ods_DesignOption_Code UNIQUE (OptionCode)
);
GO

CREATE TABLE ods.HomeModel (
    HomeModelID             smallint NOT NULL,
    ModelCode               varchar(10) NOT NULL,
    ModelName               nvarchar(50) NOT NULL,
    Series                  varchar(20) NOT NULL,
    SquareFeet              smallint NOT NULL,
    Bedrooms                tinyint NOT NULL,
    Bathrooms               decimal(3,1) NOT NULL,
    Stories                 tinyint NOT NULL,
    GarageSpaces            tinyint NOT NULL,
    IntroducedDate          date NOT NULL,
    RetiredDate             date NULL,
    IsActive                bit NOT NULL,
    CreatedDate             datetime2(3) NOT NULL,
    ModifiedDate            datetime2(3) NOT NULL,
    RowHash                 varbinary(32) NOT NULL,
    ODS_InsertedBatchID     int NOT NULL,
    ODS_UpdatedBatchID      int NOT NULL,
    ODS_InsertedAt          datetime2(3) NOT NULL CONSTRAINT DF_ods_HomeModel_InsertedAt DEFAULT (SYSDATETIME()),
    ODS_UpdatedAt           datetime2(3) NOT NULL CONSTRAINT DF_ods_HomeModel_UpdatedAt DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_ods_HomeModel PRIMARY KEY CLUSTERED (HomeModelID),
    CONSTRAINT UQ_ods_HomeModel_ModelName UNIQUE (ModelName),
    CONSTRAINT UQ_ods_HomeModel_ModelCode UNIQUE (ModelCode)
);
GO

CREATE TABLE ods.Community (
    CommunityID             int NOT NULL,
    CommunityCode           varchar(10) NOT NULL,
    CommunityName           nvarchar(80) NOT NULL,
    DivisionID              smallint NOT NULL,
    City                    nvarchar(50) NOT NULL,
    StateCode               char(2) NOT NULL,
    ZipCode                 char(5) NOT NULL,
    CommunityType           varchar(20) NOT NULL,
    OpenDate                date NOT NULL,
    CloseOutDate            date NULL,
    TotalLots               smallint NOT NULL,
    HOAMonthlyFee           decimal(8,2) NOT NULL,
    CommunityStatus         varchar(15) NOT NULL,
    CreatedDate             datetime2(3) NOT NULL,
    ModifiedDate            datetime2(3) NOT NULL,
    RowHash                 varbinary(32) NOT NULL,
    ODS_InsertedBatchID     int NOT NULL,
    ODS_UpdatedBatchID      int NOT NULL,
    ODS_InsertedAt          datetime2(3) NOT NULL CONSTRAINT DF_ods_Community_InsertedAt DEFAULT (SYSDATETIME()),
    ODS_UpdatedAt           datetime2(3) NOT NULL CONSTRAINT DF_ods_Community_UpdatedAt DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_ods_Community PRIMARY KEY CLUSTERED (CommunityID),
    CONSTRAINT UQ_ods_Community_CommunityName UNIQUE (CommunityName),
    CONSTRAINT UQ_ods_Community_CommunityCode UNIQUE (CommunityCode)
);
CREATE NONCLUSTERED INDEX IX_ods_Community_DivisionID ON ods.Community (DivisionID) INCLUDE (CommunityName, CommunityType);
GO

CREATE TABLE ods.CommunityHomeModel (
    CommunityID             int NOT NULL,
    HomeModelID             smallint NOT NULL,
    AddedDate               date NOT NULL,
    IsActive                bit NOT NULL,
    CreatedDate             datetime2(3) NOT NULL,
    ModifiedDate            datetime2(3) NOT NULL,
    RowHash                 varbinary(32) NOT NULL,
    ODS_InsertedBatchID     int NOT NULL,
    ODS_UpdatedBatchID      int NOT NULL,
    ODS_InsertedAt          datetime2(3) NOT NULL CONSTRAINT DF_ods_CommunityHomeModel_InsertedAt DEFAULT (SYSDATETIME()),
    ODS_UpdatedAt           datetime2(3) NOT NULL CONSTRAINT DF_ods_CommunityHomeModel_UpdatedAt DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_ods_CommunityHomeModel PRIMARY KEY CLUSTERED (CommunityID, HomeModelID)
);
CREATE NONCLUSTERED INDEX IX_ods_CommunityHomeModel_HomeModelID ON ods.CommunityHomeModel (HomeModelID);
GO

CREATE TABLE ods.Employee (
    EmployeeID              int NOT NULL,
    EmployeeNumber          varchar(10) NOT NULL,
    FirstName               nvarchar(50) NOT NULL,
    LastName                nvarchar(50) NOT NULL,
    Email                   varchar(120) NOT NULL,
    Phone                   varchar(20) NULL,
    JobTitle                nvarchar(60) NOT NULL,
    Department              varchar(30) NOT NULL,
    DivisionID              smallint NULL,
    ManagerEmployeeID       int NULL,
    HireDate                date NOT NULL,
    TerminationDate         date NULL,
    EmploymentStatus        varchar(12) NOT NULL,
    CreatedDate             datetime2(3) NOT NULL,
    ModifiedDate            datetime2(3) NOT NULL,
    RowHash                 varbinary(32) NOT NULL,
    ODS_InsertedBatchID     int NOT NULL,
    ODS_UpdatedBatchID      int NOT NULL,
    ODS_InsertedAt          datetime2(3) NOT NULL CONSTRAINT DF_ods_Employee_InsertedAt DEFAULT (SYSDATETIME()),
    ODS_UpdatedAt           datetime2(3) NOT NULL CONSTRAINT DF_ods_Employee_UpdatedAt DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_ods_Employee PRIMARY KEY CLUSTERED (EmployeeID),
    CONSTRAINT UQ_ods_Employee_Email UNIQUE (Email),
    CONSTRAINT UQ_ods_Employee_EmployeeNumber UNIQUE (EmployeeNumber)
);
CREATE NONCLUSTERED INDEX IX_ods_Employee_DivisionID ON ods.Employee (DivisionID);
CREATE NONCLUSTERED INDEX IX_ods_Employee_ManagerEmployeeID ON ods.Employee (ManagerEmployeeID);
CREATE NONCLUSTERED INDEX IX_ods_Employee_UpdatedBatch ON ods.Employee (ODS_UpdatedBatchID);
GO

CREATE TABLE ods.SalesRepresentative (
    EmployeeID              int NOT NULL,
    PrimaryCommunityID      int NULL,
    CommissionRate          decimal(5,4) NOT NULL,
    AnnualUnitQuota         smallint NOT NULL,
    LicenseNumber           varchar(20) NOT NULL,
    CreatedDate             datetime2(3) NOT NULL,
    ModifiedDate            datetime2(3) NOT NULL,
    RowHash                 varbinary(32) NOT NULL,
    ODS_InsertedBatchID     int NOT NULL,
    ODS_UpdatedBatchID      int NOT NULL,
    ODS_InsertedAt          datetime2(3) NOT NULL CONSTRAINT DF_ods_SalesRepresentative_InsertedAt DEFAULT (SYSDATETIME()),
    ODS_UpdatedAt           datetime2(3) NOT NULL CONSTRAINT DF_ods_SalesRepresentative_UpdatedAt DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_ods_SalesRepresentative PRIMARY KEY CLUSTERED (EmployeeID),
    CONSTRAINT UQ_ods_SalesRepresentative_License UNIQUE (LicenseNumber)
);
CREATE NONCLUSTERED INDEX IX_ods_SalesRepresentative_Community ON ods.SalesRepresentative (PrimaryCommunityID);
GO

CREATE TABLE ods.Customer (
    CustomerID              int NOT NULL,
    CustomerNumber          varchar(10) NOT NULL,
    FirstName               nvarchar(50) NOT NULL,
    LastName                nvarchar(50) NOT NULL,
    Email                   varchar(120) NULL,
    Phone                   varchar(20) NULL,
    AddressLine1            nvarchar(100) NOT NULL,
    City                    nvarchar(50) NOT NULL,
    StateCode               char(2) NOT NULL,
    ZipCode                 char(5) NOT NULL,
    BuyerType               varchar(20) NOT NULL,
    LeadSource              varchar(20) NOT NULL,
    BirthYear               smallint NULL,
    CreatedDate             datetime2(3) NOT NULL,
    ModifiedDate            datetime2(3) NOT NULL,
    RowHash                 varbinary(32) NOT NULL,
    ODS_InsertedBatchID     int NOT NULL,
    ODS_UpdatedBatchID      int NOT NULL,
    ODS_InsertedAt          datetime2(3) NOT NULL CONSTRAINT DF_ods_Customer_InsertedAt DEFAULT (SYSDATETIME()),
    ODS_UpdatedAt           datetime2(3) NOT NULL CONSTRAINT DF_ods_Customer_UpdatedAt DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_ods_Customer PRIMARY KEY CLUSTERED (CustomerID),
    CONSTRAINT UQ_ods_Customer_CustomerNumber UNIQUE (CustomerNumber)
);
CREATE UNIQUE NONCLUSTERED INDEX UX_ods_Customer_Email ON ods.Customer (Email) WHERE ([Email] IS NOT NULL);
CREATE NONCLUSTERED INDEX IX_ods_Customer_UpdatedBatch ON ods.Customer (ODS_UpdatedBatchID);
GO

CREATE TABLE ods.Home (
    HomeID                  int NOT NULL,
    HomeCode                varchar(16) NOT NULL,
    CommunityID             int NOT NULL,
    HomeModelID             smallint NOT NULL,
    LotNumber               smallint NOT NULL,
    StreetAddress           nvarchar(100) NOT NULL,
    LotSizeSqFt             int NOT NULL,
    LotPremium              decimal(10,2) NOT NULL,
    Elevation               char(1) NOT NULL,
    IsSpecHome              bit NOT NULL,
    IsModelHome             bit NOT NULL,
    ReleaseDate             date NOT NULL,
    ConstructionStartDate   date NULL,
    PlannedCompletionDate   date NULL,
    ActualCompletionDate    date NULL,
    ConstructionStatus      varchar(20) NOT NULL,
    ListPrice               decimal(12,2) NULL,
    CreatedDate             datetime2(3) NOT NULL,
    ModifiedDate            datetime2(3) NOT NULL,
    RowHash                 varbinary(32) NOT NULL,
    ODS_InsertedBatchID     int NOT NULL,
    ODS_UpdatedBatchID      int NOT NULL,
    ODS_InsertedAt          datetime2(3) NOT NULL CONSTRAINT DF_ods_Home_InsertedAt DEFAULT (SYSDATETIME()),
    ODS_UpdatedAt           datetime2(3) NOT NULL CONSTRAINT DF_ods_Home_UpdatedAt DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_ods_Home PRIMARY KEY CLUSTERED (HomeID),
    CONSTRAINT UQ_ods_Home_CommunityLot UNIQUE (CommunityID, LotNumber),
    CONSTRAINT UQ_ods_Home_HomeCode UNIQUE (HomeCode)
);
CREATE NONCLUSTERED INDEX IX_ods_Home_CommunityID_HomeModelID ON ods.Home (CommunityID, HomeModelID);
CREATE NONCLUSTERED INDEX IX_ods_Home_UpdatedBatch ON ods.Home (ODS_UpdatedBatchID);
GO

CREATE TABLE ods.HomePriceHistory (
    PriceHistoryID          int NOT NULL,
    CommunityID             int NOT NULL,
    HomeModelID             smallint NOT NULL,
    EffectiveDate           date NOT NULL,
    BasePrice               decimal(12,2) NOT NULL,
    ChangeReason            varchar(30) NOT NULL,
    ApprovedByEmployeeID    int NOT NULL,
    CreatedDate             datetime2(3) NOT NULL,
    ModifiedDate            datetime2(3) NOT NULL,
    RowHash                 varbinary(32) NOT NULL,
    ODS_InsertedBatchID     int NOT NULL,
    ODS_UpdatedBatchID      int NOT NULL,
    ODS_InsertedAt          datetime2(3) NOT NULL CONSTRAINT DF_ods_HomePriceHistory_InsertedAt DEFAULT (SYSDATETIME()),
    ODS_UpdatedAt           datetime2(3) NOT NULL CONSTRAINT DF_ods_HomePriceHistory_UpdatedAt DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_ods_HomePriceHistory PRIMARY KEY CLUSTERED (PriceHistoryID),
    CONSTRAINT UQ_ods_HomePriceHistory_Effective UNIQUE (CommunityID, HomeModelID, EffectiveDate)
);
CREATE NONCLUSTERED INDEX IX_ods_HomePriceHistory_ApprovedBy ON ods.HomePriceHistory (ApprovedByEmployeeID);
CREATE NONCLUSTERED INDEX IX_ods_HomePriceHistory_UpdatedBatch ON ods.HomePriceHistory (ODS_UpdatedBatchID);
GO

CREATE TABLE ods.HomeInventory (
    InventoryID             int NOT NULL,
    HomeID                  int NOT NULL,
    InventoryStatus         varchar(30) NOT NULL,
    StatusStartDate         date NOT NULL,
    StatusEndDate           date NULL,
    ListPrice               decimal(12,2) NULL,
    CreatedDate             datetime2(3) NOT NULL,
    ModifiedDate            datetime2(3) NOT NULL,
    RowHash                 varbinary(32) NOT NULL,
    ODS_InsertedBatchID     int NOT NULL,
    ODS_UpdatedBatchID      int NOT NULL,
    ODS_InsertedAt          datetime2(3) NOT NULL CONSTRAINT DF_ods_HomeInventory_InsertedAt DEFAULT (SYSDATETIME()),
    ODS_UpdatedAt           datetime2(3) NOT NULL CONSTRAINT DF_ods_HomeInventory_UpdatedAt DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_ods_HomeInventory PRIMARY KEY CLUSTERED (InventoryID),
    CONSTRAINT UQ_ods_HomeInventory_HomeStart UNIQUE (HomeID, StatusStartDate)
);
CREATE UNIQUE NONCLUSTERED INDEX UX_ods_HomeInventory_CurrentStatus ON ods.HomeInventory (HomeID) WHERE ([StatusEndDate] IS NULL);
CREATE NONCLUSTERED INDEX IX_ods_HomeInventory_UpdatedBatch ON ods.HomeInventory (ODS_UpdatedBatchID);
GO

CREATE TABLE ods.SalesTransaction (
    SalesID                 int NOT NULL,
    ContractNumber          varchar(20) NOT NULL,
    HomeID                  int NOT NULL,
    CustomerID              int NOT NULL,
    SalesRepEmployeeID      int NOT NULL,
    ContractDate            date NOT NULL,
    SaleType                varchar(10) NOT NULL,
    BasePrice               decimal(12,2) NOT NULL,
    LotPremium              decimal(10,2) NOT NULL,
    OptionsAmount           decimal(12,2) NOT NULL,
    IncentiveAmount         decimal(12,2) NOT NULL,
    NetSalesPrice           AS ((([BasePrice]+[LotPremium])+[OptionsAmount])-[IncentiveAmount]) PERSISTED,
    FinancingType           varchar(15) NOT NULL,
    RealtorInvolved         bit NOT NULL,
    EarnestMoneyAmount      decimal(10,2) NOT NULL,
    ScheduledClosingDate    date NOT NULL,
    ActualClosingDate       date NULL,
    SaleStatus              varchar(10) NOT NULL,
    CreatedDate             datetime2(3) NOT NULL,
    ModifiedDate            datetime2(3) NOT NULL,
    RowHash                 varbinary(32) NOT NULL,
    ODS_InsertedBatchID     int NOT NULL,
    ODS_UpdatedBatchID      int NOT NULL,
    ODS_InsertedAt          datetime2(3) NOT NULL CONSTRAINT DF_ods_SalesTransaction_InsertedAt DEFAULT (SYSDATETIME()),
    ODS_UpdatedAt           datetime2(3) NOT NULL CONSTRAINT DF_ods_SalesTransaction_UpdatedAt DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_ods_SalesTransaction PRIMARY KEY CLUSTERED (SalesID),
    CONSTRAINT UQ_ods_SalesTransaction_ContractNumber UNIQUE (ContractNumber)
);
CREATE NONCLUSTERED INDEX IX_ods_SalesTransaction_HomeID ON ods.SalesTransaction (HomeID);
CREATE NONCLUSTERED INDEX IX_ods_SalesTransaction_CustomerID ON ods.SalesTransaction (CustomerID);
CREATE NONCLUSTERED INDEX IX_ods_SalesTransaction_SalesRep ON ods.SalesTransaction (SalesRepEmployeeID);
CREATE NONCLUSTERED INDEX IX_ods_SalesTransaction_ContractDate ON ods.SalesTransaction (ContractDate) INCLUDE (HomeID, SaleStatus, BasePrice, IncentiveAmount);
CREATE UNIQUE NONCLUSTERED INDEX UX_ods_SalesTransaction_OneLiveContractPerHome ON ods.SalesTransaction (HomeID) WHERE ([SaleStatus] IN ('Pending', 'Closed'));
CREATE NONCLUSTERED INDEX IX_ods_SalesTransaction_UpdatedBatch ON ods.SalesTransaction (ODS_UpdatedBatchID);
GO

CREATE TABLE ods.SalesCancellation (
    CancellationID          int NOT NULL,
    SalesID                 int NOT NULL,
    CancellationDate        date NOT NULL,
    CancellationReasonID    tinyint NOT NULL,
    DepositRefundAmount     decimal(10,2) NOT NULL,
    DepositForfeitedAmount  decimal(10,2) NOT NULL,
    Notes                   nvarchar(200) NULL,
    CreatedDate             datetime2(3) NOT NULL,
    ModifiedDate            datetime2(3) NOT NULL,
    RowHash                 varbinary(32) NOT NULL,
    ODS_InsertedBatchID     int NOT NULL,
    ODS_UpdatedBatchID      int NOT NULL,
    ODS_InsertedAt          datetime2(3) NOT NULL CONSTRAINT DF_ods_SalesCancellation_InsertedAt DEFAULT (SYSDATETIME()),
    ODS_UpdatedAt           datetime2(3) NOT NULL CONSTRAINT DF_ods_SalesCancellation_UpdatedAt DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_ods_SalesCancellation PRIMARY KEY CLUSTERED (CancellationID),
    CONSTRAINT UQ_ods_SalesCancellation_SalesID UNIQUE (SalesID)
);
CREATE NONCLUSTERED INDEX IX_ods_SalesCancellation_Reason ON ods.SalesCancellation (CancellationReasonID);
CREATE NONCLUSTERED INDEX IX_ods_SalesCancellation_UpdatedBatch ON ods.SalesCancellation (ODS_UpdatedBatchID);
GO

CREATE TABLE ods.DesignSelection (
    SelectionID             int NOT NULL,
    HomeID                  int NOT NULL,
    SalesID                 int NULL,
    OptionID                smallint NOT NULL,
    SelectionDate           date NOT NULL,
    Quantity                smallint NOT NULL,
    UnitPrice               decimal(10,2) NOT NULL,
    UnitCost                decimal(10,2) NOT NULL,
    ExtendedPrice           AS (CONVERT([decimal](12,2),[Quantity]*[UnitPrice])) PERSISTED,
    ExtendedCost            AS (CONVERT([decimal](12,2),[Quantity]*[UnitCost])) PERSISTED,
    SelectedBy              varchar(7) NOT NULL,
    IsChangeOrder           bit NOT NULL,
    CreatedDate             datetime2(3) NOT NULL,
    ModifiedDate            datetime2(3) NOT NULL,
    RowHash                 varbinary(32) NOT NULL,
    ODS_InsertedBatchID     int NOT NULL,
    ODS_UpdatedBatchID      int NOT NULL,
    ODS_InsertedAt          datetime2(3) NOT NULL CONSTRAINT DF_ods_DesignSelection_InsertedAt DEFAULT (SYSDATETIME()),
    ODS_UpdatedAt           datetime2(3) NOT NULL CONSTRAINT DF_ods_DesignSelection_UpdatedAt DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_ods_DesignSelection PRIMARY KEY CLUSTERED (SelectionID)
);
CREATE NONCLUSTERED INDEX IX_ods_DesignSelection_HomeID ON ods.DesignSelection (HomeID);
CREATE NONCLUSTERED INDEX IX_ods_DesignSelection_SalesID ON ods.DesignSelection (SalesID) WHERE ([SalesID] IS NOT NULL);
CREATE NONCLUSTERED INDEX IX_ods_DesignSelection_OptionID ON ods.DesignSelection (OptionID);
CREATE NONCLUSTERED INDEX IX_ods_DesignSelection_UpdatedBatch ON ods.DesignSelection (ODS_UpdatedBatchID);
GO

CREATE TABLE ods.CustomerPayment (
    PaymentID               int NOT NULL,
    PaymentReference        varchar(16) NOT NULL,
    SalesID                 int NOT NULL,
    PaymentTypeID           tinyint NOT NULL,
    DueDate                 date NOT NULL,
    PaymentDate             date NULL,
    Amount                  decimal(12,2) NOT NULL,
    PaymentMethod           varchar(15) NULL,
    PaymentStatus           varchar(10) NOT NULL,
    CreatedDate             datetime2(3) NOT NULL,
    ModifiedDate            datetime2(3) NOT NULL,
    RowHash                 varbinary(32) NOT NULL,
    ODS_InsertedBatchID     int NOT NULL,
    ODS_UpdatedBatchID      int NOT NULL,
    ODS_InsertedAt          datetime2(3) NOT NULL CONSTRAINT DF_ods_CustomerPayment_InsertedAt DEFAULT (SYSDATETIME()),
    ODS_UpdatedAt           datetime2(3) NOT NULL CONSTRAINT DF_ods_CustomerPayment_UpdatedAt DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_ods_CustomerPayment PRIMARY KEY CLUSTERED (PaymentID),
    CONSTRAINT UQ_ods_CustomerPayment_Reference UNIQUE (PaymentReference)
);
CREATE NONCLUSTERED INDEX IX_ods_CustomerPayment_SalesID ON ods.CustomerPayment (SalesID);
CREATE NONCLUSTERED INDEX IX_ods_CustomerPayment_PaymentTypeID ON ods.CustomerPayment (PaymentTypeID);
CREATE NONCLUSTERED INDEX IX_ods_CustomerPayment_UpdatedBatch ON ods.CustomerPayment (ODS_UpdatedBatchID);
GO

CREATE TABLE ods.Vendor (
    VendorID                int NOT NULL,
    VendorNumber            varchar(8) NOT NULL,
    VendorName              nvarchar(100) NOT NULL,
    PrimaryCostCategoryID   tinyint NOT NULL,
    DivisionID              smallint NULL,
    ContactName             nvarchar(80) NULL,
    Phone                   varchar(20) NULL,
    Email                   varchar(120) NULL,
    City                    nvarchar(50) NULL,
    StateCode               char(2) NULL,
    PaymentTerms            varchar(10) NOT NULL,
    InsuranceExpirationDate date NULL,
    OnboardedDate           date NOT NULL,
    IsActive                bit NOT NULL,
    CreatedDate             datetime2(3) NOT NULL,
    ModifiedDate            datetime2(3) NOT NULL,
    RowHash                 varbinary(32) NOT NULL,
    ODS_InsertedBatchID     int NOT NULL,
    ODS_UpdatedBatchID      int NOT NULL,
    ODS_InsertedAt          datetime2(3) NOT NULL CONSTRAINT DF_ods_Vendor_InsertedAt DEFAULT (SYSDATETIME()),
    ODS_UpdatedAt           datetime2(3) NOT NULL CONSTRAINT DF_ods_Vendor_UpdatedAt DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_ods_Vendor PRIMARY KEY CLUSTERED (VendorID),
    CONSTRAINT UQ_ods_Vendor_VendorNumber UNIQUE (VendorNumber)
);
CREATE NONCLUSTERED INDEX IX_ods_Vendor_PrimaryCostCategoryID ON ods.Vendor (PrimaryCostCategoryID);
CREATE NONCLUSTERED INDEX IX_ods_Vendor_DivisionID ON ods.Vendor (DivisionID);
GO

CREATE TABLE ods.PurchaseOrder (
    POID                    int NOT NULL,
    PONumber                varchar(12) NOT NULL,
    HomeID                  int NOT NULL,
    VendorID                int NOT NULL,
    CostCategoryID          tinyint NOT NULL,
    POType                  varchar(8) NOT NULL,
    VarianceReason          varchar(30) NULL,
    IssueDate               date NOT NULL,
    ScheduledStartDate      date NOT NULL,
    ScheduledCompletionDate date NOT NULL,
    ActualCompletionDate    date NULL,
    POAmount                decimal(12,2) NOT NULL,
    POStatus                varchar(10) NOT NULL,
    CreatedDate             datetime2(3) NOT NULL,
    ModifiedDate            datetime2(3) NOT NULL,
    RowHash                 varbinary(32) NOT NULL,
    ODS_InsertedBatchID     int NOT NULL,
    ODS_UpdatedBatchID      int NOT NULL,
    ODS_InsertedAt          datetime2(3) NOT NULL CONSTRAINT DF_ods_PurchaseOrder_InsertedAt DEFAULT (SYSDATETIME()),
    ODS_UpdatedAt           datetime2(3) NOT NULL CONSTRAINT DF_ods_PurchaseOrder_UpdatedAt DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_ods_PurchaseOrder PRIMARY KEY CLUSTERED (POID),
    CONSTRAINT UQ_ods_PurchaseOrder_PONumber UNIQUE (PONumber)
);
CREATE NONCLUSTERED INDEX IX_ods_PurchaseOrder_HomeID ON ods.PurchaseOrder (HomeID);
CREATE NONCLUSTERED INDEX IX_ods_PurchaseOrder_VendorID ON ods.PurchaseOrder (VendorID);
CREATE NONCLUSTERED INDEX IX_ods_PurchaseOrder_CostCategoryID ON ods.PurchaseOrder (CostCategoryID);
CREATE NONCLUSTERED INDEX IX_ods_PurchaseOrder_UpdatedBatch ON ods.PurchaseOrder (ODS_UpdatedBatchID);
GO

CREATE TABLE ods.ConstructionCost (
    ConstructionCostID      int NOT NULL,
    HomeID                  int NOT NULL,
    CostCategoryID          tinyint NOT NULL,
    BudgetAmount            decimal(12,2) NOT NULL,
    ActualAmount            decimal(12,2) NULL,
    CostStatus              varchar(12) NOT NULL,
    LastPostedDate          date NULL,
    CreatedDate             datetime2(3) NOT NULL,
    ModifiedDate            datetime2(3) NOT NULL,
    RowHash                 varbinary(32) NOT NULL,
    ODS_InsertedBatchID     int NOT NULL,
    ODS_UpdatedBatchID      int NOT NULL,
    ODS_InsertedAt          datetime2(3) NOT NULL CONSTRAINT DF_ods_ConstructionCost_InsertedAt DEFAULT (SYSDATETIME()),
    ODS_UpdatedAt           datetime2(3) NOT NULL CONSTRAINT DF_ods_ConstructionCost_UpdatedAt DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_ods_ConstructionCost PRIMARY KEY CLUSTERED (ConstructionCostID),
    CONSTRAINT UQ_ods_ConstructionCost_HomeCategory UNIQUE (HomeID, CostCategoryID)
);
CREATE NONCLUSTERED INDEX IX_ods_ConstructionCost_CostCategoryID ON ods.ConstructionCost (CostCategoryID);
CREATE NONCLUSTERED INDEX IX_ods_ConstructionCost_UpdatedBatch ON ods.ConstructionCost (ODS_UpdatedBatchID);
GO

CREATE TABLE ods.ConstructionMilestone (
    MilestoneID             int NOT NULL,
    HomeID                  int NOT NULL,
    MilestoneTypeID         tinyint NOT NULL,
    PlannedDate             date NOT NULL,
    ActualDate              date NULL,
    DelayDays               AS (datediff(day,[PlannedDate],[ActualDate])) PERSISTED,
    DelayReason             varchar(25) NULL,
    CreatedDate             datetime2(3) NOT NULL,
    ModifiedDate            datetime2(3) NOT NULL,
    RowHash                 varbinary(32) NOT NULL,
    ODS_InsertedBatchID     int NOT NULL,
    ODS_UpdatedBatchID      int NOT NULL,
    ODS_InsertedAt          datetime2(3) NOT NULL CONSTRAINT DF_ods_ConstructionMilestone_InsertedAt DEFAULT (SYSDATETIME()),
    ODS_UpdatedAt           datetime2(3) NOT NULL CONSTRAINT DF_ods_ConstructionMilestone_UpdatedAt DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_ods_ConstructionMilestone PRIMARY KEY CLUSTERED (MilestoneID),
    CONSTRAINT UQ_ods_ConstructionMilestone_HomeType UNIQUE (HomeID, MilestoneTypeID)
);
CREATE NONCLUSTERED INDEX IX_ods_ConstructionMilestone_TypeID ON ods.ConstructionMilestone (MilestoneTypeID);
CREATE NONCLUSTERED INDEX IX_ods_ConstructionMilestone_UpdatedBatch ON ods.ConstructionMilestone (ODS_UpdatedBatchID);
GO

/* Foreign keys (same relationships as the source system) */
ALTER TABLE ods.Division ADD CONSTRAINT FK_ods_Division_Region FOREIGN KEY (RegionID) REFERENCES ods.Region (RegionID);
ALTER TABLE ods.MilestoneType ADD CONSTRAINT FK_ods_MilestoneType_CostCategory FOREIGN KEY (RelatedCostCategoryID) REFERENCES ods.CostCategory (CostCategoryID);
ALTER TABLE ods.DesignOption ADD CONSTRAINT FK_ods_DesignOption_Category FOREIGN KEY (OptionCategoryID) REFERENCES ods.DesignOptionCategory (OptionCategoryID);
ALTER TABLE ods.Community ADD CONSTRAINT FK_ods_Community_Division FOREIGN KEY (DivisionID) REFERENCES ods.Division (DivisionID);
ALTER TABLE ods.CommunityHomeModel ADD CONSTRAINT FK_ods_CommunityHomeModel_Community FOREIGN KEY (CommunityID) REFERENCES ods.Community (CommunityID);
ALTER TABLE ods.CommunityHomeModel ADD CONSTRAINT FK_ods_CommunityHomeModel_HomeModel FOREIGN KEY (HomeModelID) REFERENCES ods.HomeModel (HomeModelID);
ALTER TABLE ods.Employee ADD CONSTRAINT FK_ods_Employee_Division FOREIGN KEY (DivisionID) REFERENCES ods.Division (DivisionID);
ALTER TABLE ods.SalesRepresentative ADD CONSTRAINT FK_ods_SalesRepresentative_Employee FOREIGN KEY (EmployeeID) REFERENCES ods.Employee (EmployeeID);
ALTER TABLE ods.SalesRepresentative ADD CONSTRAINT FK_ods_SalesRepresentative_Community FOREIGN KEY (PrimaryCommunityID) REFERENCES ods.Community (CommunityID);
ALTER TABLE ods.Home ADD CONSTRAINT FK_ods_Home_CommunityHomeModel FOREIGN KEY (CommunityID, HomeModelID) REFERENCES ods.CommunityHomeModel (CommunityID, HomeModelID);
ALTER TABLE ods.HomePriceHistory ADD CONSTRAINT FK_ods_HomePriceHistory_CommunityHomeModel FOREIGN KEY (CommunityID, HomeModelID) REFERENCES ods.CommunityHomeModel (CommunityID, HomeModelID);
ALTER TABLE ods.HomePriceHistory ADD CONSTRAINT FK_ods_HomePriceHistory_ApprovedBy FOREIGN KEY (ApprovedByEmployeeID) REFERENCES ods.Employee (EmployeeID);
ALTER TABLE ods.HomeInventory ADD CONSTRAINT FK_ods_HomeInventory_Home FOREIGN KEY (HomeID) REFERENCES ods.Home (HomeID);
ALTER TABLE ods.SalesTransaction ADD CONSTRAINT FK_ods_SalesTransaction_Home FOREIGN KEY (HomeID) REFERENCES ods.Home (HomeID);
ALTER TABLE ods.SalesTransaction ADD CONSTRAINT FK_ods_SalesTransaction_Customer FOREIGN KEY (CustomerID) REFERENCES ods.Customer (CustomerID);
ALTER TABLE ods.SalesTransaction ADD CONSTRAINT FK_ods_SalesTransaction_SalesRep FOREIGN KEY (SalesRepEmployeeID) REFERENCES ods.SalesRepresentative (EmployeeID);
ALTER TABLE ods.SalesCancellation ADD CONSTRAINT FK_ods_SalesCancellation_Sales FOREIGN KEY (SalesID) REFERENCES ods.SalesTransaction (SalesID);
ALTER TABLE ods.SalesCancellation ADD CONSTRAINT FK_ods_SalesCancellation_Reason FOREIGN KEY (CancellationReasonID) REFERENCES ods.CancellationReason (CancellationReasonID);
ALTER TABLE ods.DesignSelection ADD CONSTRAINT FK_ods_DesignSelection_Home FOREIGN KEY (HomeID) REFERENCES ods.Home (HomeID);
ALTER TABLE ods.DesignSelection ADD CONSTRAINT FK_ods_DesignSelection_Sales FOREIGN KEY (SalesID) REFERENCES ods.SalesTransaction (SalesID);
ALTER TABLE ods.DesignSelection ADD CONSTRAINT FK_ods_DesignSelection_Option FOREIGN KEY (OptionID) REFERENCES ods.DesignOption (OptionID);
ALTER TABLE ods.CustomerPayment ADD CONSTRAINT FK_ods_CustomerPayment_Sales FOREIGN KEY (SalesID) REFERENCES ods.SalesTransaction (SalesID);
ALTER TABLE ods.CustomerPayment ADD CONSTRAINT FK_ods_CustomerPayment_PaymentType FOREIGN KEY (PaymentTypeID) REFERENCES ods.PaymentType (PaymentTypeID);
ALTER TABLE ods.Vendor ADD CONSTRAINT FK_ods_Vendor_CostCategory FOREIGN KEY (PrimaryCostCategoryID) REFERENCES ods.CostCategory (CostCategoryID);
ALTER TABLE ods.Vendor ADD CONSTRAINT FK_ods_Vendor_Division FOREIGN KEY (DivisionID) REFERENCES ods.Division (DivisionID);
ALTER TABLE ods.PurchaseOrder ADD CONSTRAINT FK_ods_PurchaseOrder_Home FOREIGN KEY (HomeID) REFERENCES ods.Home (HomeID);
ALTER TABLE ods.PurchaseOrder ADD CONSTRAINT FK_ods_PurchaseOrder_Vendor FOREIGN KEY (VendorID) REFERENCES ods.Vendor (VendorID);
ALTER TABLE ods.PurchaseOrder ADD CONSTRAINT FK_ods_PurchaseOrder_CostCategory FOREIGN KEY (CostCategoryID) REFERENCES ods.CostCategory (CostCategoryID);
ALTER TABLE ods.ConstructionCost ADD CONSTRAINT FK_ods_ConstructionCost_Home FOREIGN KEY (HomeID) REFERENCES ods.Home (HomeID);
ALTER TABLE ods.ConstructionCost ADD CONSTRAINT FK_ods_ConstructionCost_CostCategory FOREIGN KEY (CostCategoryID) REFERENCES ods.CostCategory (CostCategoryID);
ALTER TABLE ods.ConstructionMilestone ADD CONSTRAINT FK_ods_ConstructionMilestone_Home FOREIGN KEY (HomeID) REFERENCES ods.Home (HomeID);
ALTER TABLE ods.ConstructionMilestone ADD CONSTRAINT FK_ods_ConstructionMilestone_Type FOREIGN KEY (MilestoneTypeID) REFERENCES ods.MilestoneType (MilestoneTypeID);
GO

SELECT (SELECT COUNT(*) FROM sys.tables WHERE schema_id = SCHEMA_ID('ods')) AS OdsTables,
       (SELECT COUNT(*) FROM sys.foreign_keys WHERE schema_id = SCHEMA_ID('ods')) AS OdsForeignKeys;
GO
