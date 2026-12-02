/* =============================================================================
   Script  : 04_Database_Schema/01_Source_OLTP_Tables.sql
   Purpose : Normalized (3NF) source-system tables for the fictional homebuilder
             Havenmark Homes.  These tables play the role of the operational
             "Source Systems" in the pipeline:
                 Source (src) -> Staging (stg) -> ODS (ods) -> EDW (dw) -> Reporting (rpt)

   Source applications simulated
   -----------------------------
     Corporate / HR  : Region, Division, Employee, SalesRepresentative
     Land & Product  : Community, HomeModel, CommunityHomeModel, HomePriceHistory, Home, HomeInventory
     CRM & Sales     : Customer, SalesTransaction, SalesCancellation, CancellationReason, CustomerPayment, PaymentType
     Design Studio   : DesignOptionCategory, DesignOption, DesignSelection
     Construction ERP: CostCategory, ConstructionCost, MilestoneType, ConstructionMilestone
     Purchasing      : Vendor, PurchaseOrder

   Conventions
   -----------
     PK_<Table>, FK_<Child>_<Parent>, UQ_<Table>_<Cols>, CK_<Table>_<Rule>, DF_<Table>_<Col>, IX_/UX_ indexes.
     Every table has CreatedDate / ModifiedDate (DATETIME2(3)).  ModifiedDate is the
     watermark column used for incremental extraction; an AFTER UPDATE trigger
     (created at the end of this script) stamps it automatically whenever an
     application updates a row without setting it explicitly.
   ============================================================================= */
USE Homebuilding_Analytics;
GO
SET NOCOUNT ON;
GO

/* ---------------------------------------------------------------------------
   Drop existing source tables (child -> parent order) so the script is re-runnable.
   --------------------------------------------------------------------------- */
DECLARE @drop nvarchar(max) = N'';
SELECT @drop += N'DROP TABLE IF EXISTS src.' + QUOTENAME(t) + N';' + CHAR(10)
FROM (VALUES (1,N'HomeInventory'),(2,N'ConstructionMilestone'),(3,N'ConstructionCost'),(4,N'PurchaseOrder'),
             (5,N'CustomerPayment'),(6,N'DesignSelection'),(7,N'SalesCancellation'),(8,N'SalesTransaction'),
             (9,N'Customer'),(10,N'Home'),(11,N'HomePriceHistory'),(12,N'CommunityHomeModel'),
             (13,N'SalesRepresentative'),(14,N'Vendor'),(15,N'Employee'),(16,N'Community'),(17,N'HomeModel'),
             (18,N'DesignOption'),(19,N'DesignOptionCategory'),(20,N'MilestoneType'),(21,N'CostCategory'),
             (22,N'PaymentType'),(23,N'CancellationReason'),(24,N'Division'),(25,N'Region')) d(o, t)
ORDER BY o;
EXEC sys.sp_executesql @drop;
GO

/* =========================== REFERENCE / LOOKUP ============================ */

CREATE TABLE src.Region (
    RegionID        TINYINT       NOT NULL,
    RegionCode      CHAR(3)       NOT NULL,
    RegionName      NVARCHAR(50)  NOT NULL,
    CreatedDate     DATETIME2(3)  NOT NULL CONSTRAINT DF_Region_CreatedDate  DEFAULT (SYSDATETIME()),
    ModifiedDate    DATETIME2(3)  NOT NULL CONSTRAINT DF_Region_ModifiedDate DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_Region PRIMARY KEY CLUSTERED (RegionID),
    CONSTRAINT UQ_Region_RegionCode UNIQUE (RegionCode),
    CONSTRAINT UQ_Region_RegionName UNIQUE (RegionName)
);

CREATE TABLE src.Division (
    DivisionID      SMALLINT      NOT NULL,
    DivisionCode    CHAR(3)       NOT NULL,
    DivisionName    NVARCHAR(60)  NOT NULL,
    RegionID        TINYINT       NOT NULL,
    MarketCity      NVARCHAR(50)  NOT NULL,
    StateCode       CHAR(2)       NOT NULL,
    TimeZone        VARCHAR(30)   NOT NULL,
    EstablishedDate DATE          NOT NULL,
    IsActive        BIT           NOT NULL CONSTRAINT DF_Division_IsActive DEFAULT (1),
    CreatedDate     DATETIME2(3)  NOT NULL CONSTRAINT DF_Division_CreatedDate  DEFAULT (SYSDATETIME()),
    ModifiedDate    DATETIME2(3)  NOT NULL CONSTRAINT DF_Division_ModifiedDate DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_Division PRIMARY KEY CLUSTERED (DivisionID),
    CONSTRAINT UQ_Division_DivisionCode UNIQUE (DivisionCode),
    CONSTRAINT FK_Division_Region FOREIGN KEY (RegionID) REFERENCES src.Region (RegionID),
    CONSTRAINT CK_Division_StateCode CHECK (StateCode COLLATE Latin1_General_BIN2 LIKE '[A-Z][A-Z]')
);

CREATE TABLE src.CancellationReason (
    CancellationReasonID TINYINT      NOT NULL,
    ReasonCode           VARCHAR(10)  NOT NULL,
    ReasonName           NVARCHAR(60) NOT NULL,
    ReasonCategory       VARCHAR(20)  NOT NULL,
    CreatedDate          DATETIME2(3) NOT NULL CONSTRAINT DF_CancellationReason_CreatedDate  DEFAULT (SYSDATETIME()),
    ModifiedDate         DATETIME2(3) NOT NULL CONSTRAINT DF_CancellationReason_ModifiedDate DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_CancellationReason PRIMARY KEY CLUSTERED (CancellationReasonID),
    CONSTRAINT UQ_CancellationReason_ReasonCode UNIQUE (ReasonCode),
    CONSTRAINT CK_CancellationReason_Category CHECK (ReasonCategory IN ('Financial','Personal','Builder-Related','Market'))
);

