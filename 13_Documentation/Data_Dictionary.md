# Data dictionary

Generated from the database catalog (`sys.columns`, keys and `MS_Description` extended properties) after a full build.
Source tables (`src`) carry their descriptions as extended properties; warehouse notes come from the comments in the DDL scripts.
Staging (`stg`) and ODS (`ods`) tables mirror the source tables column for column (staging as text, ODS typed plus audit columns), so they are not repeated here.

## Contents

- [Source system (src)](#source-system-src)
- [Warehouse (dw)](#warehouse-dw)
- [Reporting views (rpt)](#reporting-views-rpt)

## Source system (src)

25 tables in third normal form with primary, foreign, unique and check constraints. `ModifiedDate` drives incremental extraction.

### src.CancellationReason

Lookup of standardized cancellation reasons.

| Column | Type | Null | Keys | Description |
|---|---|---|---|---|
| CancellationReasonID | tinyint | N | PK |  |
| ReasonCode | varchar(10) | N |  |  |
| ReasonName | nvarchar(60) | N |  |  |
| ReasonCategory | varchar(20) | N |  |  |
| CreatedDate | datetime2 | N |  | Timestamp the row was created in the source application. |
| ModifiedDate | datetime2 | N |  | Timestamp of the last change. Watermark column for incremental extraction (maintained by trigger). |

### src.Community

Master-planned communities / subdivisions where homes are sold and built.

| Column | Type | Null | Keys | Description |
|---|---|---|---|---|
| CommunityID | int | N | PK |  |
| CommunityCode | varchar(10) | N |  |  |
| CommunityName | nvarchar(80) | N |  |  |
| DivisionID | smallint | N | FK->src.Division |  |
| City | nvarchar(50) | N |  |  |
| StateCode | char(2) | N |  |  |
| ZipCode | char(5) | N |  |  |
| CommunityType | varchar(20) | N |  | Product segment: Single-Family, Townhome, Active Adult (55+), Luxury Estates. |
| OpenDate | date | N |  |  |
| CloseOutDate | date | Y |  |  |
| TotalLots | smallint | N |  |  |
| HOAMonthlyFee | decimal(8,2) | N |  | Current homeowners association fee per month (USD). |
| CommunityStatus | varchar(15) | N |  | Coming Soon, Active (selling), Closeout (all lots sold, homes still closing), Sold Out. |
| CreatedDate | datetime2 | N |  | Timestamp the row was created in the source application. |
| ModifiedDate | datetime2 | N |  | Timestamp of the last change. Watermark column for incremental extraction (maintained by trigger). |

### src.CommunityHomeModel

Bridge table (many-to-many): floor plans offered in each community.

| Column | Type | Null | Keys | Description |
|---|---|---|---|---|
| CommunityID | int | N | PK FK->src.Community |  |
| HomeModelID | smallint | N | PK FK->src.HomeModel |  |
| AddedDate | date | N |  |  |
| IsActive | bit | N |  |  |
| CreatedDate | datetime2 | N |  | Timestamp the row was created in the source application. |
| ModifiedDate | datetime2 | N |  | Timestamp of the last change. Watermark column for incremental extraction (maintained by trigger). |

### src.ConstructionCost

Job-cost ledger: budget vs. actual cost per home per cost category.

| Column | Type | Null | Keys | Description |
|---|---|---|---|---|
| ConstructionCostID | int | N | PK |  |
| HomeID | int | N | FK->src.Home |  |
| CostCategoryID | tinyint | N | FK->src.CostCategory |  |
| BudgetAmount | decimal(12,2) | N |  |  |
| ActualAmount | decimal(12,2) | Y |  |  |
| CostStatus | varchar(12) | N |  | Budgeted (no costs posted), In Progress (partially posted), Final (work complete). |
| LastPostedDate | date | Y |  |  |
| CreatedDate | datetime2 | N |  | Timestamp the row was created in the source application. |
| ModifiedDate | datetime2 | N |  | Timestamp of the last change. Watermark column for incremental extraction (maintained by trigger). |

### src.ConstructionMilestone

Planned vs. actual date for each construction milestone of each home.

| Column | Type | Null | Keys | Description |
|---|---|---|---|---|
| MilestoneID | int | N | PK |  |
| HomeID | int | N | FK->src.Home |  |
| MilestoneTypeID | tinyint | N | FK->src.MilestoneType |  |
| PlannedDate | date | N |  |  |
| ActualDate | date | Y |  |  |
| DelayDays | int | Y | computed | Computed: ActualDate - PlannedDate in days (negative = ahead of schedule). |
| DelayReason | varchar(25) | Y |  |  |
| CreatedDate | datetime2 | N |  | Timestamp the row was created in the source application. |
| ModifiedDate | datetime2 | N |  | Timestamp of the last change. Watermark column for incremental extraction (maintained by trigger). |

### src.CostCategory

Job-cost categories (cost codes) used for budgets, purchase orders and actual costs.

| Column | Type | Null | Keys | Description |
|---|---|---|---|---|
| CostCategoryID | tinyint | N | PK |  |
| CostCode | char(4) | N |  |  |
| CategoryName | nvarchar(40) | N |  |  |
| IsVendorPerformed | bit | N |  |  |
| SortOrder | tinyint | N |  |  |
| CreatedDate | datetime2 | N |  | Timestamp the row was created in the source application. |
| ModifiedDate | datetime2 | N |  | Timestamp of the last change. Watermark column for incremental extraction (maintained by trigger). |

### src.Customer

Home buyers (CRM). Address is the current mailing address; it is updated to the new home address at closing.

| Column | Type | Null | Keys | Description |
|---|---|---|---|---|
| CustomerID | int | N | PK |  |
| CustomerNumber | varchar(10) | N |  |  |
| FirstName | nvarchar(50) | N |  |  |
| LastName | nvarchar(50) | N |  |  |
| Email | varchar(120) | Y |  |  |
| Phone | varchar(20) | Y |  |  |
| AddressLine1 | nvarchar(100) | N |  |  |
| City | nvarchar(50) | N |  |  |
| StateCode | char(2) | N |  |  |
| ZipCode | char(5) | N |  |  |
| BuyerType | varchar(20) | N |  | Buyer segment: First-Time Buyer, Move-Up Buyer, Empty Nester, Investor, Relocation. |
| LeadSource | varchar(20) | N |  |  |
| BirthYear | smallint | Y |  |  |
| CreatedDate | datetime2 | N |  | Timestamp the row was created in the source application. |
| ModifiedDate | datetime2 | N |  | Timestamp of the last change. Watermark column for incremental extraction (maintained by trigger). |

### src.CustomerPayment

Customer deposits, option deposits, change-order payments, closing funds and refunds.

| Column | Type | Null | Keys | Description |
|---|---|---|---|---|
| PaymentID | int | N | PK |  |
| PaymentReference | varchar(16) | N |  |  |
| SalesID | int | N | FK->src.SalesTransaction |  |
| PaymentTypeID | tinyint | N | FK->src.PaymentType |  |
| DueDate | date | N |  |  |
| PaymentDate | date | Y |  |  |
| Amount | decimal(12,2) | N |  |  |
| PaymentMethod | varchar(15) | Y |  |  |
| PaymentStatus | varchar(10) | N |  | Completed, Scheduled (due in the future), Overdue (past due, unpaid), Returned (failed payment). |
| CreatedDate | datetime2 | N |  | Timestamp the row was created in the source application. |
| ModifiedDate | datetime2 | N |  | Timestamp of the last change. Watermark column for incremental extraction (maintained by trigger). |

### src.DesignOption

Catalog of design options/upgrades with standard price and cost.

| Column | Type | Null | Keys | Description |
|---|---|---|---|---|
| OptionID | smallint | N | PK |  |
| OptionCode | varchar(10) | N |  |  |
| OptionName | nvarchar(80) | N |  |  |
| OptionCategoryID | tinyint | N | FK->src.DesignOptionCategory |  |
| UnitOfMeasure | varchar(10) | N |  |  |
| StandardPrice | decimal(10,2) | N |  |  |
| StandardCost | decimal(10,2) | N |  |  |
| IsStructural | bit | N |  |  |
| IsActive | bit | N |  |  |
| CreatedDate | datetime2 | N |  | Timestamp the row was created in the source application. |
| ModifiedDate | datetime2 | N |  | Timestamp of the last change. Watermark column for incremental extraction (maintained by trigger). |

### src.DesignOptionCategory

Design studio option categories (flooring, cabinetry, structural, etc.).

| Column | Type | Null | Keys | Description |
|---|---|---|---|---|
| OptionCategoryID | tinyint | N | PK |  |
| CategoryCode | char(3) | N |  |  |
| CategoryName | nvarchar(40) | N |  |  |
| CreatedDate | datetime2 | N |  | Timestamp the row was created in the source application. |
| ModifiedDate | datetime2 | N |  | Timestamp of the last change. Watermark column for incremental extraction (maintained by trigger). |

### src.DesignSelection

Options selected for a home: by the buyer (linked to a contract) or by the builder for spec/model homes.

| Column | Type | Null | Keys | Description |
|---|---|---|---|---|
| SelectionID | int | N | PK |  |
| HomeID | int | N | FK->src.Home |  |
| SalesID | int | Y | FK->src.SalesTransaction |  |
| OptionID | smallint | N | FK->src.DesignOption |  |
| SelectionDate | date | N |  |  |
| Quantity | smallint | N |  |  |
| UnitPrice | decimal(10,2) | N |  |  |
| UnitCost | decimal(10,2) | N |  |  |
| ExtendedPrice | decimal(12,2) | Y | computed |  |
| ExtendedCost | decimal(12,2) | Y | computed |  |
| SelectedBy | varchar(7) | N |  |  |
| IsChangeOrder | bit | N |  | 1 = selection added after the initial design appointment (change order). |
| CreatedDate | datetime2 | N |  | Timestamp the row was created in the source application. |
| ModifiedDate | datetime2 | N |  | Timestamp of the last change. Watermark column for incremental extraction (maintained by trigger). |

### src.Division

The 20 homebuilding divisions (metro markets). Each division runs its own land, sales and construction operations.

| Column | Type | Null | Keys | Description |
|---|---|---|---|---|
| DivisionID | smallint | N | PK |  |
| DivisionCode | char(3) | N |  | Three-letter market code (airport-style), e.g. AUS = Austin. |
| DivisionName | nvarchar(60) | N |  |  |
| RegionID | tinyint | N | FK->src.Region |  |
| MarketCity | nvarchar(50) | N |  |  |
| StateCode | char(2) | N |  |  |
| TimeZone | varchar(30) | N |  |  |
| EstablishedDate | date | N |  |  |
| IsActive | bit | N |  |  |
| CreatedDate | datetime2 | N |  | Timestamp the row was created in the source application. |
| ModifiedDate | datetime2 | N |  | Timestamp of the last change. Watermark column for incremental extraction (maintained by trigger). |

### src.Employee

Employees across corporate and divisions with a self-referencing manager hierarchy.

| Column | Type | Null | Keys | Description |
|---|---|---|---|---|
| EmployeeID | int | N | PK |  |
| EmployeeNumber | varchar(10) | N |  |  |
| FirstName | nvarchar(50) | N |  |  |
| LastName | nvarchar(50) | N |  |  |
| Email | varchar(120) | N |  |  |
| Phone | varchar(20) | Y |  |  |
| JobTitle | nvarchar(60) | N |  |  |
| Department | varchar(30) | N |  |  |
| DivisionID | smallint | Y | FK->src.Division |  |
| ManagerEmployeeID | int | Y | FK->src.Employee | Self-referencing FK to the employee's manager (supports recursive org-chart queries). |
| HireDate | date | N |  |  |
| TerminationDate | date | Y |  |  |
| EmploymentStatus | varchar(12) | N |  |  |
| CreatedDate | datetime2 | N |  | Timestamp the row was created in the source application. |
| ModifiedDate | datetime2 | N |  | Timestamp of the last change. Watermark column for incremental extraction (maintained by trigger). |

### src.Home

Every lot/home in the system. A home is built from one floor plan on one lot in one community.

| Column | Type | Null | Keys | Description |
|---|---|---|---|---|
| HomeID | int | N | PK |  |
| HomeCode | varchar(16) | N |  | Business key: <DivisionCode>-<CommunitySeq>-L<LotNumber>. |
| CommunityID | int | N | FK->src.CommunityHomeModel |  |
| HomeModelID | smallint | N | FK->src.CommunityHomeModel |  |
| LotNumber | smallint | N |  |  |
| StreetAddress | nvarchar(100) | N |  |  |
| LotSizeSqFt | int | N |  |  |
| LotPremium | decimal(10,2) | N |  |  |
| Elevation | char(1) | N |  |  |
| IsSpecHome | bit | N |  | 1 = started by the builder without a buyer (speculative / quick move-in inventory). |
| IsModelHome | bit | N |  | 1 = model home used for marketing; sold at community closeout. |
| ReleaseDate | date | N |  |  |
| ConstructionStartDate | date | Y |  |  |
| PlannedCompletionDate | date | Y |  |  |
| ActualCompletionDate | date | Y |  |  |
| ConstructionStatus | varchar(20) | N |  |  |
| ListPrice | decimal(12,2) | Y |  | Current asking price for unsold inventory; NULL when the home is under contract or closed. |
| CreatedDate | datetime2 | N |  | Timestamp the row was created in the source application. |
| ModifiedDate | datetime2 | N |  | Timestamp of the last change. Watermark column for incremental extraction (maintained by trigger). |

### src.HomeInventory

Inventory register: status history of each home as builder inventory (Available Lot, Spec, Model, Under Contract, Closed).

| Column | Type | Null | Keys | Description |
|---|---|---|---|---|
| InventoryID | int | N | PK |  |
| HomeID | int | N | FK->src.Home |  |
| InventoryStatus | varchar(30) | N |  |  |
| StatusStartDate | date | N |  |  |
| StatusEndDate | date | Y |  | Date the next status began (exclusive end). NULL = current status. |
| ListPrice | decimal(12,2) | Y |  |  |
| CreatedDate | datetime2 | N |  | Timestamp the row was created in the source application. |
| ModifiedDate | datetime2 | N |  | Timestamp of the last change. Watermark column for incremental extraction (maintained by trigger). |

### src.HomeModel

Library of floor plans (home models) offered across the company.

| Column | Type | Null | Keys | Description |
|---|---|---|---|---|
| HomeModelID | smallint | N | PK |  |
| ModelCode | varchar(10) | N |  |  |
| ModelName | nvarchar(50) | N |  |  |
| Series | varchar(20) | N |  | Product series: Townhome, Classic, Signature, Estate, Villa (55+). |
| SquareFeet | smallint | N |  |  |
| Bedrooms | tinyint | N |  |  |
| Bathrooms | decimal(3,1) | N |  |  |
| Stories | tinyint | N |  |  |
| GarageSpaces | tinyint | N |  |  |
| IntroducedDate | date | N |  |  |
| RetiredDate | date | Y |  |  |
| IsActive | bit | N |  |  |
| CreatedDate | datetime2 | N |  | Timestamp the row was created in the source application. |
| ModifiedDate | datetime2 | N |  | Timestamp of the last change. Watermark column for incremental extraction (maintained by trigger). |

### src.HomePriceHistory

Base-price history per community and floor plan. A new row is written whenever a price changes (effective-dated).

| Column | Type | Null | Keys | Description |
|---|---|---|---|---|
| PriceHistoryID | int | N | PK |  |
| CommunityID | int | N | FK->src.CommunityHomeModel |  |
| HomeModelID | smallint | N | FK->src.CommunityHomeModel |  |
| EffectiveDate | date | N |  | Date the base price takes effect. The price is valid until the next EffectiveDate for the same community/plan. |
| BasePrice | decimal(12,2) | N |  |  |
| ChangeReason | varchar(30) | N |  |  |
| ApprovedByEmployeeID | int | N | FK->src.Employee |  |
| CreatedDate | datetime2 | N |  | Timestamp the row was created in the source application. |
| ModifiedDate | datetime2 | N |  | Timestamp of the last change. Watermark column for incremental extraction (maintained by trigger). |

### src.MilestoneType

Standard construction schedule milestones and their planned day offsets.

| Column | Type | Null | Keys | Description |
|---|---|---|---|---|
| MilestoneTypeID | tinyint | N | PK |  |
| MilestoneCode | varchar(10) | N |  |  |
| MilestoneName | nvarchar(50) | N |  |  |
| SequenceNumber | tinyint | N |  |  |
| StandardDayOffset | smallint | N |  |  |
| ConstructionPhase | varchar(20) | N |  |  |
| RelatedCostCategoryID | tinyint | Y | FK->src.CostCategory |  |
| CreatedDate | datetime2 | N |  | Timestamp the row was created in the source application. |
| ModifiedDate | datetime2 | N |  | Timestamp of the last change. Watermark column for incremental extraction (maintained by trigger). |

### src.PaymentType

Lookup of customer payment types with cash-flow direction (+1 inflow, -1 refund).

| Column | Type | Null | Keys | Description |
|---|---|---|---|---|
| PaymentTypeID | tinyint | N | PK |  |
| PaymentTypeCode | varchar(5) | N |  |  |
| PaymentTypeName | nvarchar(40) | N |  |  |
| CashFlowDirection | smallint | N |  |  |
| CreatedDate | datetime2 | N |  | Timestamp the row was created in the source application. |
| ModifiedDate | datetime2 | N |  | Timestamp of the last change. Watermark column for incremental extraction (maintained by trigger). |

### src.PurchaseOrder

Purchase orders issued to vendors per home and cost category. Variance POs (VPOs) capture cost overruns.

| Column | Type | Null | Keys | Description |
|---|---|---|---|---|
| POID | int | N | PK |  |
| PONumber | varchar(12) | N |  |  |
| HomeID | int | N | FK->src.Home |  |
| VendorID | int | N | FK->src.Vendor |  |
| CostCategoryID | tinyint | N | FK->src.CostCategory |  |
| POType | varchar(8) | N |  | Original = planned commitment at start; Variance = additional PO for an overrun (VPO). |
| VarianceReason | varchar(30) | Y |  |  |
| IssueDate | date | N |  |  |
| ScheduledStartDate | date | N |  |  |
| ScheduledCompletionDate | date | N |  |  |
| ActualCompletionDate | date | Y |  |  |
| POAmount | decimal(12,2) | N |  |  |
| POStatus | varchar(10) | N |  |  |
| CreatedDate | datetime2 | N |  | Timestamp the row was created in the source application. |
| ModifiedDate | datetime2 | N |  | Timestamp of the last change. Watermark column for incremental extraction (maintained by trigger). |

### src.Region

Operating regions that group divisions (Texas, Southeast, Florida, Mountain West, Midwest & Plains).

| Column | Type | Null | Keys | Description |
|---|---|---|---|---|
| RegionID | tinyint | N | PK |  |
| RegionCode | char(3) | N |  |  |
| RegionName | nvarchar(50) | N |  |  |
| CreatedDate | datetime2 | N |  | Timestamp the row was created in the source application. |
| ModifiedDate | datetime2 | N |  | Timestamp of the last change. Watermark column for incremental extraction (maintained by trigger). |

### src.SalesCancellation

Contract cancellations with reason and deposit refund/forfeiture.

| Column | Type | Null | Keys | Description |
|---|---|---|---|---|
| CancellationID | int | N | PK |  |
| SalesID | int | N | FK->src.SalesTransaction |  |
| CancellationDate | date | N |  |  |
| CancellationReasonID | tinyint | N | FK->src.CancellationReason |  |
| DepositRefundAmount | decimal(10,2) | N |  |  |
| DepositForfeitedAmount | decimal(10,2) | N |  |  |
| Notes | nvarchar(200) | Y |  |  |
| CreatedDate | datetime2 | N |  | Timestamp the row was created in the source application. |
| ModifiedDate | datetime2 | N |  | Timestamp of the last change. Watermark column for incremental extraction (maintained by trigger). |

### src.SalesRepresentative

Subtype of Employee holding sales-specific attributes (commission, quota, license, primary community).

| Column | Type | Null | Keys | Description |
|---|---|---|---|---|
| EmployeeID | int | N | PK FK->src.Employee |  |
| PrimaryCommunityID | int | Y | FK->src.Community |  |
| CommissionRate | decimal(5,4) | N |  |  |
| AnnualUnitQuota | smallint | N |  |  |
| LicenseNumber | varchar(20) | N |  |  |
| CreatedDate | datetime2 | N |  | Timestamp the row was created in the source application. |
| ModifiedDate | datetime2 | N |  | Timestamp of the last change. Watermark column for incremental extraction (maintained by trigger). |

### src.SalesTransaction

Purchase contracts. One row per contract; a home can have cancelled contracts followed by a new contract.

| Column | Type | Null | Keys | Description |
|---|---|---|---|---|
| SalesID | int | N | PK |  |
| ContractNumber | varchar(20) | N |  |  |
| HomeID | int | N | FK->src.Home |  |
| CustomerID | int | N | FK->src.Customer |  |
| SalesRepEmployeeID | int | N | FK->src.SalesRepresentative |  |
| ContractDate | date | N |  |  |
| SaleType | varchar(10) | N |  | Presale (sold before construction), Spec (builder-started home), Model (model home sale). |
| BasePrice | decimal(12,2) | N |  |  |
| LotPremium | decimal(10,2) | N |  |  |
| OptionsAmount | decimal(12,2) | N |  |  |
| IncentiveAmount | decimal(12,2) | N |  | Discounts/incentives given to the buyer (price reductions, closing-cost or rate buy-down credits). |
| NetSalesPrice | decimal(15,2) | Y | computed | Computed: BasePrice + LotPremium + OptionsAmount - IncentiveAmount. Recognized as revenue at closing. |
| FinancingType | varchar(15) | N |  |  |
| RealtorInvolved | bit | N |  |  |
| EarnestMoneyAmount | decimal(10,2) | N |  |  |
| ScheduledClosingDate | date | N |  |  |
| ActualClosingDate | date | Y |  |  |
| SaleStatus | varchar(10) | N |  | Pending (in backlog), Closed (revenue recognized), Cancelled. |
| CreatedDate | datetime2 | N |  | Timestamp the row was created in the source application. |
| ModifiedDate | datetime2 | N |  | Timestamp of the last change. Watermark column for incremental extraction (maintained by trigger). |

### src.Vendor

Trade partners and suppliers. DivisionID NULL = national supplier.

| Column | Type | Null | Keys | Description |
|---|---|---|---|---|
| VendorID | int | N | PK |  |
| VendorNumber | varchar(8) | N |  |  |
| VendorName | nvarchar(100) | N |  |  |
| PrimaryCostCategoryID | tinyint | N | FK->src.CostCategory |  |
| DivisionID | smallint | Y | FK->src.Division |  |
| ContactName | nvarchar(80) | Y |  |  |
| Phone | varchar(20) | Y |  |  |
| Email | varchar(120) | Y |  |  |
| City | nvarchar(50) | Y |  |  |
| StateCode | char(2) | Y |  |  |
| PaymentTerms | varchar(10) | N |  |  |
| InsuranceExpirationDate | date | Y |  |  |
| OnboardedDate | date | N |  |  |
| IsActive | bit | N |  |  |
| CreatedDate | datetime2 | N |  | Timestamp the row was created in the source application. |
| ModifiedDate | datetime2 | N |  | Timestamp of the last change. Watermark column for incremental extraction (maintained by trigger). |

## Warehouse (dw)

Surrogate keys are `IDENTITY` integers; `-1` is the unknown/not-applicable member in every dimension. Audit columns `DW_InsertedBatchID`, `DW_UpdatedBatchID`, `DW_InsertedAt`, `DW_UpdatedAt` are omitted below.

### dw.DimCancellationReason

Cancellation reasons; -1 = not cancelled.

| Column | Type | Null | Keys | Notes |
|---|---|---|---|---|
| CancellationReasonKey | int | N | PK |  |
| CancellationReasonID | tinyint | N |  |  |
| ReasonCode | varchar(10) | N |  |  |
| ReasonName | nvarchar(60) | N |  |  |
| ReasonCategory | varchar(20) | N |  |  |
| RowHash | varbinary | Y |  |  |

### dw.DimCommunity

Communities (SCD Type 2 on lot count, HOA fee, status).

| Column | Type | Null | Keys | Notes |
|---|---|---|---|---|
| CommunityKey | int | N | PK |  |
| CommunityID | int | N |  |  |
| CommunityCode | varchar(10) | N |  |  |
| CommunityName | nvarchar(80) | N |  |  |
| DivisionID | smallint | N |  |  |
| DivisionName | nvarchar(60) | N |  |  |
| RegionName | nvarchar(50) | N |  |  |
| City | nvarchar(50) | Y |  |  |
| StateCode | char(2) | Y |  |  |
| ZipCode | char(5) | Y |  |  |
| CommunityType | varchar(20) | N |  |  |
| OpenDate | date | Y |  |  |
| CloseOutDate | date | Y |  |  |
| TotalLots | smallint | Y |  | Type 2 |
| HOAMonthlyFee | decimal(8,2) | Y |  | Type 2 |
| CommunityStatus | varchar(15) | N |  | Type 2 |
| EffectiveFrom | datetime2 | N |  |  |
| EffectiveTo | datetime2 | N |  |  |
| IsCurrent | bit | N |  |  |
| HashType1 | varbinary | Y |  |  |
| HashType2 | varbinary | Y |  |  |

### dw.DimCostCategory

Job-cost categories.

| Column | Type | Null | Keys | Notes |
|---|---|---|---|---|
| CostCategoryKey | int | N | PK |  |
| CostCategoryID | tinyint | N |  |  |
| CostCode | char(4) | N |  |  |
| CategoryName | nvarchar(40) | N |  |  |
| IsVendorPerformed | bit | N |  |  |
| SortOrder | tinyint | N |  |  |
| RowHash | varbinary | Y |  |  |

### dw.DimCustomer

Buyers (SCD Type 2 on address and buyer type; Type 1 on name/contact).

| Column | Type | Null | Keys | Notes |
|---|---|---|---|---|
| CustomerKey | int | N | PK |  |
| CustomerID | int | N |  |  |
| CustomerNumber | varchar(10) | N |  |  |
| FirstName | nvarchar(50) | Y |  |  |
| LastName | nvarchar(50) | Y |  |  |
| FullName | nvarchar(101) | N |  |  |
| Email | varchar(120) | Y |  |  |
| Phone | varchar(20) | Y |  |  |
| LeadSource | varchar(20) | Y |  |  |
| BirthYear | smallint | Y |  |  |
| AgeBand | varchar(10) | N |  |  |
| CustomerSince | date | Y |  |  |
| AddressLine1 | nvarchar(100) | Y |  | Type 2 |
| City | nvarchar(50) | Y |  | Type 2 |
| StateCode | char(2) | Y |  | Type 2 |
| ZipCode | char(5) | Y |  | Type 2 |
| BuyerType | varchar(20) | N |  | Type 2 |
| EffectiveFrom | datetime2 | N |  |  |
| EffectiveTo | datetime2 | N |  |  |
| IsCurrent | bit | N |  |  |
| HashType1 | varbinary | Y |  |  |
| HashType2 | varbinary | Y |  |  |

### dw.DimDate

Calendar 2018-2028 plus a -1 unknown row. US holidays, ISO week, selling season. Grain: one row per day.

| Column | Type | Null | Keys | Notes |
|---|---|---|---|---|
| DateKey | int | N | PK | yyyymmdd |
| FullDate | date | Y |  |  |
| DayOfMonth | tinyint | Y |  |  |
| DayName | varchar(10) | Y |  |  |
| DayOfWeekNumber | tinyint | Y |  | 1 = Monday ... 7 = Sunday (independent of @@DATEFIRST) |
| IsWeekend | bit | Y |  |  |
| ISOWeek | tinyint | Y |  |  |
| MonthNumber | tinyint | Y |  |  |
| MonthName | varchar(10) | Y |  |  |
| MonthShortName | char(3) | Y |  |  |
| QuarterNumber | tinyint | Y |  |  |
| QuarterName | char(2) | Y |  |  |
| YearNumber | smallint | Y |  |  |
| YearMonth | char(7) | Y |  | 2024-03 |
| YearMonthKey | int | Y |  | 202403 |
| YearQuarter | char(7) | Y |  | 2024-Q1 |
| MonthStartDate | date | Y |  |  |
| MonthEndDate | date | Y |  |  |
| IsMonthEnd | bit | Y |  |  |
| SellingSeason | varchar(10) | Y |  | Spring = Mar-May (peak), Summer, Fall, Winter |
| IsUSHoliday | bit | Y |  |  |
| HolidayName | varchar(40) | Y |  |  |
| FiscalYear | smallint | Y |  | fiscal year = calendar year for this company |
| FiscalQuarter | tinyint | Y |  |  |

### dw.DimDesignOption

Design-studio options.

| Column | Type | Null | Keys | Notes |
|---|---|---|---|---|
| OptionKey | int | N | PK |  |
| OptionID | smallint | N |  |  |
| OptionCode | varchar(10) | N |  |  |
| OptionName | nvarchar(80) | N |  |  |
| OptionCategory | nvarchar(40) | N |  |  |
| UnitOfMeasure | varchar(10) | N |  |  |
| StandardPrice | decimal(10,2) | Y |  |  |
| StandardCost | decimal(10,2) | Y |  |  |
| IsStructural | bit | N |  |  |
| IsActive | bit | N |  |  |
| RowHash | varbinary | Y |  |  |

### dw.DimDivision

Operating divisions with their region (SCD Type 1).

| Column | Type | Null | Keys | Notes |
|---|---|---|---|---|
| DivisionKey | int | N | PK |  |
| DivisionID | smallint | N |  |  |
| DivisionCode | char(3) | N |  |  |
| DivisionName | nvarchar(60) | N |  |  |
| RegionCode | char(3) | N |  |  |
| RegionName | nvarchar(50) | N |  |  |
| MarketCity | nvarchar(50) | N |  |  |
| StateCode | char(2) | N |  |  |
| TimeZone | varchar(30) | N |  |  |
| EstablishedDate | date | Y |  |  |
| IsActive | bit | N |  |  |
| RowHash | varbinary | Y |  |  |

### dw.DimEmployee

Employees incl. sales reps (SCD Type 2 on title, department, division, manager, status, primary community).

| Column | Type | Null | Keys | Notes |
|---|---|---|---|---|
| EmployeeKey | int | N | PK |  |
| EmployeeID | int | N |  |  |
| EmployeeNumber | varchar(10) | N |  |  |
| FirstName | nvarchar(50) | Y |  |  |
| LastName | nvarchar(50) | Y |  |  |
| FullName | nvarchar(101) | N |  |  |
| Email | varchar(120) | Y |  |  |
| HireDate | date | Y |  |  |
| TerminationDate | date | Y |  |  |
| IsSalesRep | bit | N |  |  |
| CommissionRate | decimal(5,4) | Y |  |  |
| AnnualUnitQuota | smallint | Y |  |  |
| PrimaryCommunityName | nvarchar(80) | Y |  | Type 2 |
| JobTitle | nvarchar(60) | N |  | Type 2 |
| Department | varchar(30) | N |  | Type 2 |
| DivisionID | smallint | Y |  | Type 2 |
| DivisionName | nvarchar(60) | N |  | Type 2 ('Corporate' when no division) |
| ManagerEmployeeID | int | Y |  | Type 2 |
| ManagerName | nvarchar(101) | Y |  | Type 2 |
| EmploymentStatus | varchar(12) | N |  | Type 2 |
| EffectiveFrom | datetime2 | N |  |  |
| EffectiveTo | datetime2 | N |  |  |
| IsCurrent | bit | N |  |  |
| HashType1 | varbinary | Y |  |  |
| HashType2 | varbinary | Y |  |  |

### dw.DimHome

Lots/homes (SCD Type 1; status history is in FactInventorySnapshot).

| Column | Type | Null | Keys | Notes |
|---|---|---|---|---|
| HomeKey | int | N | PK |  |
| HomeID | int | N |  |  |
| HomeCode | varchar(16) | N |  |  |
| CommunityID | int | N |  |  |
| CommunityName | nvarchar(80) | N |  |  |
| HomeModelID | smallint | N |  |  |
| ModelName | nvarchar(50) | N |  |  |
| LotNumber | smallint | Y |  |  |
| StreetAddress | nvarchar(100) | Y |  |  |
| LotSizeSqFt | int | Y |  |  |
| LotPremium | decimal(10,2) | Y |  |  |
| Elevation | char(1) | Y |  |  |
| HomeType | varchar(10) | N |  | Presale, Spec, Model (how the builder started it) |
| IsSpecHome | bit | N |  |  |
| IsModelHome | bit | N |  |  |
| ReleaseDate | date | Y |  |  |
| ConstructionStartDate | date | Y |  |  |
| PlannedCompletionDate | date | Y |  |  |
| ActualCompletionDate | date | Y |  |  |
| ConstructionStatus | varchar(20) | N |  |  |
| CurrentListPrice | decimal(12,2) | Y |  |  |
| RowHash | varbinary | Y |  |  |

### dw.DimHomeModel

Floor plans with size band (SCD Type 1).

| Column | Type | Null | Keys | Notes |
|---|---|---|---|---|
| HomeModelKey | int | N | PK |  |
| HomeModelID | smallint | N |  |  |
| ModelCode | varchar(10) | N |  |  |
| ModelName | nvarchar(50) | N |  |  |
| Series | varchar(20) | N |  |  |
| SquareFeet | smallint | Y |  |  |
| SizeBand | varchar(20) | N |  |  |
| Bedrooms | tinyint | Y |  |  |
| Bathrooms | decimal(3,1) | Y |  |  |
| Stories | tinyint | Y |  |  |
| GarageSpaces | tinyint | Y |  |  |
| IntroducedDate | date | Y |  |  |
| RetiredDate | date | Y |  |  |
| IsActive | bit | N |  |  |
| RowHash | varbinary | Y |  |  |

### dw.DimInventoryStatus

Inventory status values and groups.

| Column | Type | Null | Keys | Notes |
|---|---|---|---|---|
| InventoryStatusKey | int | N | PK |  |
| InventoryStatus | varchar(30) | N |  |  |
| StatusGroup | varchar(20) | N |  | Unsold / Backlog / Model |
| IsUnsold | bit | N |  |  |
| SortOrder | tinyint | N |  |  |

### dw.DimMilestoneType

Construction milestones in sequence.

| Column | Type | Null | Keys | Notes |
|---|---|---|---|---|
| MilestoneTypeKey | int | N | PK |  |
| MilestoneTypeID | tinyint | N |  |  |
| MilestoneCode | varchar(10) | N |  |  |
| MilestoneName | nvarchar(50) | N |  |  |
| SequenceNumber | tinyint | N |  |  |
| StandardDayOffset | smallint | Y |  |  |
| ConstructionPhase | varchar(20) | N |  |  |
| RowHash | varbinary | Y |  |  |

### dw.DimPaymentType

Customer payment types.

| Column | Type | Null | Keys | Notes |
|---|---|---|---|---|
| PaymentTypeKey | int | N | PK |  |
| PaymentTypeID | tinyint | N |  |  |
| PaymentTypeCode | varchar(5) | N |  |  |
| PaymentTypeName | nvarchar(40) | N |  |  |
| CashFlowDirection | smallint | N |  |  |
| RowHash | varbinary | Y |  |  |

### dw.DimSaleProfile

Junk dimension: sale type x financing type x realtor involvement.

| Column | Type | Null | Keys | Notes |
|---|---|---|---|---|
| SaleProfileKey | int | N | PK |  |
| SaleType | varchar(10) | N |  |  |
| FinancingType | varchar(15) | N |  |  |
| RealtorInvolved | bit | N |  |  |
| SalesChannel | varchar(20) | N |  | 'Realtor co-broke' or 'Direct' |
| FinancingGroup | varchar(20) | N |  | Cash / Government (FHA, VA, USDA) / Conventional (incl. Jumbo) |

### dw.DimVendor

Trade partners (SCD Type 1).

| Column | Type | Null | Keys | Notes |
|---|---|---|---|---|
| VendorKey | int | N | PK |  |
| VendorID | int | N |  |  |
| VendorNumber | varchar(8) | N |  |  |
| VendorName | nvarchar(100) | N |  |  |
| Trade | nvarchar(40) | N |  |  |
| DivisionName | nvarchar(60) | N |  | 'National' for national suppliers |
| City | nvarchar(50) | Y |  |  |
| StateCode | char(2) | Y |  |  |
| PaymentTerms | varchar(10) | N |  |  |
| InsuranceExpirationDate | date | Y |  |  |
| OnboardedDate | date | Y |  |  |
| IsActive | bit | N |  |  |
| RowHash | varbinary | Y |  |  |

### dw.FactConstructionCost

Grain: one row per home x cost category (budget, committed, actual).

| Column | Type | Null | Keys | Notes |
|---|---|---|---|---|
| ConstructionCostID | int | N | PK |  |
| HomeKey | int | N | FK->dw.DimHome |  |
| CommunityKey | int | N | FK->dw.DimCommunity |  |
| DivisionKey | int | N | FK->dw.DimDivision |  |
| HomeModelKey | int | N | FK->dw.DimHomeModel |  |
| CostCategoryKey | int | N | FK->dw.DimCostCategory |  |
| StartDateKey | int | N | FK->dw.DimDate |  |
| LastPostedDateKey | int | N | FK->dw.DimDate |  |
| CostStatus | varchar(12) | N |  |  |
| BudgetAmount | decimal(12,2) | N |  |  |
| CommittedAmount | decimal(12,2) | N |  | original + variance purchase orders |
| ActualAmount | decimal(12,2) | Y |  |  |
| VarianceAmount | decimal(12,2) | Y |  | actual - budget, final costs only |
| IsOverBudget | bit | Y |  |  |

### dw.FactConstructionMilestone

Accumulating snapshot. Grain: one row per home x milestone.

| Column | Type | Null | Keys | Notes |
|---|---|---|---|---|
| MilestoneID | int | N | PK |  |
| HomeKey | int | N | FK->dw.DimHome |  |
| MilestoneTypeKey | int | N | FK->dw.DimMilestoneType |  |
| CommunityKey | int | N | FK->dw.DimCommunity |  |
| DivisionKey | int | N | FK->dw.DimDivision |  |
| HomeModelKey | int | N | FK->dw.DimHomeModel |  |
| VendorKey | int | N | FK->dw.DimVendor |  |
| PlannedDateKey | int | N | FK->dw.DimDate |  |
| ActualDateKey | int | N | FK->dw.DimDate |  |
| DelayDays | int | Y |  | cumulative slip vs. plan (negative = ahead) |
| DelayReason | varchar(25) | Y |  | cause of a NEW delay at this milestone |
| IsCompleted | bit | N |  |  |
| IsLate | bit | Y |  |  |

### dw.FactDesignSelection

Transaction. Grain: one row per option selected.

| Column | Type | Null | Keys | Notes |
|---|---|---|---|---|
| SelectionID | int | N | PK |  |
| HomeKey | int | N | FK->dw.DimHome |  |
| OptionKey | int | N | FK->dw.DimDesignOption |  |
| CommunityKey | int | N | FK->dw.DimCommunity |  |
| DivisionKey | int | N | FK->dw.DimDivision |  |
| HomeModelKey | int | N | FK->dw.DimHomeModel |  |
| CustomerKey | int | N | FK->dw.DimCustomer |  |
| SelectionDateKey | int | N | FK->dw.DimDate |  |
| ContractNumber | varchar(20) | Y |  | NULL for builder selections on spec/model homes |
| SelectedBy | varchar(7) | N |  |  |
| IsChangeOrder | bit | N |  |  |
| Quantity | smallint | N |  |  |
| UnitPrice | decimal(10,2) | N |  |  |
| ExtendedPrice | decimal(12,2) | N |  |  |
| ExtendedCost | decimal(12,2) | N |  |  |
| OptionMargin | decimal(12,2) | N |  |  |

### dw.FactInventorySnapshot

Periodic snapshot. Grain: one row per home per month-end while the home is not closed.

| Column | Type | Null | Keys | Notes |
|---|---|---|---|---|
| SnapshotDateKey | int | N | PK FK->dw.DimDate |  |
| HomeKey | int | N | PK FK->dw.DimHome |  |
| CommunityKey | int | N | FK->dw.DimCommunity |  |
| DivisionKey | int | N | FK->dw.DimDivision |  |
| HomeModelKey | int | N | FK->dw.DimHomeModel |  |
| InventoryStatusKey | int | N | FK->dw.DimInventoryStatus |  |
| ListPrice | decimal(12,2) | Y |  |  |
| DaysInStatus | int | N |  |  |
| DaysSinceCompletion | int | Y |  | only for completed homes |
| IsUnsold | bit | N |  |  |
| IsCompletedUnsold | bit | N |  | finished spec homes without a buyer (aging risk) |
| HomeCount | tinyint | N |  |  |

### dw.FactPayment

Transaction. Grain: one row per customer payment (refunds negative in SignedAmount).

| Column | Type | Null | Keys | Notes |
|---|---|---|---|---|
| PaymentID | int | N | PK |  |
| PaymentReference | varchar(16) | N |  |  |
| ContractNumber | varchar(20) | N |  |  |
| SalesID | int | N |  |  |
| CustomerKey | int | N | FK->dw.DimCustomer |  |
| CommunityKey | int | N | FK->dw.DimCommunity |  |
| DivisionKey | int | N | FK->dw.DimDivision |  |
| PaymentTypeKey | int | N | FK->dw.DimPaymentType |  |
| DueDateKey | int | N | FK->dw.DimDate |  |
| PaymentDateKey | int | N | FK->dw.DimDate |  |
| PaymentStatus | varchar(10) | N |  |  |
| PaymentMethod | varchar(15) | Y |  |  |
| Amount | decimal(12,2) | N |  |  |
| SignedAmount | decimal(12,2) | N |  | refunds negative |
| DaysLate | int | Y |  | payment date - due date (positive = late) |

### dw.FactPriceChange

Transaction. Grain: one row per base-price change for a community/plan.

| Column | Type | Null | Keys | Notes |
|---|---|---|---|---|
| PriceHistoryID | int | N | PK |  |
| CommunityKey | int | N | FK->dw.DimCommunity |  |
| DivisionKey | int | N | FK->dw.DimDivision |  |
| HomeModelKey | int | N | FK->dw.DimHomeModel |  |
| EffectiveDateKey | int | N | FK->dw.DimDate |  |
| ChangeReason | varchar(30) | N |  |  |
| BasePrice | decimal(12,2) | N |  |  |
| PreviousBasePrice | decimal(12,2) | Y |  |  |
| PriceChangeAmount | decimal(12,2) | Y |  |  |
| PriceChangePct | decimal(9,4) | Y |  |  |
| DaysSincePreviousChange | int | Y |  |  |
| IsInitialPrice | bit | N |  |  |

### dw.FactPurchaseOrder

Transaction. Grain: one row per purchase order (original or variance).

| Column | Type | Null | Keys | Notes |
|---|---|---|---|---|
| POID | int | N | PK |  |
| PONumber | varchar(12) | N |  |  |
| HomeKey | int | N | FK->dw.DimHome |  |
| VendorKey | int | N | FK->dw.DimVendor |  |
| CostCategoryKey | int | N | FK->dw.DimCostCategory |  |
| CommunityKey | int | N | FK->dw.DimCommunity |  |
| DivisionKey | int | N | FK->dw.DimDivision |  |
| IssueDateKey | int | N | FK->dw.DimDate |  |
| ScheduledCompletionDateKey | int | N | FK->dw.DimDate |  |
| ActualCompletionDateKey | int | N | FK->dw.DimDate |  |
| POType | varchar(8) | N |  |  |
| VarianceReason | varchar(30) | Y |  |  |
| POStatus | varchar(10) | N |  |  |
| POAmount | decimal(12,2) | N |  |  |
| IsVariancePO | bit | N |  |  |
| CompletionDaysLate | int | Y |  | actual - scheduled completion |
| IsOnTime | bit | Y |  |  |

### dw.FactSales

Accumulating snapshot. Grain: one row per sales contract, updated as it closes or cancels.

| Column | Type | Null | Keys | Notes |
|---|---|---|---|---|
| SalesID | int | N | PK |  |
| ContractNumber | varchar(20) | N |  | degenerate dimension |
| ContractDateKey | int | N | FK->dw.DimDate |  |
| ScheduledCloseDateKey | int | N | FK->dw.DimDate |  |
| ActualCloseDateKey | int | N | FK->dw.DimDate |  |
| CancellationDateKey | int | N | FK->dw.DimDate |  |
| CustomerKey | int | N | FK->dw.DimCustomer |  |
| HomeKey | int | N | FK->dw.DimHome |  |
| HomeModelKey | int | N | FK->dw.DimHomeModel |  |
| CommunityKey | int | N | FK->dw.DimCommunity |  |
| DivisionKey | int | N | FK->dw.DimDivision |  |
| SalesRepKey | int | N | FK->dw.DimEmployee |  |
| SaleProfileKey | int | N | FK->dw.DimSaleProfile |  |
| CancellationReasonKey | int | N | FK->dw.DimCancellationReason |  |
| SaleStatus | varchar(10) | N |  |  |
| BasePrice | decimal(12,2) | N |  |  |
| LotPremium | decimal(10,2) | N |  |  |
| OptionsRevenue | decimal(12,2) | N |  |  |
| GrossSalesPrice | decimal(12,2) | N |  | base + lot + options |
| IncentiveAmount | decimal(12,2) | N |  | discounts / concessions |
| NetSalesPrice | decimal(12,2) | N |  |  |
| EarnestMoneyAmount | decimal(10,2) | N |  |  |
| HomeCost | decimal(12,2) | Y |  | total actual job cost; closed sales only |
| GrossProfit | decimal(12,2) | Y |  | net price - job cost; closed sales only |
| SalesCommission | decimal(12,2) | Y |  | net price x rep commission rate; closed sales only |
| IsClosed | bit | N |  |  |
| IsCancelled | bit | N |  |  |
| IsBacklog | bit | N |  | signed, not yet closed or cancelled |
| DaysToClose | int | Y |  |  |
| DaysToCancel | int | Y |  |  |

## Reporting views (rpt)

Power BI and ad-hoc SQL read only these views.

| View | Purpose |
|---|---|
| vw_Date, vw_Division, vw_Community, vw_HomeModel, vw_Home, vw_Customer, vw_SalesRep, vw_SaleProfile, vw_CancellationReason, vw_Vendor, vw_CostCategory, vw_MilestoneType, vw_DesignOption, vw_PaymentType, vw_InventoryStatus | Dimension views with friendly names, no audit columns. vw_Date excludes the -1 row. |
| vw_FactSales, vw_FactConstructionCost, vw_FactPriceChange, vw_FactInventorySnapshot, vw_FactPayment, vw_FactPurchaseOrder, vw_FactConstructionMilestone, vw_FactDesignSelection | Fact views; date keys of -1 become NULL. |
| vw_SalesDetail | One row per contract with all descriptive attributes and derived margins. |
| vw_MonthlyDivisionKPIs | Month x division: gross/net orders, cancellations, closings, revenue, margin, incentives, backlog. |
| vw_VendorScorecard | Spend, variance POs and on-time rate per vendor. |
| vw_CurrentInventory | Current status of every home not yet closed (reads the ODS on purpose). |
