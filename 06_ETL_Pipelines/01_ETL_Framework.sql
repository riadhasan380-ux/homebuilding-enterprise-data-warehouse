/* =============================================================================
   Script  : 06_ETL_Pipelines/01_ETL_Framework.sql
   Purpose : Control, logging and data-quality infrastructure used by every
             pipeline step, plus reusable cleansing functions.

   Tables
     etl.SourceTable     which tables are extracted, in what order, with which cleansing view
     etl.Watermark       last committed high-watermark per source table
     etl.BatchRun        one row per pipeline run (Full / Incremental)
     etl.BatchExtract    low/high watermark and row count extracted per table per batch
     etl.StepRun         one row per step with row counts (read/inserted/updated/rejected/...)
     etl.ErrorLog        errors caught by TRY/CATCH blocks
     etl.StateLookup     US state names -> codes (used for standardization)
     dq.ValidationRule   table-specific rules applied on the way into the ODS
     dq.RejectedRecord   rows that failed a rule, with the raw staged record as JSON
     dq.DuplicateRecord  duplicate rows removed and the row that was kept
     dq.InjectedIssue    manifest of the controlled data problems added to staging (for testing)
     audit.DDLEvent      every schema change in the database (DDL trigger)
   ============================================================================= */
USE Homebuilding_Analytics;
GO
SET NOCOUNT ON;
GO

-- The DDL trigger writes to audit.DDLEvent, so remove it before dropping that table.
IF EXISTS (SELECT 1 FROM sys.triggers WHERE name = N'trg_AuditDDL' AND parent_class = 0)
    DROP TRIGGER trg_AuditDDL ON DATABASE;
GO

-- schema-bound functions reference etl.StateLookup and each other; drop them first on a re-run
DROP FUNCTION IF EXISTS etl.fn_ProperCase, etl.fn_StandardizeState, etl.fn_StandardizePhone, etl.fn_ParseDate,
                        etl.fn_ParseMoney, etl.fn_ParseBit, etl.fn_CleanText;
DROP TABLE IF EXISTS etl.StepRun, etl.BatchExtract, etl.ErrorLog, etl.Watermark, dq.RejectedRecord, dq.DuplicateRecord,
                     dq.InjectedIssue, dq.ValidationRule, etl.BatchRun, etl.SourceTable, etl.StateLookup, audit.DDLEvent;
GO

/* ------------------------------ configuration ------------------------------ */
CREATE TABLE etl.SourceTable (
    SourceTableName sysname       NOT NULL CONSTRAINT PK_SourceTable PRIMARY KEY,
    LoadOrder       smallint      NOT NULL CONSTRAINT UQ_SourceTable_LoadOrder UNIQUE,
    WatermarkColumn sysname       NOT NULL CONSTRAINT DF_SourceTable_Watermark DEFAULT (N'ModifiedDate'),
    CleansingView   sysname       NULL,
    IsActive        bit           NOT NULL CONSTRAINT DF_SourceTable_IsActive DEFAULT (1),
    Description     nvarchar(200) NULL
);

