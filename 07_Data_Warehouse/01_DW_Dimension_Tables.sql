/* =============================================================================
   Script  : 07_Data_Warehouse/01_DW_Dimension_Tables.sql
   Purpose : Dimension tables for the star schema (Kimball style).

   Conventions
     <Name>Key        integer surrogate key (IDENTITY); -1 = "Unknown / not applicable" member
     <Name>ID         business key from the source system
     SCD Type 1       attribute is overwritten (corrections, current-state descriptors)
     SCD Type 2       a change creates a new version row; facts keep the version that
                      was in effect on the transaction date
     EffectiveFrom/To version validity [From, To); the current version has To = 9999-12-31
     HashType1/2      SHA2_256 of the Type 1 / Type 2 attribute sets (cheap change detection)

   SCD choices (why)
     DimCustomer   Type 2 on address and buyer segment: a sale must report the
                   buyer's market/segment at contract time. Names/contact = Type 1.
     DimEmployee   Type 2 on title, department, division, manager, status and primary
                   community: rep performance must roll up to the team the rep was on
                   when selling. (Primary community started as Type 1; the transfer test
                   showed an old version pointing at the new division's community.)
     DimCommunity  Type 2 on status, HOA fee and lot count: margin/price analysis
                   should see the HOA fee and lifecycle stage in effect at the time.
     Others        Type 1 (reference data or descriptors where history isn't needed).
                   DimHome is Type 1 on purpose: a home's status changes many times,
                   and that history is modeled as a fact (FactInventorySnapshot)
                   instead of exploding the dimension.
   ============================================================================= */
USE Homebuilding_Analytics;
GO
SET NOCOUNT ON;
GO

-- facts reference dimensions, so drop facts first when re-running
DECLARE @drop nvarchar(max) = N'';
SELECT @drop += N'DROP TABLE dw.' + QUOTENAME(name) + N';' + CHAR(10)
FROM sys.tables WHERE schema_id = SCHEMA_ID(N'dw') AND name LIKE N'Fact%';
SELECT @drop += N'DROP TABLE dw.' + QUOTENAME(name) + N';' + CHAR(10)
FROM sys.tables WHERE schema_id = SCHEMA_ID(N'dw') AND name LIKE N'Dim%';
EXEC sys.sp_executesql @drop;
GO

/* ------------------------------- DimDate ---------------------------------- */
CREATE TABLE dw.DimDate (
    DateKey         int          NOT NULL CONSTRAINT PK_DimDate PRIMARY KEY,   -- yyyymmdd
    FullDate        date         NULL,
    DayOfMonth      tinyint      NULL,
    DayName         varchar(10)  NULL,
    DayOfWeekNumber tinyint      NULL,          -- 1 = Monday ... 7 = Sunday (independent of @@DATEFIRST)
    IsWeekend       bit          NULL,
    ISOWeek         tinyint      NULL,
    MonthNumber     tinyint      NULL,
    MonthName       varchar(10)  NULL,
    MonthShortName  char(3)      NULL,
    QuarterNumber   tinyint      NULL,
    QuarterName     char(2)      NULL,
    YearNumber      smallint     NULL,
    YearMonth       char(7)      NULL,          -- 2024-03
    YearMonthKey    int          NULL,          -- 202403
    YearQuarter     char(7)      NULL,          -- 2024-Q1
    MonthStartDate  date         NULL,
    MonthEndDate    date         NULL,
    IsMonthEnd      bit          NULL,
    SellingSeason   varchar(10)  NULL,          -- Spring = Mar-May (peak), Summer, Fall, Winter
    IsUSHoliday     bit          NULL,
    HolidayName     varchar(40)  NULL,
    FiscalYear      smallint     NULL,          -- fiscal year = calendar year for this company
    FiscalQuarter   tinyint      NULL
);
GO

CREATE OR ALTER PROCEDURE dw.usp_PopulateDimDate
    @StartDate date = '2018-01-01',
    @EndDate   date = '2028-12-31'