CREATE TABLE src.PaymentType (
    PaymentTypeID     TINYINT      NOT NULL,
    PaymentTypeCode   VARCHAR(5)   NOT NULL,
    PaymentTypeName   NVARCHAR(40) NOT NULL,
    CashFlowDirection SMALLINT     NOT NULL,   -- +1 money in from buyer, -1 refund to buyer
    CreatedDate       DATETIME2(3) NOT NULL CONSTRAINT DF_PaymentType_CreatedDate  DEFAULT (SYSDATETIME()),
    ModifiedDate      DATETIME2(3) NOT NULL CONSTRAINT DF_PaymentType_ModifiedDate DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_PaymentType PRIMARY KEY CLUSTERED (PaymentTypeID),
    CONSTRAINT UQ_PaymentType_Code UNIQUE (PaymentTypeCode),
    CONSTRAINT CK_PaymentType_Direction CHECK (CashFlowDirection IN (1, -1))
);

CREATE TABLE src.CostCategory (
    CostCategoryID    TINYINT      NOT NULL,
    CostCode          CHAR(4)      NOT NULL,
    CategoryName      NVARCHAR(40) NOT NULL,
    IsVendorPerformed BIT          NOT NULL,
    SortOrder         TINYINT      NOT NULL,
    CreatedDate       DATETIME2(3) NOT NULL CONSTRAINT DF_CostCategory_CreatedDate  DEFAULT (SYSDATETIME()),
    ModifiedDate      DATETIME2(3) NOT NULL CONSTRAINT DF_CostCategory_ModifiedDate DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_CostCategory PRIMARY KEY CLUSTERED (CostCategoryID),
    CONSTRAINT UQ_CostCategory_CostCode UNIQUE (CostCode),
    CONSTRAINT CK_CostCategory_CostCode CHECK (CostCode LIKE '[0-9][0-9][0-9][0-9]')
);

CREATE TABLE src.MilestoneType (
    MilestoneTypeID       TINYINT      NOT NULL,
    MilestoneCode         VARCHAR(10)  NOT NULL,
    MilestoneName         NVARCHAR(50) NOT NULL,
    SequenceNumber        TINYINT      NOT NULL,
    StandardDayOffset     SMALLINT     NOT NULL,   -- planned day relative to construction start on a 150-day schedule
    ConstructionPhase     VARCHAR(20)  NOT NULL,
    RelatedCostCategoryID TINYINT      NULL,
    CreatedDate           DATETIME2(3) NOT NULL CONSTRAINT DF_MilestoneType_CreatedDate  DEFAULT (SYSDATETIME()),
    ModifiedDate          DATETIME2(3) NOT NULL CONSTRAINT DF_MilestoneType_ModifiedDate DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_MilestoneType PRIMARY KEY CLUSTERED (MilestoneTypeID),
    CONSTRAINT UQ_MilestoneType_Code UNIQUE (MilestoneCode),
    CONSTRAINT UQ_MilestoneType_Sequence UNIQUE (SequenceNumber),
    CONSTRAINT FK_MilestoneType_CostCategory FOREIGN KEY (RelatedCostCategoryID) REFERENCES src.CostCategory (CostCategoryID),
    CONSTRAINT CK_MilestoneType_Phase CHECK (ConstructionPhase IN ('Pre-Construction','Foundation','Framing','Rough-In','Finishes','Completion'))
);

CREATE TABLE src.DesignOptionCategory (
    OptionCategoryID TINYINT      NOT NULL,
    CategoryCode     CHAR(3)      NOT NULL,
    CategoryName     NVARCHAR(40) NOT NULL,
    CreatedDate      DATETIME2(3) NOT NULL CONSTRAINT DF_DesignOptionCategory_CreatedDate  DEFAULT (SYSDATETIME()),
    ModifiedDate     DATETIME2(3) NOT NULL CONSTRAINT DF_DesignOptionCategory_ModifiedDate DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_DesignOptionCategory PRIMARY KEY CLUSTERED (OptionCategoryID),
    CONSTRAINT UQ_DesignOptionCategory_Code UNIQUE (CategoryCode),
    CONSTRAINT UQ_DesignOptionCategory_Name UNIQUE (CategoryName)
);

CREATE TABLE src.DesignOption (
    OptionID         SMALLINT      NOT NULL,
    OptionCode       VARCHAR(10)   NOT NULL,
    OptionName       NVARCHAR(80)  NOT NULL,
    OptionCategoryID TINYINT       NOT NULL,
    UnitOfMeasure    VARCHAR(10)   NOT NULL CONSTRAINT DF_DesignOption_UOM DEFAULT ('Package'),
    StandardPrice    DECIMAL(10,2) NOT NULL,
    StandardCost     DECIMAL(10,2) NOT NULL,
    IsStructural     BIT           NOT NULL CONSTRAINT DF_DesignOption_IsStructural DEFAULT (0),
    IsActive         BIT           NOT NULL CONSTRAINT DF_DesignOption_IsActive DEFAULT (1),
    CreatedDate      DATETIME2(3)  NOT NULL CONSTRAINT DF_DesignOption_CreatedDate  DEFAULT (SYSDATETIME()),
    ModifiedDate     DATETIME2(3)  NOT NULL CONSTRAINT DF_DesignOption_ModifiedDate DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_DesignOption PRIMARY KEY CLUSTERED (OptionID),
    CONSTRAINT UQ_DesignOption_Code UNIQUE (OptionCode),
    CONSTRAINT FK_DesignOption_Category FOREIGN KEY (OptionCategoryID) REFERENCES src.DesignOptionCategory (OptionCategoryID),
    CONSTRAINT CK_DesignOption_Price CHECK (StandardPrice >= 0 AND StandardCost >= 0 AND StandardCost <= StandardPrice),
    CONSTRAINT CK_DesignOption_UOM CHECK (UnitOfMeasure IN ('Package','Each'))
);

/* ============================ PRODUCT & LAND ============================== */