-- Load order respects foreign keys: parents before children.
INSERT etl.SourceTable (SourceTableName, LoadOrder, CleansingView, Description) VALUES
 (N'Region',               10, NULL,                              N'Corporate: operating regions'),
 (N'Division',             20, NULL,                              N'Corporate: divisions'),
 (N'CancellationReason',   30, NULL,                              N'Sales: cancellation reason lookup'),
 (N'PaymentType',          40, NULL,                              N'Sales: payment type lookup'),
 (N'CostCategory',         50, NULL,                              N'Construction: cost codes'),
 (N'MilestoneType',        60, NULL,                              N'Construction: schedule milestones'),
 (N'DesignOptionCategory', 70, NULL,                              N'Design studio: option categories'),
 (N'DesignOption',         80, NULL,                              N'Design studio: option catalog'),
 (N'HomeModel',            90, NULL,                              N'Product: floor plans'),
 (N'Community',           100, NULL,                              N'Land: communities'),
 (N'CommunityHomeModel',  110, NULL,                              N'Product: plans offered per community'),
 (N'Employee',            120, NULL,                              N'HR: employees'),
 (N'SalesRepresentative', 130, NULL,                              N'HR: sales rep subtype'),
 (N'Customer',            140, N'vw_Clean_Customer',              N'CRM: buyers'),
 (N'Home',                150, N'vw_Clean_Home',                  N'Land: homes/lots'),
 (N'HomePriceHistory',    160, NULL,                              N'Product: base price history'),
 (N'HomeInventory',       170, NULL,                              N'Land: inventory status history'),
 (N'SalesTransaction',    180, N'vw_Clean_SalesTransaction',      N'Sales: contracts'),
 (N'SalesCancellation',   190, NULL,                              N'Sales: cancellations'),
 (N'DesignSelection',     200, N'vw_Clean_DesignSelection',       N'Design studio: selections'),
 (N'CustomerPayment',     210, N'vw_Clean_CustomerPayment',       N'Sales: customer payments'),
 (N'Vendor',              220, N'vw_Clean_Vendor',                N'Purchasing: vendors'),
 (N'PurchaseOrder',       230, N'vw_Clean_PurchaseOrder',         N'Purchasing: purchase orders'),
 (N'ConstructionCost',    240, NULL,                              N'Construction: job cost ledger'),
 (N'ConstructionMilestone',250, N'vw_Clean_ConstructionMilestone',N'Construction: milestones');

CREATE TABLE etl.Watermark (
    SourceTableName sysname      NOT NULL CONSTRAINT PK_Watermark PRIMARY KEY
                                 CONSTRAINT FK_Watermark_SourceTable REFERENCES etl.SourceTable (SourceTableName),
    LastWatermark   datetime2(3) NOT NULL,
    LastBatchID     int          NULL,
    UpdatedAt       datetime2(3) NOT NULL CONSTRAINT DF_Watermark_UpdatedAt DEFAULT (SYSDATETIME())
);
INSERT etl.Watermark (SourceTableName, LastWatermark) SELECT SourceTableName, '1900-01-01' FROM etl.SourceTable;

CREATE TABLE etl.StateLookup (
    StateCode char(2)      NOT NULL CONSTRAINT PK_StateLookup PRIMARY KEY,
    StateName nvarchar(40) NOT NULL CONSTRAINT UQ_StateLookup_Name UNIQUE
);
INSERT etl.StateLookup VALUES
 ('AL',N'Alabama'),('AK',N'Alaska'),('AZ',N'Arizona'),('AR',N'Arkansas'),('CA',N'California'),('CO',N'Colorado'),('CT',N'Connecticut'),
 ('DE',N'Delaware'),('DC',N'District of Columbia'),('FL',N'Florida'),('GA',N'Georgia'),('HI',N'Hawaii'),('ID',N'Idaho'),('IL',N'Illinois'),
 ('IN',N'Indiana'),('IA',N'Iowa'),('KS',N'Kansas'),('KY',N'Kentucky'),('LA',N'Louisiana'),('ME',N'Maine'),('MD',N'Maryland'),
 ('MA',N'Massachusetts'),('MI',N'Michigan'),('MN',N'Minnesota'),('MS',N'Mississippi'),('MO',N'Missouri'),('MT',N'Montana'),('NE',N'Nebraska'),
 ('NV',N'Nevada'),('NH',N'New Hampshire'),('NJ',N'New Jersey'),('NM',N'New Mexico'),('NY',N'New York'),('NC',N'North Carolina'),
 ('ND',N'North Dakota'),('OH',N'Ohio'),('OK',N'Oklahoma'),('OR',N'Oregon'),('PA',N'Pennsylvania'),('RI',N'Rhode Island'),
 ('SC',N'South Carolina'),('SD',N'South Dakota'),('TN',N'Tennessee'),('TX',N'Texas'),('UT',N'Utah'),('VT',N'Vermont'),('VA',N'Virginia'),
 ('WA',N'Washington'),('WV',N'West Virginia'),('WI',N'Wisconsin'),('WY',N'Wyoming');