AS
BEGIN
    SET NOCOUNT ON;
    DELETE dw.DimDate;

    INSERT dw.DimDate (DateKey, DayName, MonthName, MonthShortName, QuarterName, YearMonth, YearQuarter, SellingSeason, HolidayName)
    VALUES (-1, 'Unknown', 'Unknown', 'UNK', 'NA', 'Unknown', 'Unknown', 'Unknown', NULL);

    WITH d AS (
        SELECT DATEADD(DAY, n.n, @StartDate) AS D
        FROM gen.Numbers n
        WHERE n.n <= DATEDIFF(DAY, @StartDate, @EndDate)
    ), b AS (
        SELECT D, YEAR(D) AS Y, MONTH(D) AS M, DAY(D) AS DD,
               (DATEDIFF(DAY, '19000101', D) % 7) + 1 AS DOW            -- 1900-01-01 was a Monday
        FROM d
    )
    INSERT dw.DimDate (DateKey, FullDate, DayOfMonth, DayName, DayOfWeekNumber, IsWeekend, ISOWeek, MonthNumber, MonthName,
                       MonthShortName, QuarterNumber, QuarterName, YearNumber, YearMonth, YearMonthKey, YearQuarter,
                       MonthStartDate, MonthEndDate, IsMonthEnd, SellingSeason, IsUSHoliday, HolidayName, FiscalYear, FiscalQuarter)
    SELECT Y * 10000 + M * 100 + DD, D, DD,
           CHOOSE(DOW, 'Monday','Tuesday','Wednesday','Thursday','Friday','Saturday','Sunday'), DOW,
           CASE WHEN DOW IN (6, 7) THEN 1 ELSE 0 END,
           DATEPART(ISO_WEEK, D), M,
           CHOOSE(M, 'January','February','March','April','May','June','July','August','September','October','November','December'),
           CHOOSE(M, 'Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'),
           (M - 1) / 3 + 1, CONCAT('Q', (M - 1) / 3 + 1), Y,
           CONCAT(Y, '-', RIGHT(CONCAT('0', M), 2)), Y * 100 + M, CONCAT(Y, '-Q', (M - 1) / 3 + 1),
           DATEFROMPARTS(Y, M, 1), EOMONTH(D), CASE WHEN D = EOMONTH(D) THEN 1 ELSE 0 END,
           CASE WHEN M BETWEEN 3 AND 5 THEN 'Spring' WHEN M BETWEEN 6 AND 8 THEN 'Summer'
                WHEN M BETWEEN 9 AND 11 THEN 'Fall' ELSE 'Winter' END,
           CASE WHEN h.Name IS NULL THEN 0 ELSE 1 END, h.Name,
           Y, (M - 1) / 3 + 1
    FROM b
    OUTER APPLY (
        -- U.S. federal holidays (actual date, not the observed weekday)
        SELECT TOP (1) x.Name FROM (VALUES
            (CASE WHEN M = 1  AND DD = 1                             THEN 'New Year''s Day' END),
            (CASE WHEN M = 1  AND DOW = 1 AND DD BETWEEN 15 AND 21  THEN 'Martin Luther King Jr. Day' END),
            (CASE WHEN M = 2  AND DOW = 1 AND DD BETWEEN 15 AND 21  THEN 'Presidents Day' END),
            (CASE WHEN M = 5  AND DOW = 1 AND DD >= 25              THEN 'Memorial Day' END),
            (CASE WHEN M = 6  AND DD = 19 AND Y >= 2021             THEN 'Juneteenth' END),
            (CASE WHEN M = 7  AND DD = 4                             THEN 'Independence Day' END),
            (CASE WHEN M = 9  AND DOW = 1 AND DD <= 7               THEN 'Labor Day' END),
            (CASE WHEN M = 10 AND DOW = 1 AND DD BETWEEN 8 AND 14   THEN 'Columbus Day' END),
            (CASE WHEN M = 11 AND DD = 11                            THEN 'Veterans Day' END),
            (CASE WHEN M = 11 AND DOW = 4 AND DD BETWEEN 22 AND 28  THEN 'Thanksgiving Day' END),
            (CASE WHEN M = 12 AND DD = 25                            THEN 'Christmas Day' END)) x(Name)
        WHERE x.Name IS NOT NULL) h;
END;
GO

EXEC dw.usp_PopulateDimDate;
GO