CREATE TABLE src.HomeModel (
    HomeModelID    SMALLINT     NOT NULL,
    ModelCode      VARCHAR(10)  NOT NULL,
    ModelName      NVARCHAR(50) NOT NULL,
    Series         VARCHAR(20)  NOT NULL,
    SquareFeet     SMALLINT     NOT NULL,
    Bedrooms       TINYINT      NOT NULL,
    Bathrooms      DECIMAL(3,1) NOT NULL,
    Stories        TINYINT      NOT NULL,
    GarageSpaces   TINYINT      NOT NULL,
    IntroducedDate DATE         NOT NULL,
    RetiredDate    DATE         NULL,
    IsActive       BIT          NOT NULL CONSTRAINT DF_HomeModel_IsActive DEFAULT (1),
    CreatedDate    DATETIME2(3) NOT NULL CONSTRAINT DF_HomeModel_CreatedDate  DEFAULT (SYSDATETIME()),
    ModifiedDate   DATETIME2(3) NOT NULL CONSTRAINT DF_HomeModel_ModifiedDate DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_HomeModel PRIMARY KEY CLUSTERED (HomeModelID),
    CONSTRAINT UQ_HomeModel_ModelCode UNIQUE (ModelCode),
    CONSTRAINT UQ_HomeModel_ModelName UNIQUE (ModelName),
    CONSTRAINT CK_HomeModel_Series     CHECK (Series IN ('Townhome','Classic','Signature','Estate','Villa')),
    CONSTRAINT CK_HomeModel_SquareFeet CHECK (SquareFeet BETWEEN 800 AND 8000),
    CONSTRAINT CK_HomeModel_Bedrooms   CHECK (Bedrooms BETWEEN 1 AND 7),
    CONSTRAINT CK_HomeModel_Bathrooms  CHECK (Bathrooms BETWEEN 1 AND 7 AND Bathrooms * 2 = FLOOR(Bathrooms * 2)),
    CONSTRAINT CK_HomeModel_Stories    CHECK (Stories BETWEEN 1 AND 3),
    CONSTRAINT CK_HomeModel_Garage     CHECK (GarageSpaces BETWEEN 0 AND 4),
    CONSTRAINT CK_HomeModel_Dates      CHECK (RetiredDate IS NULL OR RetiredDate >= IntroducedDate)
);

CREATE TABLE src.Community (
    CommunityID     INT           NOT NULL,
    CommunityCode   VARCHAR(10)   NOT NULL,
    CommunityName   NVARCHAR(80)  NOT NULL,
    DivisionID      SMALLINT      NOT NULL,
    City            NVARCHAR(50)  NOT NULL,
    StateCode       CHAR(2)       NOT NULL,
    ZipCode         CHAR(5)       NOT NULL,
    CommunityType   VARCHAR(20)   NOT NULL,
    OpenDate        DATE          NOT NULL,
    CloseOutDate    DATE          NULL,
    TotalLots       SMALLINT      NOT NULL,
    HOAMonthlyFee   DECIMAL(8,2)  NOT NULL CONSTRAINT DF_Community_HOAMonthlyFee DEFAULT (0),
    CommunityStatus VARCHAR(15)   NOT NULL,
    CreatedDate     DATETIME2(3)  NOT NULL CONSTRAINT DF_Community_CreatedDate  DEFAULT (SYSDATETIME()),
    ModifiedDate    DATETIME2(3)  NOT NULL CONSTRAINT DF_Community_ModifiedDate DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_Community PRIMARY KEY CLUSTERED (CommunityID),
    CONSTRAINT UQ_Community_CommunityCode UNIQUE (CommunityCode),
    CONSTRAINT UQ_Community_CommunityName UNIQUE (CommunityName),
    CONSTRAINT FK_Community_Division FOREIGN KEY (DivisionID) REFERENCES src.Division (DivisionID),
    CONSTRAINT CK_Community_Type    CHECK (CommunityType IN ('Single-Family','Townhome','Active Adult','Luxury Estates')),
    CONSTRAINT CK_Community_Status  CHECK (CommunityStatus IN ('Coming Soon','Active','Closeout','Sold Out')),
    CONSTRAINT CK_Community_Lots    CHECK (TotalLots BETWEEN 1 AND 2000),
    CONSTRAINT CK_Community_HOA     CHECK (HOAMonthlyFee >= 0),
    CONSTRAINT CK_Community_Dates   CHECK (CloseOutDate IS NULL OR CloseOutDate >= OpenDate),
    CONSTRAINT CK_Community_Zip     CHECK (ZipCode LIKE '[0-9][0-9][0-9][0-9][0-9]'),
    CONSTRAINT CK_Community_State   CHECK (StateCode COLLATE Latin1_General_BIN2 LIKE '[A-Z][A-Z]')
);

/* Many-to-many: which floor plans are offered in which community. */
CREATE TABLE src.CommunityHomeModel (
    CommunityID  INT          NOT NULL,
    HomeModelID  SMALLINT     NOT NULL,
    AddedDate    DATE         NOT NULL,
    IsActive     BIT          NOT NULL CONSTRAINT DF_CommunityHomeModel_IsActive DEFAULT (1),
    CreatedDate  DATETIME2(3) NOT NULL CONSTRAINT DF_CommunityHomeModel_CreatedDate  DEFAULT (SYSDATETIME()),
    ModifiedDate DATETIME2(3) NOT NULL CONSTRAINT DF_CommunityHomeModel_ModifiedDate DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_CommunityHomeModel PRIMARY KEY CLUSTERED (CommunityID, HomeModelID),
    CONSTRAINT FK_CommunityHomeModel_Community FOREIGN KEY (CommunityID) REFERENCES src.Community (CommunityID),
    CONSTRAINT FK_CommunityHomeModel_HomeModel FOREIGN KEY (HomeModelID) REFERENCES src.HomeModel (HomeModelID)
);

/* ================================ PEOPLE ================================== */

