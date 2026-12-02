/* =============================================================================
   Script  : 05_Staging_and_ODS/03_Staging_Cleansing_Views.sql
   Purpose : Standardization rules for the staged tables that receive messy data.
             Each view returns the same columns as its staging table, cleaned:
               - trimmed text, repeated spaces collapsed, empty strings -> NULL
               - names in proper case, e-mails lower case
               - phones as (999) 999-9999, states as 2-letter codes, ZIP as 5 digits
               - dates in ISO format, money without $ and thousands separators
               - status/code values in the exact casing the business uses
             When a value can't be parsed, the raw text is passed through so the
             ODS loader's type check rejects the row instead of silently loading
             a NULL. The loader picks these views up via etl.SourceTable.CleansingView.
   ============================================================================= */
USE Homebuilding_Analytics;
GO

CREATE OR ALTER VIEW stg.vw_Clean_Customer
AS
SELECT StgRowID, BatchID,
       etl.fn_CleanText(CustomerID)                 AS CustomerID,
       UPPER(etl.fn_CleanText(CustomerNumber))      AS CustomerNumber,
       etl.fn_ProperCase(FirstName)                 AS FirstName,
       etl.fn_ProperCase(LastName)                  AS LastName,
       LOWER(etl.fn_CleanText(Email))               AS Email,
       etl.fn_StandardizePhone(Phone)               AS Phone,
       etl.fn_CleanText(AddressLine1)               AS AddressLine1,
       etl.fn_CleanText(City)                       AS City,
       etl.fn_StandardizeState(StateCode)           AS StateCode,
       LEFT(etl.fn_CleanText(ZipCode), 5)           AS ZipCode,      -- ZIP+4 -> ZIP5
       etl.fn_CleanText(BuyerType)                  AS BuyerType,
       etl.fn_CleanText(LeadSource)                 AS LeadSource,
       etl.fn_CleanText(BirthYear)                  AS BirthYear,
       etl.fn_CleanText(CreatedDate)                AS CreatedDate,
       etl.fn_CleanText(ModifiedDate)               AS ModifiedDate
FROM stg.Customer;
GO

CREATE OR ALTER VIEW stg.vw_Clean_Home
AS
SELECT StgRowID, BatchID,
       etl.fn_CleanText(HomeID)                     AS HomeID,
       UPPER(etl.fn_CleanText(HomeCode))            AS HomeCode,
       etl.fn_CleanText(CommunityID)                AS CommunityID,
       etl.fn_CleanText(HomeModelID)                AS HomeModelID,
       etl.fn_CleanText(LotNumber)                  AS LotNumber,
       etl.fn_CleanText(StreetAddress)              AS StreetAddress,
       etl.fn_CleanText(LotSizeSqFt)                AS LotSizeSqFt,
       COALESCE(CONVERT(nvarchar(40), etl.fn_ParseMoney(LotPremium)), etl.fn_CleanText(LotPremium)) AS LotPremium,
       UPPER(etl.fn_CleanText(Elevation))           AS Elevation,
       COALESCE(CONVERT(nvarchar(10), etl.fn_ParseBit(IsSpecHome)),  etl.fn_CleanText(IsSpecHome))  AS IsSpecHome,
       COALESCE(CONVERT(nvarchar(10), etl.fn_ParseBit(IsModelHome)), etl.fn_CleanText(IsModelHome)) AS IsModelHome,
       COALESCE(CONVERT(nvarchar(30), etl.fn_ParseDate(ReleaseDate), 23),           etl.fn_CleanText(ReleaseDate))           AS ReleaseDate,
       COALESCE(CONVERT(nvarchar(30), etl.fn_ParseDate(ConstructionStartDate), 23), etl.fn_CleanText(ConstructionStartDate)) AS ConstructionStartDate,
       COALESCE(CONVERT(nvarchar(30), etl.fn_ParseDate(PlannedCompletionDate), 23), etl.fn_CleanText(PlannedCompletionDate)) AS PlannedCompletionDate,
       COALESCE(CONVERT(nvarchar(30), etl.fn_ParseDate(ActualCompletionDate), 23),  etl.fn_CleanText(ActualCompletionDate))  AS ActualCompletionDate,
       CASE UPPER(etl.fn_CleanText(ConstructionStatus))
            WHEN 'NOT STARTED' THEN 'Not Started' WHEN 'UNDER CONSTRUCTION' THEN 'Under Construction'
            WHEN 'COMPLETED' THEN 'Completed' ELSE etl.fn_CleanText(ConstructionStatus) END AS ConstructionStatus,
       COALESCE(CONVERT(nvarchar(40), etl.fn_ParseMoney(ListPrice)), etl.fn_CleanText(ListPrice)) AS ListPrice,
       etl.fn_CleanText(CreatedDate)                AS CreatedDate,
       etl.fn_CleanText(ModifiedDate)               AS ModifiedDate