/* ------------------------------ run logging -------------------------------- */
CREATE TABLE etl.BatchRun (
    BatchID      int IDENTITY(1,1) NOT NULL CONSTRAINT PK_BatchRun PRIMARY KEY,
    LoadType     varchar(12)    NOT NULL CONSTRAINT CK_BatchRun_LoadType CHECK (LoadType IN ('Full','Incremental')),
    Status       varchar(12)    NOT NULL CONSTRAINT CK_BatchRun_Status CHECK (Status IN ('Running','Succeeded','Failed','Abandoned')),
    StartedAt    datetime2(3)   NOT NULL CONSTRAINT DF_BatchRun_StartedAt DEFAULT (SYSDATETIME()),
    EndedAt      datetime2(3)   NULL,
    Notes        nvarchar(400)  NULL,
    ErrorMessage nvarchar(4000) NULL
);

CREATE TABLE etl.BatchExtract (
    BatchID         int          NOT NULL CONSTRAINT FK_BatchExtract_Batch REFERENCES etl.BatchRun (BatchID),
    SourceTableName sysname      NOT NULL,
    LowWatermark    datetime2(3) NOT NULL,
    HighWatermark   datetime2(3) NOT NULL,
    RowsExtracted   int          NOT NULL,
    ExtractedAt     datetime2(3) NOT NULL CONSTRAINT DF_BatchExtract_ExtractedAt DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_BatchExtract PRIMARY KEY (BatchID, SourceTableName)
);

CREATE TABLE etl.StepRun (
    StepRunID     int IDENTITY(1,1) NOT NULL CONSTRAINT PK_StepRun PRIMARY KEY,
    BatchID       int            NOT NULL CONSTRAINT FK_StepRun_Batch REFERENCES etl.BatchRun (BatchID),
    StepName      varchar(100)   NOT NULL,
    Layer         varchar(20)    NOT NULL CONSTRAINT CK_StepRun_Layer CHECK (Layer IN ('Extract','Data Quality','ODS','DW Dimension','DW Fact','Control')),
    TargetTable   sysname        NULL,
    Status        varchar(12)    NOT NULL CONSTRAINT CK_StepRun_Status CHECK (Status IN ('Running','Succeeded','Failed')),
    StartedAt     datetime2(3)   NOT NULL CONSTRAINT DF_StepRun_StartedAt DEFAULT (SYSDATETIME()),
    EndedAt       datetime2(3)   NULL,
    RowsRead      int NULL, RowsInserted int NULL, RowsUpdated int NULL, RowsDeleted int NULL,
    RowsUnchanged int NULL, RowsRejected int NULL, RowsDuplicate int NULL,
    Message       nvarchar(4000) NULL
);
CREATE INDEX IX_StepRun_Batch ON etl.StepRun (BatchID);

CREATE TABLE etl.ErrorLog (
    ErrorLogID    int IDENTITY(1,1) NOT NULL CONSTRAINT PK_ErrorLog PRIMARY KEY,
    BatchID       int            NULL,
    StepRunID     int            NULL,
    ProcedureName sysname        NULL,
    ErrorNumber   int            NULL,
    ErrorSeverity int            NULL,
    ErrorState    int            NULL,
    ErrorLine     int            NULL,
    ErrorMessage  nvarchar(4000) NULL,
    LoggedAt      datetime2(3)   NOT NULL CONSTRAINT DF_ErrorLog_LoggedAt DEFAULT (SYSDATETIME())
);