CREATE TABLE src.Employee (
    EmployeeID        INT           NOT NULL,
    EmployeeNumber    VARCHAR(10)   NOT NULL,
    FirstName         NVARCHAR(50)  NOT NULL,
    LastName          NVARCHAR(50)  NOT NULL,
    Email             VARCHAR(120)  NOT NULL,
    Phone             VARCHAR(20)   NULL,
    JobTitle          NVARCHAR(60)  NOT NULL,
    Department        VARCHAR(30)   NOT NULL,
    DivisionID        SMALLINT      NULL,          -- NULL = corporate office
    ManagerEmployeeID INT           NULL,          -- self-referencing org hierarchy
    HireDate          DATE          NOT NULL,
    TerminationDate   DATE          NULL,
    EmploymentStatus  VARCHAR(12)   NOT NULL,
    CreatedDate       DATETIME2(3)  NOT NULL CONSTRAINT DF_Employee_CreatedDate  DEFAULT (SYSDATETIME()),
    ModifiedDate      DATETIME2(3)  NOT NULL CONSTRAINT DF_Employee_ModifiedDate DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_Employee PRIMARY KEY CLUSTERED (EmployeeID),
    CONSTRAINT UQ_Employee_EmployeeNumber UNIQUE (EmployeeNumber),
    CONSTRAINT UQ_Employee_Email UNIQUE (Email),
    CONSTRAINT FK_Employee_Division FOREIGN KEY (DivisionID) REFERENCES src.Division (DivisionID),
    CONSTRAINT FK_Employee_Manager  FOREIGN KEY (ManagerEmployeeID) REFERENCES src.Employee (EmployeeID),
    CONSTRAINT CK_Employee_NotOwnManager CHECK (ManagerEmployeeID IS NULL OR ManagerEmployeeID <> EmployeeID),
    CONSTRAINT CK_Employee_Status CHECK (EmploymentStatus IN ('Active','Terminated','On Leave')),
    CONSTRAINT CK_Employee_Termination CHECK (
        (EmploymentStatus = 'Terminated' AND TerminationDate IS NOT NULL AND TerminationDate >= HireDate)
     OR (EmploymentStatus <> 'Terminated' AND TerminationDate IS NULL)),
    CONSTRAINT CK_Employee_Department CHECK (Department IN ('Executive','Sales','Construction','Design Studio',
                                                            'Purchasing','Customer Care','Finance','Analytics'))
);

/* Subtype of Employee (supertype/subtype pattern): extra attributes only sales reps have. */
CREATE TABLE src.SalesRepresentative (
    EmployeeID         INT          NOT NULL,
    PrimaryCommunityID INT          NULL,
    CommissionRate     DECIMAL(5,4) NOT NULL,
    AnnualUnitQuota    SMALLINT     NOT NULL,
    LicenseNumber      VARCHAR(20)  NOT NULL,
    CreatedDate        DATETIME2(3) NOT NULL CONSTRAINT DF_SalesRepresentative_CreatedDate  DEFAULT (SYSDATETIME()),
    ModifiedDate       DATETIME2(3) NOT NULL CONSTRAINT DF_SalesRepresentative_ModifiedDate DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_SalesRepresentative PRIMARY KEY CLUSTERED (EmployeeID),
    CONSTRAINT UQ_SalesRepresentative_License UNIQUE (LicenseNumber),
    CONSTRAINT FK_SalesRepresentative_Employee  FOREIGN KEY (EmployeeID) REFERENCES src.Employee (EmployeeID),
    CONSTRAINT FK_SalesRepresentative_Community FOREIGN KEY (PrimaryCommunityID) REFERENCES src.Community (CommunityID),
    CONSTRAINT CK_SalesRepresentative_Commission CHECK (CommissionRate BETWEEN 0.0050 AND 0.0500),
    CONSTRAINT CK_SalesRepresentative_Quota CHECK (AnnualUnitQuota BETWEEN 1 AND 200)
);

CREATE TABLE src.Customer (
    CustomerID     INT           NOT NULL,
    CustomerNumber VARCHAR(10)   NOT NULL,
    FirstName      NVARCHAR(50)  NOT NULL,
    LastName       NVARCHAR(50)  NOT NULL,
    Email          VARCHAR(120)  NULL,
    Phone          VARCHAR(20)   NULL,
    AddressLine1   NVARCHAR(100) NOT NULL,
    City           NVARCHAR(50)  NOT NULL,
    StateCode      CHAR(2)       NOT NULL,
    ZipCode        CHAR(5)       NOT NULL,
    BuyerType      VARCHAR(20)   NOT NULL,
    LeadSource     VARCHAR(20)   NOT NULL,
    BirthYear      SMALLINT      NULL,
    CreatedDate    DATETIME2(3)  NOT NULL CONSTRAINT DF_Customer_CreatedDate  DEFAULT (SYSDATETIME()),
    ModifiedDate   DATETIME2(3)  NOT NULL CONSTRAINT DF_Customer_ModifiedDate DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_Customer PRIMARY KEY CLUSTERED (CustomerID),
    CONSTRAINT UQ_Customer_CustomerNumber UNIQUE (CustomerNumber),
    CONSTRAINT CK_Customer_BuyerType  CHECK (BuyerType IN ('First-Time Buyer','Move-Up Buyer','Empty Nester','Investor','Relocation')),
    CONSTRAINT CK_Customer_LeadSource CHECK (LeadSource IN ('Website','Realtor','Walk-In','Referral','Zillow','Social Media','Event')),
    CONSTRAINT CK_Customer_BirthYear  CHECK (BirthYear IS NULL OR BirthYear BETWEEN 1930 AND 2008),
    CONSTRAINT CK_Customer_Email      CHECK (Email IS NULL OR Email LIKE '%_@_%._%'),
    CONSTRAINT CK_Customer_Zip        CHECK (ZipCode LIKE '[0-9][0-9][0-9][0-9][0-9]'),
    CONSTRAINT CK_Customer_State      CHECK (StateCode COLLATE Latin1_General_BIN2 LIKE '[A-Z][A-Z]')
);

/* ============================== HOMES / LOTS ============================== */