FROM stg.Home;
GO

CREATE OR ALTER VIEW stg.vw_Clean_SalesTransaction
AS
SELECT StgRowID, BatchID,
       etl.fn_CleanText(SalesID)                    AS SalesID,
       UPPER(etl.fn_CleanText(ContractNumber))      AS ContractNumber,
       etl.fn_CleanText(HomeID)                     AS HomeID,
       etl.fn_CleanText(CustomerID)                 AS CustomerID,
       etl.fn_CleanText(SalesRepEmployeeID)         AS SalesRepEmployeeID,
       COALESCE(CONVERT(nvarchar(30), etl.fn_ParseDate(ContractDate), 23), etl.fn_CleanText(ContractDate)) AS ContractDate,
       CASE UPPER(etl.fn_CleanText(SaleType)) WHEN 'PRESALE' THEN 'Presale' WHEN 'SPEC' THEN 'Spec' WHEN 'MODEL' THEN 'Model'
            ELSE etl.fn_CleanText(SaleType) END     AS SaleType,
       COALESCE(CONVERT(nvarchar(40), etl.fn_ParseMoney(BasePrice)),       etl.fn_CleanText(BasePrice))       AS BasePrice,
       COALESCE(CONVERT(nvarchar(40), etl.fn_ParseMoney(LotPremium)),      etl.fn_CleanText(LotPremium))      AS LotPremium,
       COALESCE(CONVERT(nvarchar(40), etl.fn_ParseMoney(OptionsAmount)),   etl.fn_CleanText(OptionsAmount))   AS OptionsAmount,
       COALESCE(CONVERT(nvarchar(40), etl.fn_ParseMoney(IncentiveAmount)), etl.fn_CleanText(IncentiveAmount)) AS IncentiveAmount,
       CASE UPPER(etl.fn_CleanText(FinancingType)) WHEN 'CONVENTIONAL' THEN 'Conventional' WHEN 'FHA' THEN 'FHA' WHEN 'VA' THEN 'VA'
            WHEN 'JUMBO' THEN 'Jumbo' WHEN 'CASH' THEN 'Cash' WHEN 'USDA' THEN 'USDA' ELSE etl.fn_CleanText(FinancingType) END AS FinancingType,
       COALESCE(CONVERT(nvarchar(10), etl.fn_ParseBit(RealtorInvolved)), etl.fn_CleanText(RealtorInvolved)) AS RealtorInvolved,
       COALESCE(CONVERT(nvarchar(40), etl.fn_ParseMoney(EarnestMoneyAmount)), etl.fn_CleanText(EarnestMoneyAmount)) AS EarnestMoneyAmount,
       COALESCE(CONVERT(nvarchar(30), etl.fn_ParseDate(ScheduledClosingDate), 23), etl.fn_CleanText(ScheduledClosingDate)) AS ScheduledClosingDate,
       COALESCE(CONVERT(nvarchar(30), etl.fn_ParseDate(ActualClosingDate), 23),    etl.fn_CleanText(ActualClosingDate))    AS ActualClosingDate,
       CASE UPPER(etl.fn_CleanText(SaleStatus)) WHEN 'PENDING' THEN 'Pending' WHEN 'CLOSED' THEN 'Closed'
            WHEN 'CANCELLED' THEN 'Cancelled' WHEN 'CANCELED' THEN 'Cancelled' ELSE etl.fn_CleanText(SaleStatus) END AS SaleStatus,
       etl.fn_CleanText(CreatedDate)                AS CreatedDate,
       etl.fn_CleanText(ModifiedDate)               AS ModifiedDate
FROM stg.SalesTransaction;
GO