/* ------------------------------ data quality ------------------------------- */
CREATE TABLE dq.ValidationRule (
    RuleID        int IDENTITY(1,1) NOT NULL CONSTRAINT PK_ValidationRule PRIMARY KEY,
    TableName     sysname        NOT NULL,
    RuleName      varchar(100)   NOT NULL,
    FailCondition nvarchar(1000) NOT NULL,   -- predicate that identifies a BAD row (evaluated on typed values)
    RejectMessage nvarchar(200)  NOT NULL,
    IsActive      bit            NOT NULL CONSTRAINT DF_ValidationRule_IsActive DEFAULT (1),
    CONSTRAINT UQ_ValidationRule UNIQUE (TableName, RuleName)
);

CREATE TABLE dq.RejectedRecord (
    RejectID     bigint IDENTITY(1,1) NOT NULL CONSTRAINT PK_RejectedRecord PRIMARY KEY,
    BatchID      int            NOT NULL,
    TableName    sysname        NOT NULL,
    StgRowID     int            NOT NULL,
    BusinessKey  nvarchar(200)  NULL,
    RejectReason nvarchar(400)  NOT NULL,
    RawRecord    nvarchar(max)  NULL,       -- the staged row exactly as received, as JSON
    RejectedAt   datetime2(3)   NOT NULL CONSTRAINT DF_RejectedRecord_RejectedAt DEFAULT (SYSDATETIME())
);
CREATE INDEX IX_RejectedRecord_Batch ON dq.RejectedRecord (BatchID, TableName);

CREATE TABLE dq.DuplicateRecord (
    DuplicateID  bigint IDENTITY(1,1) NOT NULL CONSTRAINT PK_DuplicateRecord PRIMARY KEY,
    BatchID      int            NOT NULL,
    TableName    sysname        NOT NULL,
    StgRowID     int            NOT NULL,
    KeptStgRowID int            NOT NULL,
    BusinessKey  nvarchar(200)  NULL,
    LoggedAt     datetime2(3)   NOT NULL CONSTRAINT DF_DuplicateRecord_LoggedAt DEFAULT (SYSDATETIME())
);
CREATE INDEX IX_DuplicateRecord_Batch ON dq.DuplicateRecord (BatchID, TableName, StgRowID);

CREATE TABLE dq.InjectedIssue (
    IssueID          int IDENTITY(1,1) NOT NULL CONSTRAINT PK_InjectedIssue PRIMARY KEY,
    BatchID          int            NOT NULL,
    TableName        sysname        NOT NULL,
    StgRowID         int            NOT NULL,
    BusinessKey      nvarchar(200)  NULL,
    IssueType        varchar(30)    NOT NULL CONSTRAINT CK_InjectedIssue_Type
                                    CHECK (IssueType IN ('Duplicate','Formatting','Missing Value','Invalid Value','Orphan Reference','Conflicting Key')),
    ColumnName       sysname        NULL,
    Description      nvarchar(300)  NOT NULL,
    ExpectedHandling varchar(20)    NOT NULL CONSTRAINT CK_InjectedIssue_Handling CHECK (ExpectedHandling IN ('Standardized','Deduplicated','Rejected')),
    InjectedAt       datetime2(3)   NOT NULL CONSTRAINT DF_InjectedIssue_InjectedAt DEFAULT (SYSDATETIME())
);

/* --------------------------------- audit ----------------------------------- */
CREATE TABLE audit.DDLEvent (
    EventID     int IDENTITY(1,1) NOT NULL CONSTRAINT PK_DDLEvent PRIMARY KEY,
    EventTime   datetime2(3)   NOT NULL CONSTRAINT DF_DDLEvent_EventTime DEFAULT (SYSDATETIME()),
    EventType   nvarchar(100)  NULL,
    SchemaName  sysname        NULL,
    ObjectName  sysname        NULL,
    ObjectType  nvarchar(60)   NULL,
    LoginName   nvarchar(128)  NULL,
    CommandText nvarchar(max)  NULL
);
GO