CREATE TABLE src.Home (
    HomeID                INT           NOT NULL,
    HomeCode              VARCHAR(16)   NOT NULL,     -- e.g. AUS-03-L042
    CommunityID           INT           NOT NULL,
    HomeModelID           SMALLINT      NOT NULL,
    LotNumber             SMALLINT      NOT NULL,
    StreetAddress         NVARCHAR(100) NOT NULL,
    LotSizeSqFt           INT           NOT NULL,
    LotPremium            DECIMAL(10,2) NOT NULL CONSTRAINT DF_Home_LotPremium DEFAULT (0),
    Elevation             CHAR(1)       NOT NULL,
    IsSpecHome            BIT           NOT NULL CONSTRAINT DF_Home_IsSpecHome  DEFAULT (0),
    IsModelHome           BIT           NOT NULL CONSTRAINT DF_Home_IsModelHome DEFAULT (0),
    ReleaseDate           DATE          NOT NULL,
    ConstructionStartDate DATE          NULL,
    PlannedCompletionDate DATE          NULL,
    ActualCompletionDate  DATE          NULL,
    ConstructionStatus    VARCHAR(20)   NOT NULL,
    ListPrice             DECIMAL(12,2) NULL,         -- current asking price for unsold inventory
    CreatedDate           DATETIME2(3)  NOT NULL CONSTRAINT DF_Home_CreatedDate  DEFAULT (SYSDATETIME()),
    ModifiedDate          DATETIME2(3)  NOT NULL CONSTRAINT DF_Home_ModifiedDate DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_Home PRIMARY KEY CLUSTERED (HomeID),
    CONSTRAINT UQ_Home_HomeCode UNIQUE (HomeCode),
    CONSTRAINT UQ_Home_CommunityLot UNIQUE (CommunityID, LotNumber),
    -- composite FK: the plan built on a lot must be a plan offered in that community
    CONSTRAINT FK_Home_CommunityHomeModel FOREIGN KEY (CommunityID, HomeModelID)
        REFERENCES src.CommunityHomeModel (CommunityID, HomeModelID),
    CONSTRAINT CK_Home_Elevation   CHECK (Elevation IN ('A','B','C','D')),
    CONSTRAINT CK_Home_LotSize     CHECK (LotSizeSqFt BETWEEN 1000 AND 60000),
    CONSTRAINT CK_Home_LotPremium  CHECK (LotPremium >= 0),
    CONSTRAINT CK_Home_SpecOrModel CHECK (NOT (IsSpecHome = 1 AND IsModelHome = 1)),
    CONSTRAINT CK_Home_Status      CHECK (ConstructionStatus IN ('Not Started','Under Construction','Completed')),
    CONSTRAINT CK_Home_StatusDates CHECK (
           (ConstructionStatus = 'Not Started'        AND ConstructionStartDate IS NULL     AND ActualCompletionDate IS NULL)
        OR (ConstructionStatus = 'Under Construction' AND ConstructionStartDate IS NOT NULL AND ActualCompletionDate IS NULL)
        OR (ConstructionStatus = 'Completed'          AND ConstructionStartDate IS NOT NULL AND ActualCompletionDate IS NOT NULL)),
    CONSTRAINT CK_Home_DateOrder   CHECK (ActualCompletionDate >= ConstructionStartDate AND PlannedCompletionDate >= ConstructionStartDate),
    CONSTRAINT CK_Home_ListPrice   CHECK (ListPrice IS NULL OR ListPrice > 0)
);

/* Plan base-price history per community (prices change over time with the market). */
CREATE TABLE src.HomePriceHistory (
    PriceHistoryID       INT           NOT NULL,
    CommunityID          INT           NOT NULL,
    HomeModelID          SMALLINT      NOT NULL,
    EffectiveDate        DATE          NOT NULL,
    BasePrice            DECIMAL(12,2) NOT NULL,
    ChangeReason         VARCHAR(30)   NOT NULL,
    ApprovedByEmployeeID INT           NOT NULL,
    CreatedDate          DATETIME2(3)  NOT NULL CONSTRAINT DF_HomePriceHistory_CreatedDate  DEFAULT (SYSDATETIME()),
    ModifiedDate         DATETIME2(3)  NOT NULL CONSTRAINT DF_HomePriceHistory_ModifiedDate DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_HomePriceHistory PRIMARY KEY CLUSTERED (PriceHistoryID),
    CONSTRAINT UQ_HomePriceHistory_Effective UNIQUE (CommunityID, HomeModelID, EffectiveDate),
    CONSTRAINT FK_HomePriceHistory_CommunityHomeModel FOREIGN KEY (CommunityID, HomeModelID)
        REFERENCES src.CommunityHomeModel (CommunityID, HomeModelID),
    CONSTRAINT FK_HomePriceHistory_ApprovedBy FOREIGN KEY (ApprovedByEmployeeID) REFERENCES src.Employee (EmployeeID),
    CONSTRAINT CK_HomePriceHistory_Price  CHECK (BasePrice > 0),
    CONSTRAINT CK_HomePriceHistory_Reason CHECK (ChangeReason IN ('Initial Release','Market Adjustment','Cost Increase',
                                                                  'Annual Review','Competitive Pricing','Price Reduction'))
);

/* Home inventory register: status history of every lot/home as builder inventory. */
CREATE TABLE src.HomeInventory (
    InventoryID     INT           NOT NULL,
    HomeID          INT           NOT NULL,
    InventoryStatus VARCHAR(30)   NOT NULL,
    StatusStartDate DATE          NOT NULL,
    StatusEndDate   DATE          NULL,           -- date the next status began (exclusive end); NULL = current
    ListPrice       DECIMAL(12,2) NULL,
    CreatedDate     DATETIME2(3)  NOT NULL CONSTRAINT DF_HomeInventory_CreatedDate  DEFAULT (SYSDATETIME()),
    ModifiedDate    DATETIME2(3)  NOT NULL CONSTRAINT DF_HomeInventory_ModifiedDate DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_HomeInventory PRIMARY KEY CLUSTERED (InventoryID),
    CONSTRAINT UQ_HomeInventory_HomeStart UNIQUE (HomeID, StatusStartDate),
    CONSTRAINT FK_HomeInventory_Home FOREIGN KEY (HomeID) REFERENCES src.Home (HomeID),
    CONSTRAINT CK_HomeInventory_Status CHECK (InventoryStatus IN ('Available Lot','Spec - Under Construction','Spec - Completed',
                                                                  'Model Home','Under Contract','Closed')),
    CONSTRAINT CK_HomeInventory_Dates  CHECK (StatusEndDate IS NULL OR StatusEndDate >= StatusStartDate),
    CONSTRAINT CK_HomeInventory_Price  CHECK (ListPrice IS NULL OR ListPrice > 0)
);

