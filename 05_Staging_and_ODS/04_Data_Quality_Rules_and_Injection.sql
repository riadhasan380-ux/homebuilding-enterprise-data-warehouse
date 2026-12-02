/* =============================================================================
   Script  : 05_Staging_and_ODS/04_Data_Quality_Rules_and_Injection.sql
   Purpose : 1) Validation rules applied on the way into the ODS (dq.ValidationRule).
                The ODS has keys and foreign keys but no CHECK constraints, so
                these rules are what keeps domain values clean. Each rule is a
                predicate that identifies a BAD row; the loader rejects it and
                logs the raw staged record.
             2) dq.usp_InjectStagingIssues: adds controlled, realistic problems
                to freshly extracted staging data - re-sent duplicate records,
                formatting inconsistencies, missing values, invalid and orphan
                records - and writes every one of them to dq.InjectedIssue.
                The test suite later proves the pipeline handled each issue the
                expected way (standardized, deduplicated or rejected).
   Note    : Injection only touches staging. The source tables stay clean, so
             after a load the ODS must match the source exactly.
   ============================================================================= */
USE Homebuilding_Analytics;
GO
SET NOCOUNT ON;
GO

/* ------------------------------ 1. rules ---------------------------------- */
DELETE dq.ValidationRule;
INSERT dq.ValidationRule (TableName, RuleName, FailCondition, RejectMessage) VALUES
 (N'Customer', 'Email format',        N'Email IS NOT NULL AND Email NOT LIKE ''%_@_%._%''', N'Invalid e-mail format'),
 (N'Customer', 'US state code',       N'StateCode NOT IN (SELECT StateCode FROM etl.StateLookup)', N'Unknown state code'),
 (N'Customer', 'ZIP format',          N'ZipCode NOT LIKE ''[0-9][0-9][0-9][0-9][0-9]''', N'ZIP code is not 5 digits'),
 (N'Customer', 'Buyer type domain',   N'BuyerType NOT IN (''First-Time Buyer'',''Move-Up Buyer'',''Empty Nester'',''Investor'',''Relocation'')', N'Unknown buyer type'),
 (N'Customer', 'Lead source domain',  N'LeadSource NOT IN (''Website'',''Realtor'',''Walk-In'',''Referral'',''Zillow'',''Social Media'',''Event'')', N'Unknown lead source'),
 (N'Employee', 'Manager exists',      N'ManagerEmployeeID IS NOT NULL AND ManagerEmployeeID NOT IN (SELECT EmployeeID FROM ods.Employee)
                                         AND ManagerEmployeeID NOT IN (SELECT x.EmployeeID FROM #t x WHERE x.RejectReason IS NULL AND x.EmployeeID IS NOT NULL)', N'Manager not found'),
 (N'Home', 'Elevation domain',        N'Elevation NOT IN (''A'',''B'',''C'',''D'')', N'Unknown elevation code'),
 (N'Home', 'Lot size range',          N'LotSizeSqFt NOT BETWEEN 1000 AND 60000', N'Lot size outside 1,000-60,000 sq ft'),
 (N'Home', 'Construction status',     N'ConstructionStatus NOT IN (''Not Started'',''Under Construction'',''Completed'')', N'Unknown construction status'),
 (N'Home', 'Completion after start',  N'ActualCompletionDate < ConstructionStartDate', N'Completion date before construction start'),
 (N'SalesTransaction', 'Positive base price',     N'BasePrice <= 0', N'Base price must be positive'),
 (N'SalesTransaction', 'Non-negative components', N'LotPremium < 0 OR OptionsAmount < 0 OR IncentiveAmount < 0', N'Negative price component'),
 (N'SalesTransaction', 'Sale status domain',      N'SaleStatus NOT IN (''Pending'',''Closed'',''Cancelled'')', N'Unknown sale status'),
 (N'SalesTransaction', 'Sale type domain',        N'SaleType NOT IN (''Presale'',''Spec'',''Model'')', N'Unknown sale type'),
 (N'SalesTransaction', 'Closing after contract',  N'ActualClosingDate < ContractDate', N'Closing date before contract date'),
 (N'SalesTransaction', 'Closing date vs status',  N'(SaleStatus = ''Closed'' AND ActualClosingDate IS NULL) OR (SaleStatus <> ''Closed'' AND ActualClosingDate IS NOT NULL)', N'Closing date does not match sale status'),
 (N'SalesTransaction', 'Contract not in future',  N'ContractDate > CAST(SYSDATETIME() AS date)', N'Contract dated in the future'),
 (N'DesignSelection', 'Quantity range',           N'Quantity NOT BETWEEN 1 AND 50', N'Quantity outside 1-50'),
 (N'DesignSelection', 'Selected-by domain',       N'SelectedBy NOT IN (''Buyer'',''Builder'')', N'Unknown SelectedBy value'),
 (N'DesignSelection', 'Buyer needs contract',     N'SelectedBy = ''Buyer'' AND SalesID IS NULL', N'Buyer selection without a contract'),
 (N'CustomerPayment', 'Positive amount',          N'Amount <= 0', N'Payment amount must be positive'),
 (N'CustomerPayment', 'Payment status domain',    N'PaymentStatus NOT IN (''Completed'',''Scheduled'',''Overdue'',''Returned'')', N'Unknown payment status'),
 (N'CustomerPayment', 'Completed needs date',     N'PaymentStatus IN (''Completed'',''Returned'') AND PaymentDate IS NULL', N'Completed payment without a payment date'),
 (N'Vendor', 'Payment terms domain',              N'PaymentTerms NOT IN (''Net 15'',''Net 30'',''Net 45'',''Net 60'')', N'Unknown payment terms'),
 (N'PurchaseOrder', 'Positive PO amount',         N'POAmount <= 0', N'PO amount must be positive'),
 (N'PurchaseOrder', 'PO type domain',             N'POType NOT IN (''Original'',''Variance'')', N'Unknown PO type'),
 (N'PurchaseOrder', 'Variance reason rule',       N'(POType = ''Variance'' AND VarianceReason IS NULL) OR (POType = ''Original'' AND VarianceReason IS NOT NULL)', N'Variance PO needs a reason; original POs must not have one'),
 (N'ConstructionMilestone', 'Delay reason domain',N'DelayReason IS NOT NULL AND DelayReason NOT IN (''Weather'',''Material Shortage'',''Labor Shortage'',''Inspection Failure'',''Permit Delay'',''Design Change'',''Vendor Performance'')', N'Unknown delay reason');
GO

/* ------------------------- 2. issue injection ----------------------------- */
CREATE OR ALTER PROCEDURE dq.usp_InjectStagingIssues
    @BatchID int,
    @Seed    int = 20261201
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @StepRunID int, @Max int, @Base int;
    DECLARE @log TABLE (TableName sysname, StgRowID int, BusinessKey nvarchar(200), IssueType varchar(30),
                        ColumnName sysname NULL, Description nvarchar(300), ExpectedHandling varchar(20));
    DECLARE @inv TABLE (k int PRIMARY KEY, IssueType varchar(30), ColumnName sysname NULL, Description nvarchar(300));

    EXEC etl.usp_StartStep @BatchID, 'Inject staging data issues', 'Data Quality', NULL, @StepRunID OUTPUT;
    BEGIN TRY
        BEGIN TRAN;

        /* ===================== Customer (CRM extract) ===================== */
        SET @Max = (SELECT MAX(StgRowID) FROM stg.Customer);

        -- formatting: shouted/padded names, upper-case e-mail, dotted phone, lower/long state, ZIP+4
        UPDATE c
        SET FirstName = CASE WHEN m.t = 0 THEN N'  ' + UPPER(c.FirstName) + N' ' ELSE c.FirstName END,
            LastName  = CASE WHEN m.t = 0 THEN UPPER(c.LastName) ELSE c.LastName END,
            Email     = CASE WHEN m.t = 1 THEN UPPER(c.Email) ELSE c.Email END,
            Phone     = CASE WHEN m.t = 2 THEN REPLACE(REPLACE(REPLACE(c.Phone, N'(', N''), N') ', N'.'), N'-', N'.') ELSE c.Phone END,
            StateCode = CASE WHEN m.t = 3 THEN CASE WHEN m.u < 0.5 THEN LOWER(c.StateCode)
                                                    ELSE (SELECT sl.StateName FROM etl.StateLookup sl WHERE sl.StateCode = c.StateCode) END
                             ELSE c.StateCode END,
            ZipCode   = CASE WHEN m.t = 4 THEN c.ZipCode + N'-' + RIGHT(N'000' + CAST(c.StgRowID % 10000 AS nvarchar(5)), 4) ELSE c.ZipCode END
        OUTPUT N'Customer', inserted.StgRowID, inserted.CustomerNumber, 'Formatting',
               CASE m.t WHEN 0 THEN N'FirstName/LastName' WHEN 1 THEN N'Email' WHEN 2 THEN N'Phone' WHEN 3 THEN N'StateCode' ELSE N'ZipCode' END,
               N'Inconsistent formatting from source extract', 'Standardized'
        INTO @log
        FROM stg.Customer c
        CROSS APPLY (SELECT CASE WHEN r.t = 1 AND c.Email IS NULL THEN 0 WHEN r.t = 2 AND c.Phone IS NULL THEN 0 ELSE r.t END AS t, r.u
                     FROM (SELECT CAST(FLOOR(gen.fn_Rand(@Seed, 21002, c.StgRowID) * 5) AS int) AS t,
                                  gen.fn_Rand(@Seed, 21003, c.StgRowID) AS u) r) m
        WHERE c.BatchID = @BatchID AND gen.fn_Rand(@Seed, 21001, c.StgRowID) < 0.03;

        -- the same record sent twice
        INSERT stg.Customer (BatchID, CustomerID, CustomerNumber, FirstName, LastName, Email, Phone, AddressLine1, City, StateCode,
                             ZipCode, BuyerType, LeadSource, BirthYear, CreatedDate, ModifiedDate)
        OUTPUT N'Customer', inserted.StgRowID, inserted.CustomerNumber, 'Duplicate', NULL, N'Exact duplicate (record re-sent)', 'Deduplicated'
        INTO @log
        SELECT BatchID, CustomerID, CustomerNumber, FirstName, LastName, Email, Phone, AddressLine1, City, StateCode,
               ZipCode, BuyerType, LeadSource, BirthYear, CreatedDate, ModifiedDate
        FROM stg.Customer
        WHERE StgRowID <= @Max AND gen.fn_Rand(@Seed, 21004, StgRowID) < 0.015;

        -- a second, less complete copy of the same customer (survivorship must keep the complete one)
        INSERT stg.Customer (BatchID, CustomerID, CustomerNumber, FirstName, LastName, Email, Phone, AddressLine1, City, StateCode,
                             ZipCode, BuyerType, LeadSource, BirthYear, CreatedDate, ModifiedDate)
        OUTPUT N'Customer', inserted.StgRowID, inserted.CustomerNumber, 'Missing Value', N'Email/Phone',
               N'Duplicate copy with missing e-mail and phone', 'Deduplicated'
        INTO @log
        SELECT BatchID, CustomerID, CustomerNumber, UPPER(FirstName), LastName, NULL, NULL, AddressLine1, City, StateCode,
               ZipCode, BuyerType, LeadSource, BirthYear, CreatedDate, ModifiedDate
        FROM stg.Customer
        WHERE StgRowID <= @Max AND gen.fn_Rand(@Seed, 21005, StgRowID) < 0.01
          AND (Email IS NOT NULL OR Phone IS NOT NULL);

        -- invalid records (copies of real rows broken in one specific way)
        DELETE @inv;
        INSERT @inv VALUES
         (1,'Missing Value','CustomerNumber',N'Required business key missing'),(2,'Missing Value','CustomerNumber',N'Required business key missing'),
         (3,'Missing Value','CustomerNumber',N'Required business key missing'),(4,'Missing Value','CustomerNumber',N'Required business key missing'),
         (5,'Missing Value','CustomerNumber',N'Required business key missing'),
         (6,'Invalid Value','Email',N'Malformed e-mail address'),(7,'Invalid Value','Email',N'Malformed e-mail address'),
         (8,'Invalid Value','Email',N'Malformed e-mail address'),(9,'Invalid Value','Email',N'Malformed e-mail address'),
         (10,'Invalid Value','StateCode',N'Unknown state code XX'),(11,'Invalid Value','StateCode',N'Unknown state code XX'),
         (12,'Invalid Value','StateCode',N'Unknown state code XX'),
         (13,'Invalid Value','CustomerID',N'Non-numeric customer id'),(14,'Invalid Value','CustomerID',N'Non-numeric customer id'),
         (15,'Invalid Value','CustomerID',N'Non-numeric customer id'),
         (16,'Conflicting Key','CustomerNumber',N'New customer id reusing an existing customer number'),
         (17,'Conflicting Key','CustomerNumber',N'New customer id reusing an existing customer number'),
         (18,'Conflicting Key','CustomerNumber',N'New customer id reusing an existing customer number');
        SET @Base = (SELECT MAX(StgRowID) FROM stg.Customer);
        INSERT stg.Customer (BatchID, CustomerID, CustomerNumber, FirstName, LastName, Email, Phone, AddressLine1, City, StateCode,
                             ZipCode, BuyerType, LeadSource, BirthYear, CreatedDate, ModifiedDate)
        SELECT p.BatchID,
               CASE WHEN i.k BETWEEN 13 AND 15 THEN N'C-' + CAST(i.k AS nvarchar(5)) ELSE CAST(900000000 + i.k AS nvarchar(20)) END,
               CASE WHEN i.k <= 5 THEN NULL WHEN i.k >= 16 THEN p.CustomerNumber ELSE N'C9' + RIGHT(N'0000' + CAST(i.k AS nvarchar(5)), 5) END,
               p.FirstName, p.LastName,
               CASE WHEN i.k BETWEEN 6 AND 9 THEN N'not-an-email' END,
               p.Phone, p.AddressLine1, p.City,
               CASE WHEN i.k BETWEEN 10 AND 12 THEN N'XX' ELSE p.StateCode END,
               p.ZipCode, p.BuyerType, p.LeadSource, p.BirthYear, p.CreatedDate, p.ModifiedDate
        FROM @inv i JOIN stg.Customer p ON p.StgRowID = 1 + (i.k * 337) % @Max
        ORDER BY i.k;
        INSERT @log
        SELECT N'Customer', c.StgRowID, COALESCE(c.CustomerNumber, c.CustomerID), i.IssueType, i.ColumnName, i.Description, 'Rejected'
        FROM stg.Customer c JOIN @inv i ON c.StgRowID = @Base + i.k;

        /* ======================= Home (land system) ======================= */
        SET @Max = (SELECT MAX(StgRowID) FROM stg.Home);
        UPDATE h
        SET ConstructionStatus = CASE WHEN m.t = 0 THEN UPPER(h.ConstructionStatus) ELSE h.ConstructionStatus END,
            IsSpecHome  = CASE WHEN m.t = 1 THEN CASE h.IsSpecHome WHEN N'1' THEN N'Y' ELSE N'N' END ELSE h.IsSpecHome END,
            ListPrice   = CASE WHEN m.t = 2 THEN N'$' + CONVERT(nvarchar(40), CAST(h.ListPrice AS money), 1) ELSE h.ListPrice END,
            Elevation   = CASE WHEN m.t = 3 THEN LOWER(h.Elevation) ELSE h.Elevation END
        OUTPUT N'Home', inserted.StgRowID, inserted.HomeCode, 'Formatting',
               CASE m.t WHEN 0 THEN N'ConstructionStatus' WHEN 1 THEN N'IsSpecHome' WHEN 2 THEN N'ListPrice' ELSE N'Elevation' END,
               N'Inconsistent formatting from source extract', 'Standardized'
        INTO @log
        FROM stg.Home h
        CROSS APPLY (SELECT CASE WHEN r.t = 2 AND h.ListPrice IS NULL THEN 3 ELSE r.t END AS t
                     FROM (SELECT CAST(FLOOR(gen.fn_Rand(@Seed, 24002, h.StgRowID) * 4) AS int) AS t) r) m
        WHERE h.BatchID = @BatchID AND gen.fn_Rand(@Seed, 24001, h.StgRowID) < 0.03;

        DELETE @inv;
        INSERT @inv VALUES (1,'Invalid Value','Elevation',N'Unknown elevation code Z'),(2,'Invalid Value','Elevation',N'Unknown elevation code Z'),
                           (3,'Invalid Value','Elevation',N'Unknown elevation code Z'),(4,'Invalid Value','LotSizeSqFt',N'Lot size of zero'),
                           (5,'Invalid Value','LotSizeSqFt',N'Lot size of zero'),(6,'Invalid Value','LotSizeSqFt',N'Lot size of zero');
        SET @Base = (SELECT MAX(StgRowID) FROM stg.Home);
        INSERT stg.Home (BatchID, HomeID, HomeCode, CommunityID, HomeModelID, LotNumber, StreetAddress, LotSizeSqFt, LotPremium, Elevation,
                         IsSpecHome, IsModelHome, ReleaseDate, ConstructionStartDate, PlannedCompletionDate, ActualCompletionDate,
                         ConstructionStatus, ListPrice, CreatedDate, ModifiedDate)
        SELECT p.BatchID, CAST(900000000 + i.k AS nvarchar(20)), N'INV-HOME-' + CAST(i.k AS nvarchar(5)), p.CommunityID, p.HomeModelID,
               CAST(9000 + i.k AS nvarchar(10)), p.StreetAddress,
               CASE WHEN i.k >= 4 THEN N'0' ELSE p.LotSizeSqFt END, p.LotPremium,
               CASE WHEN i.k <= 3 THEN N'Z' ELSE p.Elevation END,
               p.IsSpecHome, p.IsModelHome, p.ReleaseDate, p.ConstructionStartDate, p.PlannedCompletionDate, p.ActualCompletionDate,
               p.ConstructionStatus, p.ListPrice, p.CreatedDate, p.ModifiedDate
        FROM @inv i JOIN stg.Home p ON p.StgRowID = 1 + (i.k * 211) % @Max
        ORDER BY i.k;
        INSERT @log
        SELECT N'Home', h.StgRowID, h.HomeCode, i.IssueType, i.ColumnName, i.Description, 'Rejected'
        FROM stg.Home h JOIN @inv i ON h.StgRowID = @Base + i.k;

        /* ==================== SalesTransaction (contracts) ================== */
        SET @Max = (SELECT MAX(StgRowID) FROM stg.SalesTransaction);
        UPDATE s
        SET BasePrice       = CASE WHEN m.t = 0 THEN N'$' + CONVERT(nvarchar(40), CAST(s.BasePrice AS money), 1) ELSE s.BasePrice END,
            ContractDate    = CASE WHEN m.t = 1 THEN CONVERT(nvarchar(10), CAST(s.ContractDate AS date), 101) ELSE s.ContractDate END,
            SaleStatus      = CASE WHEN m.t = 2 THEN UPPER(s.SaleStatus) ELSE s.SaleStatus END,
            RealtorInvolved = CASE WHEN m.t = 3 THEN CASE s.RealtorInvolved WHEN N'1' THEN N'Y' ELSE N'N' END ELSE s.RealtorInvolved END,
            FinancingType   = CASE WHEN m.t = 4 THEN LOWER(s.FinancingType) ELSE s.FinancingType END
        OUTPUT N'SalesTransaction', inserted.StgRowID, inserted.ContractNumber, 'Formatting',
               CASE m.t WHEN 0 THEN N'BasePrice' WHEN 1 THEN N'ContractDate' WHEN 2 THEN N'SaleStatus' WHEN 3 THEN N'RealtorInvolved' ELSE N'FinancingType' END,
               N'Inconsistent formatting from source extract', 'Standardized'
        INTO @log
        FROM stg.SalesTransaction s
        CROSS APPLY (SELECT CAST(FLOOR(gen.fn_Rand(@Seed, 22002, s.StgRowID) * 5) AS int) AS t) m
        WHERE s.BatchID = @BatchID AND gen.fn_Rand(@Seed, 22001, s.StgRowID) < 0.03;

        INSERT stg.SalesTransaction (BatchID, SalesID, ContractNumber, HomeID, CustomerID, SalesRepEmployeeID, ContractDate, SaleType,
                                     BasePrice, LotPremium, OptionsAmount, IncentiveAmount, FinancingType, RealtorInvolved,
                                     EarnestMoneyAmount, ScheduledClosingDate, ActualClosingDate, SaleStatus, CreatedDate, ModifiedDate)
        OUTPUT N'SalesTransaction', inserted.StgRowID, inserted.ContractNumber, 'Duplicate', NULL, N'Exact duplicate (record re-sent)', 'Deduplicated'
        INTO @log
        SELECT BatchID, SalesID, ContractNumber, HomeID, CustomerID, SalesRepEmployeeID, ContractDate, SaleType,
               BasePrice, LotPremium, OptionsAmount, IncentiveAmount, FinancingType, RealtorInvolved,
               EarnestMoneyAmount, ScheduledClosingDate, ActualClosingDate, SaleStatus, CreatedDate, ModifiedDate
        FROM stg.SalesTransaction
        WHERE StgRowID <= @Max AND gen.fn_Rand(@Seed, 22004, StgRowID) < 0.01;

        DELETE @inv;
        INSERT @inv VALUES
         (1,'Orphan Reference','HomeID',N'Contract for a home that does not exist'),(2,'Orphan Reference','HomeID',N'Contract for a home that does not exist'),
         (3,'Orphan Reference','HomeID',N'Contract for a home that does not exist'),
         (4,'Invalid Value','ActualClosingDate',N'Closing date before contract date'),(5,'Invalid Value','ActualClosingDate',N'Closing date before contract date'),
         (6,'Invalid Value','ActualClosingDate',N'Closing date before contract date'),
         (7,'Invalid Value','BasePrice',N'Negative base price'),(8,'Invalid Value','BasePrice',N'Negative base price'),(9,'Invalid Value','BasePrice',N'Negative base price'),
         (10,'Invalid Value','SaleStatus',N'Unknown status "Sold"'),(11,'Invalid Value','SaleStatus',N'Unknown status "Sold"'),(12,'Invalid Value','SaleStatus',N'Unknown status "Sold"');
        SET @Base = (SELECT MAX(StgRowID) FROM stg.SalesTransaction);
        INSERT stg.SalesTransaction (BatchID, SalesID, ContractNumber, HomeID, CustomerID, SalesRepEmployeeID, ContractDate, SaleType,
                                     BasePrice, LotPremium, OptionsAmount, IncentiveAmount, FinancingType, RealtorInvolved,
                                     EarnestMoneyAmount, ScheduledClosingDate, ActualClosingDate, SaleStatus, CreatedDate, ModifiedDate)
        SELECT p.BatchID, CAST(900000000 + i.k AS nvarchar(20)), N'SC-INV-' + CAST(i.k AS nvarchar(5)),
               CASE WHEN i.k <= 3 THEN N'99999999' ELSE p.HomeID END, p.CustomerID, p.SalesRepEmployeeID, p.ContractDate, p.SaleType,
               CASE WHEN i.k BETWEEN 7 AND 9 THEN N'-1000.00' ELSE p.BasePrice END,
               p.LotPremium, p.OptionsAmount, p.IncentiveAmount, p.FinancingType, p.RealtorInvolved, p.EarnestMoneyAmount, p.ScheduledClosingDate,
               CASE WHEN i.k BETWEEN 4 AND 6 THEN CONVERT(nvarchar(30), DATEADD(DAY, -30, TRY_CONVERT(date, p.ContractDate, 23)), 23) ELSE p.ActualClosingDate END,
               CASE WHEN i.k BETWEEN 4 AND 6 THEN N'Closed' WHEN i.k >= 10 THEN N'Sold' ELSE p.SaleStatus END,
               p.CreatedDate, p.ModifiedDate
        FROM @inv i JOIN stg.SalesTransaction p ON p.StgRowID = 1 + (i.k * 293) % @Max
        ORDER BY i.k;
        INSERT @log
        SELECT N'SalesTransaction', s.StgRowID, s.ContractNumber, i.IssueType, i.ColumnName, i.Description, 'Rejected'
        FROM stg.SalesTransaction s JOIN @inv i ON s.StgRowID = @Base + i.k;

        /* ===================== DesignSelection (studio) ===================== */
        SET @Max = (SELECT MAX(StgRowID) FROM stg.DesignSelection);
        UPDATE d
        SET UnitPrice     = CASE WHEN m.t = 0 THEN N'$' + CONVERT(nvarchar(40), CAST(d.UnitPrice AS money), 1) ELSE d.UnitPrice END,
            SelectionDate = CASE WHEN m.t = 1 THEN CONVERT(nvarchar(10), CAST(d.SelectionDate AS date), 101) ELSE d.SelectionDate END,
            SelectedBy    = CASE WHEN m.t = 2 THEN UPPER(d.SelectedBy) ELSE d.SelectedBy END,
            IsChangeOrder = CASE WHEN m.t = 3 THEN CASE d.IsChangeOrder WHEN N'1' THEN N'Y' ELSE N'N' END ELSE d.IsChangeOrder END
        OUTPUT N'DesignSelection', inserted.StgRowID, inserted.SelectionID, 'Formatting',
               CASE m.t WHEN 0 THEN N'UnitPrice' WHEN 1 THEN N'SelectionDate' WHEN 2 THEN N'SelectedBy' ELSE N'IsChangeOrder' END,
               N'Inconsistent formatting from source extract', 'Standardized'
        INTO @log
        FROM stg.DesignSelection d
        CROSS APPLY (SELECT CAST(FLOOR(gen.fn_Rand(@Seed, 27002, d.StgRowID) * 4) AS int) AS t) m
        WHERE d.BatchID = @BatchID AND gen.fn_Rand(@Seed, 27001, d.StgRowID) < 0.02;

        INSERT stg.DesignSelection (BatchID, SelectionID, HomeID, SalesID, OptionID, SelectionDate, Quantity, UnitPrice, UnitCost,
                                    SelectedBy, IsChangeOrder, CreatedDate, ModifiedDate)
        OUTPUT N'DesignSelection', inserted.StgRowID, inserted.SelectionID, 'Duplicate', NULL, N'Exact duplicate (record re-sent)', 'Deduplicated'
        INTO @log
        SELECT BatchID, SelectionID, HomeID, SalesID, OptionID, SelectionDate, Quantity, UnitPrice, UnitCost,
               SelectedBy, IsChangeOrder, CreatedDate, ModifiedDate
        FROM stg.DesignSelection
        WHERE StgRowID <= @Max AND gen.fn_Rand(@Seed, 27004, StgRowID) < 0.01;

        DELETE @inv;
        INSERT @inv VALUES (1,'Invalid Value','Quantity',N'Quantity of zero'),(2,'Invalid Value','Quantity',N'Quantity of zero'),
                           (3,'Invalid Value','Quantity',N'Quantity of zero'),(4,'Invalid Value','Quantity',N'Quantity of zero'),
                           (5,'Invalid Value','Quantity',N'Quantity of zero');
        SET @Base = (SELECT MAX(StgRowID) FROM stg.DesignSelection);
        INSERT stg.DesignSelection (BatchID, SelectionID, HomeID, SalesID, OptionID, SelectionDate, Quantity, UnitPrice, UnitCost,
                                    SelectedBy, IsChangeOrder, CreatedDate, ModifiedDate)
        SELECT p.BatchID, CAST(900000000 + i.k AS nvarchar(20)), p.HomeID, p.SalesID, p.OptionID, p.SelectionDate, N'0',
               p.UnitPrice, p.UnitCost, p.SelectedBy, p.IsChangeOrder, p.CreatedDate, p.ModifiedDate
        FROM @inv i JOIN stg.DesignSelection p ON p.StgRowID = 1 + (i.k * 977) % @Max
        ORDER BY i.k;
        INSERT @log
        SELECT N'DesignSelection', d.StgRowID, d.SelectionID, i.IssueType, i.ColumnName, i.Description, 'Rejected'
        FROM stg.DesignSelection d JOIN @inv i ON d.StgRowID = @Base + i.k;

        /* ================== CustomerPayment (cash receipts) ================= */
        SET @Max = (SELECT MAX(StgRowID) FROM stg.CustomerPayment);
        UPDATE p
        SET Amount        = CASE WHEN m.t = 0 THEN N'$' + CONVERT(nvarchar(40), CAST(p.Amount AS money), 1) ELSE p.Amount END,
            PaymentDate   = CASE WHEN m.t = 1 THEN CONVERT(nvarchar(10), CAST(p.PaymentDate AS date), 101) ELSE p.PaymentDate END,
            PaymentStatus = CASE WHEN m.t = 2 THEN UPPER(p.PaymentStatus) ELSE p.PaymentStatus END,
            PaymentMethod = CASE WHEN m.t = 3 THEN LOWER(p.PaymentMethod) ELSE p.PaymentMethod END
        OUTPUT N'CustomerPayment', inserted.StgRowID, inserted.PaymentReference, 'Formatting',
               CASE m.t WHEN 0 THEN N'Amount' WHEN 1 THEN N'PaymentDate' WHEN 2 THEN N'PaymentStatus' ELSE N'PaymentMethod' END,
               N'Inconsistent formatting from source extract', 'Standardized'
        INTO @log
        FROM stg.CustomerPayment p
        CROSS APPLY (SELECT CASE WHEN r.t = 1 AND p.PaymentDate IS NULL THEN 0
                                 WHEN r.t = 3 AND p.PaymentMethod IS NULL THEN 2 ELSE r.t END AS t
                     FROM (SELECT CAST(FLOOR(gen.fn_Rand(@Seed, 23002, p.StgRowID) * 4) AS int) AS t) r) m
        WHERE p.BatchID = @BatchID AND gen.fn_Rand(@Seed, 23001, p.StgRowID) < 0.03;

        INSERT stg.CustomerPayment (BatchID, PaymentID, PaymentReference, SalesID, PaymentTypeID, DueDate, PaymentDate, Amount,
                                    PaymentMethod, PaymentStatus, CreatedDate, ModifiedDate)
        OUTPUT N'CustomerPayment', inserted.StgRowID, inserted.PaymentReference, 'Duplicate', NULL, N'Exact duplicate (record re-sent)', 'Deduplicated'
        INTO @log
        SELECT BatchID, PaymentID, PaymentReference, SalesID, PaymentTypeID, DueDate, PaymentDate, Amount,
               PaymentMethod, PaymentStatus, CreatedDate, ModifiedDate
        FROM stg.CustomerPayment
        WHERE StgRowID <= @Max AND gen.fn_Rand(@Seed, 23004, StgRowID) < 0.015;

        DELETE @inv;
        INSERT @inv VALUES
         (1,'Invalid Value','Amount',N'Negative payment amount'),(2,'Invalid Value','Amount',N'Negative payment amount'),
         (3,'Invalid Value','Amount',N'Negative payment amount'),(4,'Invalid Value','Amount',N'Negative payment amount'),
         (5,'Invalid Value','Amount',N'Negative payment amount'),
         (6,'Orphan Reference','PaymentTypeID',N'Unknown payment type 9'),(7,'Orphan Reference','PaymentTypeID',N'Unknown payment type 9'),
         (8,'Orphan Reference','PaymentTypeID',N'Unknown payment type 9'),
         (9,'Missing Value','SalesID',N'Payment not linked to a contract'),(10,'Missing Value','SalesID',N'Payment not linked to a contract'),
         (11,'Missing Value','SalesID',N'Payment not linked to a contract'),
         (12,'Orphan Reference','SalesID',N'Payment for a contract that does not exist'),(13,'Orphan Reference','SalesID',N'Payment for a contract that does not exist'),
         (14,'Orphan Reference','SalesID',N'Payment for a contract that does not exist'),(15,'Orphan Reference','SalesID',N'Payment for a contract that does not exist');
        SET @Base = (SELECT MAX(StgRowID) FROM stg.CustomerPayment);
        INSERT stg.CustomerPayment (BatchID, PaymentID, PaymentReference, SalesID, PaymentTypeID, DueDate, PaymentDate, Amount,
                                    PaymentMethod, PaymentStatus, CreatedDate, ModifiedDate)
        SELECT p.BatchID, CAST(900000000 + i.k AS nvarchar(20)), N'PMT-INV-' + CAST(i.k AS nvarchar(5)),
               CASE WHEN i.k BETWEEN 9 AND 11 THEN NULL WHEN i.k >= 12 THEN N'99999999' ELSE p.SalesID END,
               CASE WHEN i.k BETWEEN 6 AND 8 THEN N'9' ELSE p.PaymentTypeID END,
               p.DueDate, p.PaymentDate,
               CASE WHEN i.k <= 5 THEN N'-' + p.Amount ELSE p.Amount END,
               p.PaymentMethod, p.PaymentStatus, p.CreatedDate, p.ModifiedDate
        FROM @inv i JOIN stg.CustomerPayment p ON p.StgRowID = 1 + (i.k * 1543) % @Max
        ORDER BY i.k;
        INSERT @log
        SELECT N'CustomerPayment', p.StgRowID, p.PaymentReference, i.IssueType, i.ColumnName, i.Description, 'Rejected'
        FROM stg.CustomerPayment p JOIN @inv i ON p.StgRowID = @Base + i.k;

        /* ======================== Vendor (purchasing) ======================= */
        SET @Max = (SELECT MAX(StgRowID) FROM stg.Vendor);
        UPDATE v
        SET VendorName   = CASE WHEN m.t = 0 THEN N'  ' + v.VendorName + N'  ' ELSE v.VendorName END,
            Phone        = CASE WHEN m.t = 1 THEN REPLACE(REPLACE(v.Phone, N'(', N''), N') ', N'-') ELSE v.Phone END,
            StateCode    = CASE WHEN m.t = 2 THEN LOWER(v.StateCode) ELSE v.StateCode END,
            PaymentTerms = CASE WHEN m.t = 3 THEN UPPER(v.PaymentTerms) ELSE v.PaymentTerms END
        OUTPUT N'Vendor', inserted.StgRowID, inserted.VendorNumber, 'Formatting',
               CASE m.t WHEN 0 THEN N'VendorName' WHEN 1 THEN N'Phone' WHEN 2 THEN N'StateCode' ELSE N'PaymentTerms' END,
               N'Inconsistent formatting from source extract', 'Standardized'
        INTO @log
        FROM stg.Vendor v
        CROSS APPLY (SELECT CAST(FLOOR(gen.fn_Rand(@Seed, 25002, v.StgRowID) * 4) AS int) AS t) m
        WHERE v.BatchID = @BatchID AND gen.fn_Rand(@Seed, 25001, v.StgRowID) < 0.05;

        INSERT stg.Vendor (BatchID, VendorID, VendorNumber, VendorName, PrimaryCostCategoryID, DivisionID, ContactName, Phone, Email,
                           City, StateCode, PaymentTerms, InsuranceExpirationDate, OnboardedDate, IsActive, CreatedDate, ModifiedDate)
        OUTPUT N'Vendor', inserted.StgRowID, inserted.VendorNumber, 'Duplicate', NULL, N'Exact duplicate (record re-sent)', 'Deduplicated'
        INTO @log
        SELECT BatchID, VendorID, VendorNumber, VendorName, PrimaryCostCategoryID, DivisionID, ContactName, Phone, Email,
               City, StateCode, PaymentTerms, InsuranceExpirationDate, OnboardedDate, IsActive, CreatedDate, ModifiedDate
        FROM stg.Vendor
        WHERE StgRowID <= @Max AND gen.fn_Rand(@Seed, 25004, StgRowID) < 0.02;

        /* ==================== PurchaseOrder (purchasing) ==================== */
        SET @Max = (SELECT MAX(StgRowID) FROM stg.PurchaseOrder);
        UPDATE po
        SET POAmount  = CASE WHEN m.t = 0 THEN N'$' + CONVERT(nvarchar(40), CAST(po.POAmount AS money), 1) ELSE po.POAmount END,
            IssueDate = CASE WHEN m.t = 1 THEN CONVERT(nvarchar(10), CAST(po.IssueDate AS date), 101) ELSE po.IssueDate END,
            POStatus  = CASE WHEN m.t = 2 THEN LOWER(po.POStatus) ELSE po.POStatus END
        OUTPUT N'PurchaseOrder', inserted.StgRowID, inserted.PONumber, 'Formatting',
               CASE m.t WHEN 0 THEN N'POAmount' WHEN 1 THEN N'IssueDate' ELSE N'POStatus' END,
               N'Inconsistent formatting from source extract', 'Standardized'
        INTO @log
        FROM stg.PurchaseOrder po
        CROSS APPLY (SELECT CAST(FLOOR(gen.fn_Rand(@Seed, 26002, po.StgRowID) * 3) AS int) AS t) m
        WHERE po.BatchID = @BatchID AND gen.fn_Rand(@Seed, 26001, po.StgRowID) < 0.02;

        INSERT stg.PurchaseOrder (BatchID, POID, PONumber, HomeID, VendorID, CostCategoryID, POType, VarianceReason, IssueDate,
                                  ScheduledStartDate, ScheduledCompletionDate, ActualCompletionDate, POAmount, POStatus, CreatedDate, ModifiedDate)
        OUTPUT N'PurchaseOrder', inserted.StgRowID, inserted.PONumber, 'Duplicate', NULL, N'Exact duplicate (record re-sent)', 'Deduplicated'
        INTO @log
        SELECT BatchID, POID, PONumber, HomeID, VendorID, CostCategoryID, POType, VarianceReason, IssueDate,
               ScheduledStartDate, ScheduledCompletionDate, ActualCompletionDate, POAmount, POStatus, CreatedDate, ModifiedDate
        FROM stg.PurchaseOrder
        WHERE StgRowID <= @Max AND gen.fn_Rand(@Seed, 26004, StgRowID) < 0.01;

        DELETE @inv;
        INSERT @inv VALUES
         (1,'Invalid Value','POAmount',N'PO amount of zero'),(2,'Invalid Value','POAmount',N'PO amount of zero'),
         (3,'Invalid Value','POAmount',N'PO amount of zero'),(4,'Invalid Value','POAmount',N'PO amount of zero'),
         (5,'Orphan Reference','VendorID',N'Unknown vendor'),(6,'Orphan Reference','VendorID',N'Unknown vendor'),(7,'Orphan Reference','VendorID',N'Unknown vendor'),
         (8,'Missing Value','VarianceReason',N'Variance PO without a reason'),(9,'Missing Value','VarianceReason',N'Variance PO without a reason'),
         (10,'Missing Value','VarianceReason',N'Variance PO without a reason');
        SET @Base = (SELECT MAX(StgRowID) FROM stg.PurchaseOrder);
        INSERT stg.PurchaseOrder (BatchID, POID, PONumber, HomeID, VendorID, CostCategoryID, POType, VarianceReason, IssueDate,
                                  ScheduledStartDate, ScheduledCompletionDate, ActualCompletionDate, POAmount, POStatus, CreatedDate, ModifiedDate)
        SELECT p.BatchID, CAST(900000000 + i.k AS nvarchar(20)), N'POINV' + RIGHT(N'0000' + CAST(i.k AS nvarchar(5)), 5), p.HomeID,
               CASE WHEN i.k BETWEEN 5 AND 7 THEN N'99999' ELSE p.VendorID END, p.CostCategoryID,
               CASE WHEN i.k >= 8 THEN N'Variance' ELSE p.POType END,
               CASE WHEN i.k >= 8 THEN NULL ELSE p.VarianceReason END,
               p.IssueDate, p.ScheduledStartDate, p.ScheduledCompletionDate, p.ActualCompletionDate,
               CASE WHEN i.k <= 4 THEN N'0.00' ELSE p.POAmount END, p.POStatus, p.CreatedDate, p.ModifiedDate
        FROM @inv i
        CROSS APPLY (SELECT TOP (1) x.* FROM stg.PurchaseOrder x
                     WHERE x.POType = N'Original' AND x.StgRowID >= 1 + (i.k * 4111) % @Max ORDER BY x.StgRowID) p
        ORDER BY i.k;
        INSERT @log
        SELECT N'PurchaseOrder', p.StgRowID, p.PONumber, i.IssueType, i.ColumnName, i.Description, 'Rejected'
        FROM stg.PurchaseOrder p JOIN @inv i ON p.PONumber = N'POINV' + RIGHT(N'0000' + CAST(i.k AS nvarchar(5)), 5)
        WHERE p.StgRowID > @Base;

        /* =============== ConstructionMilestone (field schedule) ============= */
        UPDATE cm
        SET PlannedDate = CASE WHEN m.t = 0 THEN CONVERT(nvarchar(10), CAST(cm.PlannedDate AS date), 101) ELSE cm.PlannedDate END,
            ActualDate  = CASE WHEN m.t = 1 THEN CONVERT(nvarchar(10), CAST(cm.ActualDate AS date), 112) ELSE cm.ActualDate END
        OUTPUT N'ConstructionMilestone', inserted.StgRowID, inserted.MilestoneID, 'Formatting',
               CASE m.t WHEN 0 THEN N'PlannedDate' ELSE N'ActualDate' END,
               N'Date in US or compact format instead of ISO', 'Standardized'
        INTO @log
        FROM stg.ConstructionMilestone cm
        CROSS APPLY (SELECT CASE WHEN gen.fn_Rand(@Seed, 28002, cm.StgRowID) < 0.5 OR cm.ActualDate IS NULL THEN 0 ELSE 1 END AS t) m
        WHERE cm.BatchID = @BatchID AND gen.fn_Rand(@Seed, 28001, cm.StgRowID) < 0.03;

        INSERT dq.InjectedIssue (BatchID, TableName, StgRowID, BusinessKey, IssueType, ColumnName, Description, ExpectedHandling)
        SELECT @BatchID, TableName, StgRowID, BusinessKey, IssueType, ColumnName, Description, ExpectedHandling FROM @log;

        COMMIT;

        DECLARE @Injected int = (SELECT COUNT(*) FROM @log);
        EXEC etl.usp_EndStep @StepRunID, 'Succeeded', @RowsInserted = @Injected,
             @Message = N'Issues recorded in dq.InjectedIssue';
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        EXEC etl.usp_LogError @BatchID, @StepRunID;
        DECLARE @Err nvarchar(4000) = ERROR_MESSAGE();
        EXEC etl.usp_EndStep @StepRunID, 'Failed', @Message = @Err;
        THROW;
    END CATCH
END;
GO