/* ------------------------- Type 1 dimensions ------------------------------ */
CREATE TABLE dw.DimDivision (
    DivisionKey        int IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimDivision PRIMARY KEY,
    DivisionID         smallint      NOT NULL,
    DivisionCode       char(3)       NOT NULL,
    DivisionName       nvarchar(60)  NOT NULL,
    RegionCode         char(3)       NOT NULL,
    RegionName         nvarchar(50)  NOT NULL,
    MarketCity         nvarchar(50)  NOT NULL,
    StateCode          char(2)       NOT NULL,
    TimeZone           varchar(30)   NOT NULL,
    EstablishedDate    date          NULL,
    IsActive           bit           NOT NULL,
    RowHash            varbinary(32) NULL,
    DW_InsertedBatchID int NULL, DW_UpdatedBatchID int NULL,
    DW_InsertedAt      datetime2(3)  NOT NULL CONSTRAINT DF_DimDivision_InsertedAt DEFAULT (SYSDATETIME()),
    DW_UpdatedAt       datetime2(3)  NOT NULL CONSTRAINT DF_DimDivision_UpdatedAt  DEFAULT (SYSDATETIME()),
    CONSTRAINT UQ_DimDivision_DivisionID UNIQUE (DivisionID)
);

CREATE TABLE dw.DimHomeModel (
    HomeModelKey       int IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimHomeModel PRIMARY KEY,
    HomeModelID        smallint      NOT NULL,
    ModelCode          varchar(10)   NOT NULL,
    ModelName          nvarchar(50)  NOT NULL,
    Series             varchar(20)   NOT NULL,
    SquareFeet         smallint      NULL,
    SizeBand           varchar(20)   NOT NULL,
    Bedrooms           tinyint       NULL,
    Bathrooms          decimal(3,1)  NULL,
    Stories            tinyint       NULL,
    GarageSpaces       tinyint       NULL,
    IntroducedDate     date          NULL,
    RetiredDate        date          NULL,
    IsActive           bit           NOT NULL,
    RowHash            varbinary(32) NULL,
    DW_InsertedBatchID int NULL, DW_UpdatedBatchID int NULL,
    DW_InsertedAt      datetime2(3)  NOT NULL CONSTRAINT DF_DimHomeModel_InsertedAt DEFAULT (SYSDATETIME()),
    DW_UpdatedAt       datetime2(3)  NOT NULL CONSTRAINT DF_DimHomeModel_UpdatedAt  DEFAULT (SYSDATETIME()),
    CONSTRAINT UQ_DimHomeModel_HomeModelID UNIQUE (HomeModelID)
);

CREATE TABLE dw.DimHome (
    HomeKey               int IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimHome PRIMARY KEY,
    HomeID                int           NOT NULL,
    HomeCode              varchar(16)   NOT NULL,
    CommunityID           int           NOT NULL,
    CommunityName         nvarchar(80)  NOT NULL,
    HomeModelID           smallint      NOT NULL,
    ModelName             nvarchar(50)  NOT NULL,
    LotNumber             smallint      NULL,
    StreetAddress         nvarchar(100) NULL,
    LotSizeSqFt           int           NULL,
    LotPremium            decimal(10,2) NULL,
    Elevation             char(1)       NULL,
    HomeType              varchar(10)   NOT NULL,     -- Presale, Spec, Model (how the builder started it)
    IsSpecHome            bit           NOT NULL,
    IsModelHome           bit           NOT NULL,
    ReleaseDate           date          NULL,
    ConstructionStartDate date          NULL,
    PlannedCompletionDate date          NULL,
    ActualCompletionDate  date          NULL,
    ConstructionStatus    varchar(20)   NOT NULL,
    CurrentListPrice      decimal(12,2) NULL,
    RowHash               varbinary(32) NULL,
    DW_InsertedBatchID int NULL, DW_UpdatedBatchID int NULL,
    DW_InsertedAt         datetime2(3)  NOT NULL CONSTRAINT DF_DimHome_InsertedAt DEFAULT (SYSDATETIME()),
    DW_UpdatedAt          datetime2(3)  NOT NULL CONSTRAINT DF_DimHome_UpdatedAt  DEFAULT (SYSDATETIME()),
    CONSTRAINT UQ_DimHome_HomeID UNIQUE (HomeID)
);