/* ================================ SALES =================================== */

CREATE TABLE src.SalesTransaction (
    SalesID              INT           NOT NULL,
    ContractNumber       VARCHAR(20)   NOT NULL,
    HomeID               INT           NOT NULL,
    CustomerID           INT           NOT NULL,
    SalesRepEmployeeID   INT           NOT NULL,
    ContractDate         DATE          NOT NULL,
    SaleType             VARCHAR(10)   NOT NULL,
    BasePrice            DECIMAL(12,2) NOT NULL,
    LotPremium           DECIMAL(10,2) NOT NULL CONSTRAINT DF_SalesTransaction_LotPremium DEFAULT (0),
    OptionsAmount        DECIMAL(12,2) NOT NULL CONSTRAINT DF_SalesTransaction_Options    DEFAULT (0),
    IncentiveAmount      DECIMAL(12,2) NOT NULL CONSTRAINT DF_SalesTransaction_Incentive  DEFAULT (0),
    NetSalesPrice        AS (BasePrice + LotPremium + OptionsAmount - IncentiveAmount) PERSISTED,
    FinancingType        VARCHAR(15)   NOT NULL,
    RealtorInvolved      BIT           NOT NULL CONSTRAINT DF_SalesTransaction_Realtor DEFAULT (0),
    EarnestMoneyAmount   DECIMAL(10,2) NOT NULL,
    ScheduledClosingDate DATE          NOT NULL,
    ActualClosingDate    DATE          NULL,
    SaleStatus           VARCHAR(10)   NOT NULL,
    CreatedDate          DATETIME2(3)  NOT NULL CONSTRAINT DF_SalesTransaction_CreatedDate  DEFAULT (SYSDATETIME()),
    ModifiedDate         DATETIME2(3)  NOT NULL CONSTRAINT DF_SalesTransaction_ModifiedDate DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_SalesTransaction PRIMARY KEY CLUSTERED (SalesID),
    CONSTRAINT UQ_SalesTransaction_ContractNumber UNIQUE (ContractNumber),
    CONSTRAINT FK_SalesTransaction_Home     FOREIGN KEY (HomeID)             REFERENCES src.Home (HomeID),
    CONSTRAINT FK_SalesTransaction_Customer FOREIGN KEY (CustomerID)         REFERENCES src.Customer (CustomerID),
    CONSTRAINT FK_SalesTransaction_SalesRep FOREIGN KEY (SalesRepEmployeeID) REFERENCES src.SalesRepresentative (EmployeeID),
    CONSTRAINT CK_SalesTransaction_SaleType  CHECK (SaleType IN ('Presale','Spec','Model')),
    CONSTRAINT CK_SalesTransaction_Status    CHECK (SaleStatus IN ('Pending','Closed','Cancelled')),
    CONSTRAINT CK_SalesTransaction_Financing CHECK (FinancingType IN ('Conventional','FHA','VA','Jumbo','Cash','USDA')),
    CONSTRAINT CK_SalesTransaction_Amounts   CHECK (BasePrice > 0 AND LotPremium >= 0 AND OptionsAmount >= 0 AND IncentiveAmount >= 0
                                                    AND EarnestMoneyAmount > 0),
    CONSTRAINT CK_SalesTransaction_Incentive CHECK (IncentiveAmount <= (BasePrice + LotPremium + OptionsAmount) * 0.25),
    CONSTRAINT CK_SalesTransaction_Dates     CHECK (ScheduledClosingDate >= ContractDate
                                                    AND (ActualClosingDate IS NULL OR ActualClosingDate >= ContractDate)),
    CONSTRAINT CK_SalesTransaction_Closed    CHECK ((SaleStatus = 'Closed' AND ActualClosingDate IS NOT NULL)
                                                 OR (SaleStatus <> 'Closed' AND ActualClosingDate IS NULL))
);

CREATE TABLE src.SalesCancellation (
    CancellationID         INT           NOT NULL,
    SalesID                INT           NOT NULL,
    CancellationDate       DATE          NOT NULL,
    CancellationReasonID   TINYINT       NOT NULL,
    DepositRefundAmount    DECIMAL(10,2) NOT NULL CONSTRAINT DF_SalesCancellation_Refund    DEFAULT (0),
    DepositForfeitedAmount DECIMAL(10,2) NOT NULL CONSTRAINT DF_SalesCancellation_Forfeited DEFAULT (0),
    Notes                  NVARCHAR(200) NULL,
    CreatedDate            DATETIME2(3)  NOT NULL CONSTRAINT DF_SalesCancellation_CreatedDate  DEFAULT (SYSDATETIME()),
    ModifiedDate           DATETIME2(3)  NOT NULL CONSTRAINT DF_SalesCancellation_ModifiedDate DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_SalesCancellation PRIMARY KEY CLUSTERED (CancellationID),
    CONSTRAINT UQ_SalesCancellation_SalesID UNIQUE (SalesID),
    CONSTRAINT FK_SalesCancellation_Sales  FOREIGN KEY (SalesID) REFERENCES src.SalesTransaction (SalesID),
    CONSTRAINT FK_SalesCancellation_Reason FOREIGN KEY (CancellationReasonID) REFERENCES src.CancellationReason (CancellationReasonID),
    CONSTRAINT CK_SalesCancellation_Amounts CHECK (DepositRefundAmount >= 0 AND DepositForfeitedAmount >= 0)
);