CREATE OR ALTER TRIGGER trg_AuditDDL ON DATABASE
FOR DDL_DATABASE_LEVEL_EVENTS
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @e xml = EVENTDATA();
    INSERT audit.DDLEvent (EventType, SchemaName, ObjectName, ObjectType, LoginName, CommandText)
    VALUES (@e.value('(/EVENT_INSTANCE/EventType)[1]',  'nvarchar(100)'),
            @e.value('(/EVENT_INSTANCE/SchemaName)[1]', 'sysname'),
            @e.value('(/EVENT_INSTANCE/ObjectName)[1]', 'sysname'),
            @e.value('(/EVENT_INSTANCE/ObjectType)[1]', 'nvarchar(60)'),
            @e.value('(/EVENT_INSTANCE/LoginName)[1]',  'nvarchar(128)'),
            @e.value('(/EVENT_INSTANCE/TSQLCommand/CommandText)[1]', 'nvarchar(max)'));
END;
GO

/* ---------------------------- logging procedures --------------------------- */
CREATE OR ALTER PROCEDURE etl.usp_StartStep
    @BatchID int, @StepName varchar(100), @Layer varchar(20), @TargetTable sysname = NULL, @StepRunID int OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    INSERT etl.StepRun (BatchID, StepName, Layer, TargetTable, Status)
    VALUES (@BatchID, @StepName, @Layer, @TargetTable, 'Running');
    SET @StepRunID = SCOPE_IDENTITY();
END;
GO

CREATE OR ALTER PROCEDURE etl.usp_EndStep
    @StepRunID int, @Status varchar(12),
    @RowsRead int = NULL, @RowsInserted int = NULL, @RowsUpdated int = NULL, @RowsDeleted int = NULL,
    @RowsUnchanged int = NULL, @RowsRejected int = NULL, @RowsDuplicate int = NULL, @Message nvarchar(4000) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE etl.StepRun
    SET Status = @Status, EndedAt = SYSDATETIME(),
        RowsRead = @RowsRead, RowsInserted = @RowsInserted, RowsUpdated = @RowsUpdated, RowsDeleted = @RowsDeleted,
        RowsUnchanged = @RowsUnchanged, RowsRejected = @RowsRejected, RowsDuplicate = @RowsDuplicate, Message = @Message
    WHERE StepRunID = @StepRunID;
END;
GO

/* Call from inside a CATCH block: ERROR_*() functions still see the caught error. */
CREATE OR ALTER PROCEDURE etl.usp_LogError
    @BatchID int = NULL, @StepRunID int = NULL
AS
BEGIN
    SET NOCOUNT ON;
    INSERT etl.ErrorLog (BatchID, StepRunID, ProcedureName, ErrorNumber, ErrorSeverity, ErrorState, ErrorLine, ErrorMessage)
    VALUES (@BatchID, @StepRunID, ERROR_PROCEDURE(), ERROR_NUMBER(), ERROR_SEVERITY(), ERROR_STATE(), ERROR_LINE(), ERROR_MESSAGE());
END;
GO

/* --------------------------- cleansing functions --------------------------- */
-- Trim, collapse repeated spaces, and treat empty strings as NULL.
CREATE OR ALTER FUNCTION etl.fn_CleanText (@s nvarchar(4000))
RETURNS nvarchar(4000)
WITH SCHEMABINDING
AS
BEGIN
    RETURN NULLIF(LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(@s, CHAR(9), N' '), CHAR(10), N' '), N' ', N' ' + NCHAR(7)),
                                              NCHAR(7) + N' ', N''), NCHAR(7), N''))), N'');
END;
GO

-- Single-word names: "  SMITH " -> "Smith"
CREATE OR ALTER FUNCTION etl.fn_ProperCase (@s nvarchar(100))
RETURNS nvarchar(100)
WITH SCHEMABINDING
AS
BEGIN
    DECLARE @c nvarchar(100) = etl.fn_CleanText(@s);
    RETURN UPPER(LEFT(@c, 1)) + LOWER(SUBSTRING(@c, 2, 100));
END;
GO