CREATE TABLE dw.DimVendor (
    VendorKey               int IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimVendor PRIMARY KEY,
    VendorID                int           NOT NULL,
    VendorNumber            varchar(8)    NOT NULL,
    VendorName              nvarchar(100) NOT NULL,
    Trade                   nvarchar(40)  NOT NULL,
    DivisionName            nvarchar(60)  NOT NULL,     -- 'National' for national suppliers
    City                    nvarchar(50)  NULL,
    StateCode               char(2)       NULL,
    PaymentTerms            varchar(10)   NOT NULL,
    InsuranceExpirationDate date          NULL,
    OnboardedDate           date          NULL,
    IsActive                bit           NOT NULL,
    RowHash                 varbinary(32) NULL,
    DW_InsertedBatchID int NULL, DW_UpdatedBatchID int NULL,
    DW_InsertedAt           datetime2(3)  NOT NULL CONSTRAINT DF_DimVendor_InsertedAt DEFAULT (SYSDATETIME()),
    DW_UpdatedAt            datetime2(3)  NOT NULL CONSTRAINT DF_DimVendor_UpdatedAt  DEFAULT (SYSDATETIME()),
    CONSTRAINT UQ_DimVendor_VendorID UNIQUE (VendorID)
);

CREATE TABLE dw.DimCostCategory (
    CostCategoryKey    int IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimCostCategory PRIMARY KEY,
    CostCategoryID     tinyint       NOT NULL,
    CostCode           char(4)       NOT NULL,
    CategoryName       nvarchar(40)  NOT NULL,
    IsVendorPerformed  bit           NOT NULL,
    SortOrder          tinyint       NOT NULL,
    RowHash            varbinary(32) NULL,
    DW_InsertedBatchID int NULL, DW_UpdatedBatchID int NULL,
    DW_InsertedAt      datetime2(3)  NOT NULL CONSTRAINT DF_DimCostCategory_InsertedAt DEFAULT (SYSDATETIME()),
    DW_UpdatedAt       datetime2(3)  NOT NULL CONSTRAINT DF_DimCostCategory_UpdatedAt  DEFAULT (SYSDATETIME()),
    CONSTRAINT UQ_DimCostCategory_ID UNIQUE (CostCategoryID)
);

CREATE TABLE dw.DimMilestoneType (
    MilestoneTypeKey   int IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimMilestoneType PRIMARY KEY,
    MilestoneTypeID    tinyint       NOT NULL,
    MilestoneCode      varchar(10)   NOT NULL,
    MilestoneName      nvarchar(50)  NOT NULL,
    SequenceNumber     tinyint       NOT NULL,
    StandardDayOffset  smallint      NULL,
    ConstructionPhase  varchar(20)   NOT NULL,
    RowHash            varbinary(32) NULL,
    DW_InsertedBatchID int NULL, DW_UpdatedBatchID int NULL,
    DW_InsertedAt      datetime2(3)  NOT NULL CONSTRAINT DF_DimMilestoneType_InsertedAt DEFAULT (SYSDATETIME()),
    DW_UpdatedAt       datetime2(3)  NOT NULL CONSTRAINT DF_DimMilestoneType_UpdatedAt  DEFAULT (SYSDATETIME()),
    CONSTRAINT UQ_DimMilestoneType_ID UNIQUE (MilestoneTypeID)
);

CREATE TABLE dw.DimPaymentType (
    PaymentTypeKey     int IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimPaymentType PRIMARY KEY,
    PaymentTypeID      tinyint       NOT NULL,
    PaymentTypeCode    varchar(5)    NOT NULL,
    PaymentTypeName    nvarchar(40)  NOT NULL,
    CashFlowDirection  smallint      NOT NULL,
    RowHash            varbinary(32) NULL,
    DW_InsertedBatchID int NULL, DW_UpdatedBatchID int NULL,
    DW_InsertedAt      datetime2(3)  NOT NULL CONSTRAINT DF_DimPaymentType_InsertedAt DEFAULT (SYSDATETIME()),
    DW_UpdatedAt       datetime2(3)  NOT NULL CONSTRAINT DF_DimPaymentType_UpdatedAt  DEFAULT (SYSDATETIME()),
    CONSTRAINT UQ_DimPaymentType_ID UNIQUE (PaymentTypeID)
);