CREATE OR ALTER VIEW stg.vw_Clean_DesignSelection
AS
SELECT StgRowID, BatchID,
       etl.fn_CleanText(SelectionID)                AS SelectionID,
       etl.fn_CleanText(HomeID)                     AS HomeID,
       etl.fn_CleanText(SalesID)                    AS SalesID,
       etl.fn_CleanText(OptionID)                   AS OptionID,
       COALESCE(CONVERT(nvarchar(30), etl.fn_ParseDate(SelectionDate), 23), etl.fn_CleanText(SelectionDate)) AS SelectionDate,
       etl.fn_CleanText(Quantity)                   AS Quantity,
       COALESCE(CONVERT(nvarchar(40), etl.fn_ParseMoney(UnitPrice)), etl.fn_CleanText(UnitPrice)) AS UnitPrice,
       COALESCE(CONVERT(nvarchar(40), etl.fn_ParseMoney(UnitCost)),  etl.fn_CleanText(UnitCost))  AS UnitCost,
       CASE UPPER(etl.fn_CleanText(SelectedBy)) WHEN 'BUYER' THEN 'Buyer' WHEN 'BUILDER' THEN 'Builder'
            ELSE etl.fn_CleanText(SelectedBy) END   AS SelectedBy,
       COALESCE(CONVERT(nvarchar(10), etl.fn_ParseBit(IsChangeOrder)), etl.fn_CleanText(IsChangeOrder)) AS IsChangeOrder,
       etl.fn_CleanText(CreatedDate)                AS CreatedDate,
       etl.fn_CleanText(ModifiedDate)               AS ModifiedDate
FROM stg.DesignSelection;
GO

CREATE OR ALTER VIEW stg.vw_Clean_CustomerPayment
AS
SELECT StgRowID, BatchID,
       etl.fn_CleanText(PaymentID)                  AS PaymentID,
       UPPER(etl.fn_CleanText(PaymentReference))    AS PaymentReference,
       etl.fn_CleanText(SalesID)                    AS SalesID,
       etl.fn_CleanText(PaymentTypeID)              AS PaymentTypeID,
       COALESCE(CONVERT(nvarchar(30), etl.fn_ParseDate(DueDate), 23),     etl.fn_CleanText(DueDate))     AS DueDate,
       COALESCE(CONVERT(nvarchar(30), etl.fn_ParseDate(PaymentDate), 23), etl.fn_CleanText(PaymentDate)) AS PaymentDate,
       COALESCE(CONVERT(nvarchar(40), etl.fn_ParseMoney(Amount)), etl.fn_CleanText(Amount)) AS Amount,
       CASE UPPER(etl.fn_CleanText(PaymentMethod)) WHEN 'WIRE' THEN 'Wire' WHEN 'ACH' THEN 'ACH' WHEN 'CHECK' THEN 'Check'
            WHEN 'CASHIER''S CHECK' THEN 'Cashier''s Check' ELSE etl.fn_CleanText(PaymentMethod) END AS PaymentMethod,
       CASE UPPER(etl.fn_CleanText(PaymentStatus)) WHEN 'COMPLETED' THEN 'Completed' WHEN 'SCHEDULED' THEN 'Scheduled'
            WHEN 'OVERDUE' THEN 'Overdue' WHEN 'RETURNED' THEN 'Returned' ELSE etl.fn_CleanText(PaymentStatus) END AS PaymentStatus,
       etl.fn_CleanText(CreatedDate)                AS CreatedDate,
       etl.fn_CleanText(ModifiedDate)               AS ModifiedDate
FROM stg.CustomerPayment;
GO