CREATE TABLE src.DesignSelection (
    SelectionID   INT           NOT NULL,
    HomeID        INT           NOT NULL,
    SalesID       INT           NULL,             -- NULL for builder (spec/model) selections
    OptionID      SMALLINT      NOT NULL,
    SelectionDate DATE          NOT NULL,
    Quantity      SMALLINT      NOT NULL,
    UnitPrice     DECIMAL(10,2) NOT NULL,
    UnitCost      DECIMAL(10,2) NOT NULL,
    ExtendedPrice AS (CAST(Quantity * UnitPrice AS DECIMAL(12,2))) PERSISTED,
    ExtendedCost  AS (CAST(Quantity * UnitCost  AS DECIMAL(12,2))) PERSISTED,
    SelectedBy    VARCHAR(7)    NOT NULL,
    IsChangeOrder BIT           NOT NULL CONSTRAINT DF_DesignSelection_IsChangeOrder DEFAULT (0),
    CreatedDate   DATETIME2(3)  NOT NULL CONSTRAINT DF_DesignSelection_CreatedDate  DEFAULT (SYSDATETIME()),
    ModifiedDate  DATETIME2(3)  NOT NULL CONSTRAINT DF_DesignSelection_ModifiedDate DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_DesignSelection PRIMARY KEY CLUSTERED (SelectionID),
    CONSTRAINT FK_DesignSelection_Home   FOREIGN KEY (HomeID)   REFERENCES src.Home (HomeID),
    CONSTRAINT FK_DesignSelection_Sales  FOREIGN KEY (SalesID)  REFERENCES src.SalesTransaction (SalesID),
    CONSTRAINT FK_DesignSelection_Option FOREIGN KEY (OptionID) REFERENCES src.DesignOption (OptionID),
    CONSTRAINT CK_DesignSelection_Quantity   CHECK (Quantity BETWEEN 1 AND 50),
    CONSTRAINT CK_DesignSelection_Price      CHECK (UnitPrice >= 0 AND UnitCost >= 0),
    CONSTRAINT CK_DesignSelection_SelectedBy CHECK ((SelectedBy = 'Buyer' AND SalesID IS NOT NULL)
                                                 OR (SelectedBy = 'Builder' AND SalesID IS NULL))
);

CREATE TABLE src.CustomerPayment (
    PaymentID        INT           NOT NULL,
    PaymentReference VARCHAR(16)   NOT NULL,
    SalesID          INT           NOT NULL,
    PaymentTypeID    TINYINT       NOT NULL,
    DueDate          DATE          NOT NULL,
    PaymentDate      DATE          NULL,
    Amount           DECIMAL(12,2) NOT NULL,
    PaymentMethod    VARCHAR(15)   NULL,
    PaymentStatus    VARCHAR(10)   NOT NULL,
    CreatedDate      DATETIME2(3)  NOT NULL CONSTRAINT DF_CustomerPayment_CreatedDate  DEFAULT (SYSDATETIME()),
    ModifiedDate     DATETIME2(3)  NOT NULL CONSTRAINT DF_CustomerPayment_ModifiedDate DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_CustomerPayment PRIMARY KEY CLUSTERED (PaymentID),
    CONSTRAINT UQ_CustomerPayment_Reference UNIQUE (PaymentReference),
    CONSTRAINT FK_CustomerPayment_Sales       FOREIGN KEY (SalesID)       REFERENCES src.SalesTransaction (SalesID),
    CONSTRAINT FK_CustomerPayment_PaymentType FOREIGN KEY (PaymentTypeID) REFERENCES src.PaymentType (PaymentTypeID),
    CONSTRAINT CK_CustomerPayment_Amount CHECK (Amount > 0),
    CONSTRAINT CK_CustomerPayment_Status CHECK (PaymentStatus IN ('Completed','Scheduled','Overdue','Returned')),
    CONSTRAINT CK_CustomerPayment_Method CHECK (PaymentMethod IS NULL OR PaymentMethod IN ('Wire','ACH','Check','Cashier''s Check')),
    CONSTRAINT CK_CustomerPayment_StatusDate CHECK ((PaymentStatus IN ('Completed','Returned') AND PaymentDate IS NOT NULL)
                                                 OR (PaymentStatus IN ('Scheduled','Overdue') AND PaymentDate IS NULL))
);

/* ========================= CONSTRUCTION & PURCHASING ======================= */

CREATE TABLE src.Vendor (
    VendorID                INT           NOT NULL,
    VendorNumber            VARCHAR(8)    NOT NULL,
    VendorName              NVARCHAR(100) NOT NULL,
    PrimaryCostCategoryID   TINYINT       NOT NULL,
    DivisionID              SMALLINT      NULL,      -- NULL = national supplier
    ContactName             NVARCHAR(80)  NULL,
    Phone                   VARCHAR(20)   NULL,
    Email                   VARCHAR(120)  NULL,
    City                    NVARCHAR(50)  NULL,
    StateCode               CHAR(2)       NULL,
    PaymentTerms            VARCHAR(10)   NOT NULL,
    InsuranceExpirationDate DATE          NULL,
    OnboardedDate           DATE          NOT NULL,
    IsActive                BIT           NOT NULL CONSTRAINT DF_Vendor_IsActive DEFAULT (1),
    CreatedDate             DATETIME2(3)  NOT NULL CONSTRAINT DF_Vendor_CreatedDate  DEFAULT (SYSDATETIME()),
    ModifiedDate            DATETIME2(3)  NOT NULL CONSTRAINT DF_Vendor_ModifiedDate DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_Vendor PRIMARY KEY CLUSTERED (VendorID),
    CONSTRAINT UQ_Vendor_VendorNumber UNIQUE (VendorNumber),
    CONSTRAINT FK_Vendor_CostCategory FOREIGN KEY (PrimaryCostCategoryID) REFERENCES src.CostCategory (CostCategoryID),
    CONSTRAINT FK_Vendor_Division     FOREIGN KEY (DivisionID) REFERENCES src.Division (DivisionID),
    CONSTRAINT CK_Vendor_PaymentTerms CHECK (PaymentTerms IN ('Net 15','Net 30','Net 45','Net 60'))
);