CREATE TABLE dw.DimCancellationReason (
    CancellationReasonKey int IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimCancellationReason PRIMARY KEY,
    CancellationReasonID  tinyint       NOT NULL,
    ReasonCode            varchar(10)   NOT NULL,
    ReasonName            nvarchar(60)  NOT NULL,
    ReasonCategory        varchar(20)   NOT NULL,
    RowHash               varbinary(32) NULL,
    DW_InsertedBatchID int NULL, DW_UpdatedBatchID int NULL,
    DW_InsertedAt         datetime2(3)  NOT NULL CONSTRAINT DF_DimCancellationReason_InsertedAt DEFAULT (SYSDATETIME()),
    DW_UpdatedAt          datetime2(3)  NOT NULL CONSTRAINT DF_DimCancellationReason_UpdatedAt  DEFAULT (SYSDATETIME()),
    CONSTRAINT UQ_DimCancellationReason_ID UNIQUE (CancellationReasonID)
);

CREATE TABLE dw.DimDesignOption (
    OptionKey          int IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimDesignOption PRIMARY KEY,
    OptionID           smallint      NOT NULL,
    OptionCode         varchar(10)   NOT NULL,
    OptionName         nvarchar(80)  NOT NULL,
    OptionCategory     nvarchar(40)  NOT NULL,
    UnitOfMeasure      varchar(10)   NOT NULL,
    StandardPrice      decimal(10,2) NULL,
    StandardCost       decimal(10,2) NULL,
    IsStructural       bit           NOT NULL,
    IsActive           bit           NOT NULL,
    RowHash            varbinary(32) NULL,
    DW_InsertedBatchID int NULL, DW_UpdatedBatchID int NULL,
    DW_InsertedAt      datetime2(3)  NOT NULL CONSTRAINT DF_DimDesignOption_InsertedAt DEFAULT (SYSDATETIME()),
    DW_UpdatedAt       datetime2(3)  NOT NULL CONSTRAINT DF_DimDesignOption_UpdatedAt  DEFAULT (SYSDATETIME()),
    CONSTRAINT UQ_DimDesignOption_ID UNIQUE (OptionID)
);

/* Junk dimension: low-cardinality contract flags combined into one small table
   instead of three tiny dimensions on the fact. */
CREATE TABLE dw.DimSaleProfile (
    SaleProfileKey  int IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimSaleProfile PRIMARY KEY,
    SaleType        varchar(10)  NOT NULL,
    FinancingType   varchar(15)  NOT NULL,
    RealtorInvolved bit          NOT NULL,
    SalesChannel    varchar(20)  NOT NULL,       -- 'Realtor co-broke' or 'Direct'
    FinancingGroup  varchar(20)  NOT NULL,       -- Cash / Government (FHA, VA, USDA) / Conventional (incl. Jumbo)
    CONSTRAINT UQ_DimSaleProfile UNIQUE (SaleType, FinancingType, RealtorInvolved)
);

CREATE TABLE dw.DimInventoryStatus (
    InventoryStatusKey  int IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimInventoryStatus PRIMARY KEY,
    InventoryStatus     varchar(30)  NOT NULL CONSTRAINT UQ_DimInventoryStatus UNIQUE,
    StatusGroup         varchar(20)  NOT NULL,   -- Unsold / Backlog / Model
    IsUnsold            bit          NOT NULL,
    SortOrder           tinyint      NOT NULL
);

/* ------------------------- Type 2 dimensions ------------------------------ */
CREATE TABLE dw.DimCommunity (
    CommunityKey       int IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimCommunity PRIMARY KEY,
    CommunityID        int           NOT NULL,
    CommunityCode      varchar(10)   NOT NULL,
    CommunityName      nvarchar(80)  NOT NULL,
    DivisionID         smallint      NOT NULL,
    DivisionName       nvarchar(60)  NOT NULL,
    RegionName         nvarchar(50)  NOT NULL,
    City               nvarchar(50)  NULL,
    StateCode          char(2)       NULL,
    ZipCode            char(5)       NULL,
    CommunityType      varchar(20)   NOT NULL,
    OpenDate           date          NULL,
    CloseOutDate       date          NULL,
    TotalLots          smallint      NULL,          -- Type 2
    HOAMonthlyFee      decimal(8,2)  NULL,          -- Type 2
    CommunityStatus    varchar(15)   NOT NULL,      -- Type 2
    EffectiveFrom      datetime2(3)  NOT NULL,
    EffectiveTo        datetime2(3)  NOT NULL,
    IsCurrent          bit           NOT NULL,
    HashType1          varbinary(32) NULL,
    HashType2          varbinary(32) NULL,
    DW_InsertedBatchID int NULL, DW_UpdatedBatchID int NULL,
    DW_InsertedAt      datetime2(3)  NOT NULL CONSTRAINT DF_DimCommunity_InsertedAt DEFAULT (SYSDATETIME()),
    DW_UpdatedAt       datetime2(3)  NOT NULL CONSTRAINT DF_DimCommunity_UpdatedAt  DEFAULT (SYSDATETIME())
);
CREATE UNIQUE INDEX UX_DimCommunity_Current ON dw.DimCommunity (CommunityID) WHERE IsCurrent = 1;
CREATE INDEX IX_DimCommunity_BK ON dw.DimCommunity (CommunityID, EffectiveFrom, EffectiveTo);