-- Any of 5125550147 / 512.555.0147 / 512-555-0147 / +1 (512) 555-0147 -> (512) 555-0147.
-- Values that can't be read as a 10-digit number pass through unchanged so a rule can flag them.
CREATE OR ALTER FUNCTION etl.fn_StandardizePhone (@s nvarchar(50))
RETURNS nvarchar(50)
WITH SCHEMABINDING
AS
BEGIN
    DECLARE @d nvarchar(50) = REPLACE(TRANSLATE(ISNULL(@s, N''), N'()-.+/', N'      '), N' ', N'');
    IF LEN(@d) = 11 AND LEFT(@d, 1) = N'1' SET @d = SUBSTRING(@d, 2, 10);
    RETURN CASE WHEN @s IS NULL OR LTRIM(@s) = N'' THEN NULL
                WHEN LEN(@d) = 10 AND @d NOT LIKE N'%[^0-9]%'
                     THEN N'(' + LEFT(@d, 3) + N') ' + SUBSTRING(@d, 4, 3) + N'-' + RIGHT(@d, 4)
                ELSE @s END;
END;
GO

-- "tx", " TX ", "Texas" -> "TX"
CREATE OR ALTER FUNCTION etl.fn_StandardizeState (@s nvarchar(50))
RETURNS nvarchar(50)
WITH SCHEMABINDING
AS
BEGIN
    DECLARE @c nvarchar(50) = UPPER(etl.fn_CleanText(@s));
    RETURN CASE WHEN LEN(@c) = 2 THEN @c
                ELSE ISNULL((SELECT sl.StateCode FROM etl.StateLookup sl WHERE UPPER(sl.StateName) = @c), @c) END;
END;
GO

-- ISO (2024-03-15), US (03/15/2024) or compact (20240315) -> date
CREATE OR ALTER FUNCTION etl.fn_ParseDate (@s nvarchar(40))
RETURNS date
WITH SCHEMABINDING
AS
BEGIN
    DECLARE @c nvarchar(40) = LTRIM(RTRIM(@s));
    RETURN COALESCE(TRY_CONVERT(date, @c, 23), TRY_CONVERT(date, @c, 101), TRY_CONVERT(date, @c, 112), TRY_CONVERT(date, @c, 121));
END;
GO

-- "$412,500.00" -> 412500.00
CREATE OR ALTER FUNCTION etl.fn_ParseMoney (@s nvarchar(40))
RETURNS decimal(18,2)
WITH SCHEMABINDING
AS
BEGIN
    RETURN TRY_CONVERT(decimal(18,2), REPLACE(REPLACE(REPLACE(LTRIM(RTRIM(@s)), N'$', N''), N',', N''), N' ', N''));
END;
GO

-- Y/N, Yes/No, True/False, 1/0 -> bit
CREATE OR ALTER FUNCTION etl.fn_ParseBit (@s nvarchar(10))
RETURNS bit
WITH SCHEMABINDING
AS
BEGIN
    RETURN CASE UPPER(LTRIM(RTRIM(@s))) WHEN N'1' THEN 1 WHEN N'Y' THEN 1 WHEN N'YES' THEN 1 WHEN N'TRUE' THEN 1 WHEN N'T' THEN 1
                                        WHEN N'0' THEN 0 WHEN N'N' THEN 0 WHEN N'NO'  THEN 0 WHEN N'FALSE' THEN 0 WHEN N'F' THEN 0 END;
END;
GO

SELECT N'  hello   world ' AS Raw, etl.fn_CleanText(N'  hello   world ') AS CleanText,
       etl.fn_ProperCase(N'  SMITH ') AS ProperCase, etl.fn_StandardizePhone(N'512.555.0147') AS Phone,
       etl.fn_StandardizeState(N'texas') AS StateCode, etl.fn_ParseDate(N'03/15/2024') AS ParsedDate,
       etl.fn_ParseMoney(N'$412,500.00') AS ParsedMoney, etl.fn_ParseBit(N'Y') AS ParsedBit;
GO