CREATE TABLE src.PurchaseOrder (
    POID                    INT           NOT NULL,
    PONumber                VARCHAR(12)   NOT NULL,
    HomeID                  INT           NOT NULL,
    VendorID                INT           NOT NULL,
    CostCategoryID          TINYINT       NOT NULL,
    POType                  VARCHAR(8)    NOT NULL,     -- Original commitment or Variance (VPO)
    VarianceReason          VARCHAR(30)   NULL,
    IssueDate               DATE          NOT NULL,
    ScheduledStartDate      DATE          NOT NULL,
    ScheduledCompletionDate DATE          NOT NULL,
    ActualCompletionDate    DATE          NULL,
    POAmount                DECIMAL(12,2) NOT NULL,
    POStatus                VARCHAR(10)   NOT NULL,
    CreatedDate             DATETIME2(3)  NOT NULL CONSTRAINT DF_PurchaseOrder_CreatedDate  DEFAULT (SYSDATETIME()),
    ModifiedDate            DATETIME2(3)  NOT NULL CONSTRAINT DF_PurchaseOrder_ModifiedDate DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_PurchaseOrder PRIMARY KEY CLUSTERED (POID),
    CONSTRAINT UQ_PurchaseOrder_PONumber UNIQUE (PONumber),
    CONSTRAINT FK_PurchaseOrder_Home         FOREIGN KEY (HomeID)         REFERENCES src.Home (HomeID),
    CONSTRAINT FK_PurchaseOrder_Vendor       FOREIGN KEY (VendorID)       REFERENCES src.Vendor (VendorID),
    CONSTRAINT FK_PurchaseOrder_CostCategory FOREIGN KEY (CostCategoryID) REFERENCES src.CostCategory (CostCategoryID),
    CONSTRAINT CK_PurchaseOrder_Type     CHECK (POType IN ('Original','Variance')),
    CONSTRAINT CK_PurchaseOrder_Variance CHECK ((POType = 'Variance' AND VarianceReason IS NOT NULL)
                                             OR (POType = 'Original' AND VarianceReason IS NULL)),
    CONSTRAINT CK_PurchaseOrder_Amount   CHECK (POAmount > 0),
    CONSTRAINT CK_PurchaseOrder_Dates    CHECK (ScheduledCompletionDate >= ScheduledStartDate),
    CONSTRAINT CK_PurchaseOrder_Status   CHECK (POStatus IN ('Issued','Completed','Paid','Void'))
);

/* Job-cost ledger: budget vs. actual per home per cost category. */
CREATE TABLE src.ConstructionCost (
    ConstructionCostID INT           NOT NULL,
    HomeID             INT           NOT NULL,
    CostCategoryID     TINYINT       NOT NULL,
    BudgetAmount       DECIMAL(12,2) NOT NULL,
    ActualAmount       DECIMAL(12,2) NULL,
    CostStatus         VARCHAR(12)   NOT NULL,
    LastPostedDate     DATE          NULL,
    CreatedDate        DATETIME2(3)  NOT NULL CONSTRAINT DF_ConstructionCost_CreatedDate  DEFAULT (SYSDATETIME()),
    ModifiedDate       DATETIME2(3)  NOT NULL CONSTRAINT DF_ConstructionCost_ModifiedDate DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_ConstructionCost PRIMARY KEY CLUSTERED (ConstructionCostID),
    CONSTRAINT UQ_ConstructionCost_HomeCategory UNIQUE (HomeID, CostCategoryID),
    CONSTRAINT FK_ConstructionCost_Home         FOREIGN KEY (HomeID)         REFERENCES src.Home (HomeID),
    CONSTRAINT FK_ConstructionCost_CostCategory FOREIGN KEY (CostCategoryID) REFERENCES src.CostCategory (CostCategoryID),
    CONSTRAINT CK_ConstructionCost_Amounts CHECK (BudgetAmount >= 0 AND (ActualAmount IS NULL OR ActualAmount >= 0)),
    CONSTRAINT CK_ConstructionCost_Status  CHECK ((CostStatus = 'Budgeted' AND ActualAmount IS NULL AND LastPostedDate IS NULL)
                                               OR (CostStatus IN ('In Progress','Final') AND ActualAmount IS NOT NULL AND LastPostedDate IS NOT NULL))
);

CREATE TABLE src.ConstructionMilestone (
    MilestoneID     INT          NOT NULL,
    HomeID          INT          NOT NULL,
    MilestoneTypeID TINYINT      NOT NULL,
    PlannedDate     DATE         NOT NULL,
    ActualDate      DATE         NULL,
    DelayDays       AS (DATEDIFF(DAY, PlannedDate, ActualDate)) PERSISTED,   -- negative = ahead of schedule
    DelayReason     VARCHAR(25)  NULL,
    CreatedDate     DATETIME2(3) NOT NULL CONSTRAINT DF_ConstructionMilestone_CreatedDate  DEFAULT (SYSDATETIME()),
    ModifiedDate    DATETIME2(3) NOT NULL CONSTRAINT DF_ConstructionMilestone_ModifiedDate DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_ConstructionMilestone PRIMARY KEY CLUSTERED (MilestoneID),
    CONSTRAINT UQ_ConstructionMilestone_HomeType UNIQUE (HomeID, MilestoneTypeID),
    CONSTRAINT FK_ConstructionMilestone_Home FOREIGN KEY (HomeID) REFERENCES src.Home (HomeID),
    CONSTRAINT FK_ConstructionMilestone_Type FOREIGN KEY (MilestoneTypeID) REFERENCES src.MilestoneType (MilestoneTypeID),
    CONSTRAINT CK_ConstructionMilestone_Reason CHECK (DelayReason IS NULL OR DelayReason IN
        ('Weather','Material Shortage','Labor Shortage','Inspection Failure','Permit Delay','Design Change','Vendor Performance'))
);
GO

DECLARE @SrcTables int = (SELECT COUNT(*) FROM sys.tables WHERE schema_id = SCHEMA_ID('src'));
PRINT CONCAT('Source OLTP tables created: ', @SrcTables);
GO