CREATE TABLE dw.DimCustomer (
    CustomerKey        int IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimCustomer PRIMARY KEY,
    CustomerID         int           NOT NULL,
    CustomerNumber     varchar(10)   NOT NULL,
    FirstName          nvarchar(50)  NULL,
    LastName           nvarchar(50)  NULL,
    FullName           nvarchar(101) NOT NULL,
    Email              varchar(120)  NULL,
    Phone              varchar(20)   NULL,
    LeadSource         varchar(20)   NULL,
    BirthYear          smallint      NULL,
    AgeBand            varchar(10)   NOT NULL,
    CustomerSince      date          NULL,
    AddressLine1       nvarchar(100) NULL,          -- Type 2
    City               nvarchar(50)  NULL,          -- Type 2
    StateCode          char(2)       NULL,          -- Type 2
    ZipCode            char(5)       NULL,          -- Type 2
    BuyerType          varchar(20)   NOT NULL,      -- Type 2
    EffectiveFrom      datetime2(3)  NOT NULL,
    EffectiveTo        datetime2(3)  NOT NULL,
    IsCurrent          bit           NOT NULL,
    HashType1          varbinary(32) NULL,
    HashType2          varbinary(32) NULL,
    DW_InsertedBatchID int NULL, DW_UpdatedBatchID int NULL,
    DW_InsertedAt      datetime2(3)  NOT NULL CONSTRAINT DF_DimCustomer_InsertedAt DEFAULT (SYSDATETIME()),
    DW_UpdatedAt       datetime2(3)  NOT NULL CONSTRAINT DF_DimCustomer_UpdatedAt  DEFAULT (SYSDATETIME())
);
CREATE UNIQUE INDEX UX_DimCustomer_Current ON dw.DimCustomer (CustomerID) WHERE IsCurrent = 1;
CREATE INDEX IX_DimCustomer_BK ON dw.DimCustomer (CustomerID, EffectiveFrom, EffectiveTo);

CREATE TABLE dw.DimEmployee (
    EmployeeKey         int IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimEmployee PRIMARY KEY,
    EmployeeID          int           NOT NULL,
    EmployeeNumber      varchar(10)   NOT NULL,
    FirstName           nvarchar(50)  NULL,
    LastName            nvarchar(50)  NULL,
    FullName            nvarchar(101) NOT NULL,
    Email               varchar(120)  NULL,
    HireDate            date          NULL,
    TerminationDate     date          NULL,
    IsSalesRep          bit           NOT NULL,
    CommissionRate      decimal(5,4)  NULL,
    AnnualUnitQuota     smallint      NULL,
    PrimaryCommunityName nvarchar(80) NULL,         -- Type 2
    JobTitle            nvarchar(60)  NOT NULL,     -- Type 2
    Department          varchar(30)   NOT NULL,     -- Type 2
    DivisionID          smallint      NULL,         -- Type 2
    DivisionName        nvarchar(60)  NOT NULL,     -- Type 2 ('Corporate' when no division)
    ManagerEmployeeID   int           NULL,         -- Type 2
    ManagerName         nvarchar(101) NULL,         -- Type 2
    EmploymentStatus    varchar(12)   NOT NULL,     -- Type 2
    EffectiveFrom       datetime2(3)  NOT NULL,
    EffectiveTo         datetime2(3)  NOT NULL,
    IsCurrent           bit           NOT NULL,
    HashType1           varbinary(32) NULL,
    HashType2           varbinary(32) NULL,
    DW_InsertedBatchID int NULL, DW_UpdatedBatchID int NULL,
    DW_InsertedAt       datetime2(3)  NOT NULL CONSTRAINT DF_DimEmployee_InsertedAt DEFAULT (SYSDATETIME()),
    DW_UpdatedAt        datetime2(3)  NOT NULL CONSTRAINT DF_DimEmployee_UpdatedAt  DEFAULT (SYSDATETIME())
);
CREATE UNIQUE INDEX UX_DimEmployee_Current ON dw.DimEmployee (EmployeeID) WHERE IsCurrent = 1;
CREATE INDEX IX_DimEmployee_BK ON dw.DimEmployee (EmployeeID, EffectiveFrom, EffectiveTo);
GO