CREATE OR ALTER VIEW stg.vw_Clean_Vendor
AS
SELECT StgRowID, BatchID,
       etl.fn_CleanText(VendorID)                   AS VendorID,
       UPPER(etl.fn_CleanText(VendorNumber))        AS VendorNumber,
       etl.fn_CleanText(VendorName)                 AS VendorName,
       etl.fn_CleanText(PrimaryCostCategoryID)      AS PrimaryCostCategoryID,
       etl.fn_CleanText(DivisionID)                 AS DivisionID,
       etl.fn_CleanText(ContactName)                AS ContactName,
       etl.fn_StandardizePhone(Phone)               AS Phone,
       LOWER(etl.fn_CleanText(Email))               AS Email,
       etl.fn_CleanText(City)                       AS City,
       etl.fn_StandardizeState(StateCode)           AS StateCode,
       CASE UPPER(etl.fn_CleanText(PaymentTerms)) WHEN 'NET 15' THEN 'Net 15' WHEN 'NET 30' THEN 'Net 30'
            WHEN 'NET 45' THEN 'Net 45' WHEN 'NET 60' THEN 'Net 60' ELSE etl.fn_CleanText(PaymentTerms) END AS PaymentTerms,
       COALESCE(CONVERT(nvarchar(30), etl.fn_ParseDate(InsuranceExpirationDate), 23), etl.fn_CleanText(InsuranceExpirationDate)) AS InsuranceExpirationDate,
       COALESCE(CONVERT(nvarchar(30), etl.fn_ParseDate(OnboardedDate), 23),           etl.fn_CleanText(OnboardedDate))           AS OnboardedDate,
       COALESCE(CONVERT(nvarchar(10), etl.fn_ParseBit(IsActive)), etl.fn_CleanText(IsActive)) AS IsActive,
       etl.fn_CleanText(CreatedDate)                AS CreatedDate,
       etl.fn_CleanText(ModifiedDate)               AS ModifiedDate
FROM stg.Vendor;
GO

CREATE OR ALTER VIEW stg.vw_Clean_PurchaseOrder
AS
SELECT StgRowID, BatchID,
       etl.fn_CleanText(POID)                       AS POID,
       UPPER(etl.fn_CleanText(PONumber))            AS PONumber,
       etl.fn_CleanText(HomeID)                     AS HomeID,
       etl.fn_CleanText(VendorID)                   AS VendorID,
       etl.fn_CleanText(CostCategoryID)             AS CostCategoryID,
       CASE UPPER(etl.fn_CleanText(POType)) WHEN 'ORIGINAL' THEN 'Original' WHEN 'VARIANCE' THEN 'Variance'
            ELSE etl.fn_CleanText(POType) END       AS POType,
       etl.fn_CleanText(VarianceReason)             AS VarianceReason,
       COALESCE(CONVERT(nvarchar(30), etl.fn_ParseDate(IssueDate), 23),               etl.fn_CleanText(IssueDate))               AS IssueDate,
       COALESCE(CONVERT(nvarchar(30), etl.fn_ParseDate(ScheduledStartDate), 23),      etl.fn_CleanText(ScheduledStartDate))      AS ScheduledStartDate,
       COALESCE(CONVERT(nvarchar(30), etl.fn_ParseDate(ScheduledCompletionDate), 23), etl.fn_CleanText(ScheduledCompletionDate)) AS ScheduledCompletionDate,
       COALESCE(CONVERT(nvarchar(30), etl.fn_ParseDate(ActualCompletionDate), 23),    etl.fn_CleanText(ActualCompletionDate))    AS ActualCompletionDate,
       COALESCE(CONVERT(nvarchar(40), etl.fn_ParseMoney(POAmount)), etl.fn_CleanText(POAmount)) AS POAmount,
       CASE UPPER(etl.fn_CleanText(POStatus)) WHEN 'ISSUED' THEN 'Issued' WHEN 'COMPLETED' THEN 'Completed'
            WHEN 'PAID' THEN 'Paid' WHEN 'VOID' THEN 'Void' ELSE etl.fn_CleanText(POStatus) END AS POStatus,
       etl.fn_CleanText(CreatedDate)                AS CreatedDate,
       etl.fn_CleanText(ModifiedDate)               AS ModifiedDate
FROM stg.PurchaseOrder;
GO

CREATE OR ALTER VIEW stg.vw_Clean_ConstructionMilestone
AS
SELECT StgRowID, BatchID,
       etl.fn_CleanText(MilestoneID)                AS MilestoneID,
       etl.fn_CleanText(HomeID)                     AS HomeID,
       etl.fn_CleanText(MilestoneTypeID)            AS MilestoneTypeID,
       COALESCE(CONVERT(nvarchar(30), etl.fn_ParseDate(PlannedDate), 23), etl.fn_CleanText(PlannedDate)) AS PlannedDate,
       COALESCE(CONVERT(nvarchar(30), etl.fn_ParseDate(ActualDate), 23),  etl.fn_CleanText(ActualDate))  AS ActualDate,
       etl.fn_CleanText(DelayReason)                AS DelayReason,
       etl.fn_CleanText(CreatedDate)                AS CreatedDate,
       etl.fn_CleanText(ModifiedDate)               AS ModifiedDate
FROM stg.ConstructionMilestone;
GO