/* ------------------------- static members --------------------------------- */
-- Unknown (-1) members let every fact row carry a valid foreign key even when a
-- reference is missing or not applicable (e.g. no cancellation reason).
SET IDENTITY_INSERT dw.DimDivision ON;
INSERT dw.DimDivision (DivisionKey, DivisionID, DivisionCode, DivisionName, RegionCode, RegionName, MarketCity, StateCode, TimeZone, IsActive)
VALUES (-1, -1, 'UNK', N'Unknown', 'UNK', N'Unknown', N'Unknown', 'NA', 'Unknown', 0);
SET IDENTITY_INSERT dw.DimDivision OFF;

SET IDENTITY_INSERT dw.DimHomeModel ON;
INSERT dw.DimHomeModel (HomeModelKey, HomeModelID, ModelCode, ModelName, Series, SizeBand, IsActive)
VALUES (-1, -1, 'UNK', N'Unknown', 'Unknown', 'Unknown', 0);
SET IDENTITY_INSERT dw.DimHomeModel OFF;

SET IDENTITY_INSERT dw.DimHome ON;
INSERT dw.DimHome (HomeKey, HomeID, HomeCode, CommunityID, CommunityName, HomeModelID, ModelName, HomeType, IsSpecHome, IsModelHome, ConstructionStatus)
VALUES (-1, -1, 'UNKNOWN', -1, N'Unknown', -1, N'Unknown', 'Unknown', 0, 0, 'Unknown');
SET IDENTITY_INSERT dw.DimHome OFF;

SET IDENTITY_INSERT dw.DimVendor ON;
INSERT dw.DimVendor (VendorKey, VendorID, VendorNumber, VendorName, Trade, DivisionName, PaymentTerms, IsActive)
VALUES (-1, -1, 'UNK', N'Unknown / Not applicable', N'Unknown', N'Unknown', 'Unknown', 0);
SET IDENTITY_INSERT dw.DimVendor OFF;

SET IDENTITY_INSERT dw.DimCostCategory ON;
INSERT dw.DimCostCategory (CostCategoryKey, CostCategoryID, CostCode, CategoryName, IsVendorPerformed, SortOrder)
VALUES (-1, 0, '0000', N'Unknown', 0, 99);
SET IDENTITY_INSERT dw.DimCostCategory OFF;

SET IDENTITY_INSERT dw.DimMilestoneType ON;
INSERT dw.DimMilestoneType (MilestoneTypeKey, MilestoneTypeID, MilestoneCode, MilestoneName, SequenceNumber, ConstructionPhase)
VALUES (-1, 0, 'UNK', N'Unknown', 0, 'Unknown');
SET IDENTITY_INSERT dw.DimMilestoneType OFF;

SET IDENTITY_INSERT dw.DimPaymentType ON;
INSERT dw.DimPaymentType (PaymentTypeKey, PaymentTypeID, PaymentTypeCode, PaymentTypeName, CashFlowDirection)
VALUES (-1, 0, 'UNK', N'Unknown', 1);
SET IDENTITY_INSERT dw.DimPaymentType OFF;

SET IDENTITY_INSERT dw.DimCancellationReason ON;
INSERT dw.DimCancellationReason (CancellationReasonKey, CancellationReasonID, ReasonCode, ReasonName, ReasonCategory)
VALUES (-1, 0, 'NA', N'Not cancelled', 'Not applicable');
SET IDENTITY_INSERT dw.DimCancellationReason OFF;

SET IDENTITY_INSERT dw.DimDesignOption ON;
INSERT dw.DimDesignOption (OptionKey, OptionID, OptionCode, OptionName, OptionCategory, UnitOfMeasure, IsStructural, IsActive)
VALUES (-1, 0, 'UNK', N'Unknown', N'Unknown', 'Unknown', 0, 0);
SET IDENTITY_INSERT dw.DimDesignOption OFF;

SET IDENTITY_INSERT dw.DimSaleProfile ON;
INSERT dw.DimSaleProfile (SaleProfileKey, SaleType, FinancingType, RealtorInvolved, SalesChannel, FinancingGroup)
VALUES (-1, 'Unknown', 'Unknown', 0, 'Unknown', 'Unknown');
SET IDENTITY_INSERT dw.DimSaleProfile OFF;
INSERT dw.DimSaleProfile (SaleType, FinancingType, RealtorInvolved, SalesChannel, FinancingGroup)
SELECT st.v, ft.v, r.v, CASE WHEN r.v = 1 THEN 'Realtor co-broke' ELSE 'Direct' END,
       CASE WHEN ft.v = 'Cash' THEN 'Cash' WHEN ft.v IN ('FHA','VA','USDA') THEN 'Government' ELSE 'Conventional' END
FROM (VALUES ('Presale'),('Spec'),('Model')) st(v)
CROSS JOIN (VALUES ('Conventional'),('FHA'),('VA'),('Jumbo'),('Cash'),('USDA')) ft(v)
CROSS JOIN (VALUES (CAST(0 AS bit)),(CAST(1 AS bit))) r(v);

SET IDENTITY_INSERT dw.DimInventoryStatus ON;
INSERT dw.DimInventoryStatus (InventoryStatusKey, InventoryStatus, StatusGroup, IsUnsold, SortOrder)
VALUES (-1, 'Unknown', 'Unknown', 0, 99), (1, 'Available Lot', 'Unsold', 1, 1), (2, 'Spec - Under Construction', 'Unsold', 1, 2),
       (3, 'Spec - Completed', 'Unsold', 1, 3), (4, 'Model Home', 'Model', 0, 4), (5, 'Under Contract', 'Backlog', 0, 5),
       (6, 'Closed', 'Closed', 0, 6);
SET IDENTITY_INSERT dw.DimInventoryStatus OFF;

SET IDENTITY_INSERT dw.DimCommunity ON;
INSERT dw.DimCommunity (CommunityKey, CommunityID, CommunityCode, CommunityName, DivisionID, DivisionName, RegionName, CommunityType,
                        CommunityStatus, EffectiveFrom, EffectiveTo, IsCurrent)
VALUES (-1, -1, 'UNK', N'Unknown', -1, N'Unknown', N'Unknown', 'Unknown', 'Unknown', '1900-01-01', '9999-12-31', 1);
SET IDENTITY_INSERT dw.DimCommunity OFF;

SET IDENTITY_INSERT dw.DimCustomer ON;
INSERT dw.DimCustomer (CustomerKey, CustomerID, CustomerNumber, FullName, AgeBand, BuyerType, EffectiveFrom, EffectiveTo, IsCurrent)
VALUES (-1, -1, 'UNKNOWN', N'Unknown / Builder', 'Unknown', 'Unknown', '1900-01-01', '9999-12-31', 1);
SET IDENTITY_INSERT dw.DimCustomer OFF;

SET IDENTITY_INSERT dw.DimEmployee ON;
INSERT dw.DimEmployee (EmployeeKey, EmployeeID, EmployeeNumber, FullName, IsSalesRep, JobTitle, Department, DivisionName,
                       EmploymentStatus, EffectiveFrom, EffectiveTo, IsCurrent)
VALUES (-1, -1, 'UNKNOWN', N'Unknown', 0, N'Unknown', 'Unknown', N'Unknown', 'Unknown', '1900-01-01', '9999-12-31', 1);
SET IDENTITY_INSERT dw.DimEmployee OFF;
GO

SELECT name AS DimensionTable FROM sys.tables WHERE schema_id = SCHEMA_ID('dw') ORDER BY name;
SELECT COUNT(*) AS DateRows, MIN(FullDate) AS FirstDate, MAX(FullDate) AS LastDate, SUM(CAST(IsUSHoliday AS int)) AS Holidays FROM dw.DimDate;
GO
