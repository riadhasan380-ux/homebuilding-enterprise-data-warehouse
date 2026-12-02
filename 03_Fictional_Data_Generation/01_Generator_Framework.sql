/* =============================================================================
   Script  : 03_Fictional_Data_Generation/01_Generator_Framework.sql
   Purpose : Framework for REPRODUCIBLE synthetic data generation (pure T-SQL).

   How reproducibility works
   -------------------------
   Every "random" number is a pure function of (Seed, Stream, Key):
        gen.fn_Rand(@Seed, @Stream, @Key) = first 4 bytes of SHA2_256('Seed:Stream:Key') / 2^32
   * Seed   : one project-wide integer stored in gen.Config (default 20261201)
   * Stream : a constant per attribute being generated (e.g. 6105 = "spec home decision")
   * Key    : the business entity's id (HomeID, CommunityID, ...)
   The same seed always produces byte-for-byte identical data, on any machine and
   any run order; a different seed produces a different but statistically similar
   company.  No RAND()/NEWID() is used anywhere in the generator.

   Contents
   --------
     gen.Config, gen.Numbers, gen.GenerationLog
     gen.fn_Rand, gen.fn_RandNormal, gen.fn_RandBetween
     gen.MarketAnchor -> gen.MarketMonth  (macro scenario, interpolated monthly)
     gen.Seasonality, gen.DivisionProfile, gen.DivisionCity
     Word lists: first/last names, streets, community and vendor name parts

   NOTE: macro "market" values (price index, mortgage rates, cancellation rates...)
   are FICTIONAL SCENARIO ASSUMPTIONS loosely shaped like the 2020-2026 U.S.
   housing cycle. They are not real statistics.
   ============================================================================= */
USE Homebuilding_Analytics;
GO
SET NOCOUNT ON;
GO

-- fn_RandNormal / fn_RandBetween are schema-bound to fn_Rand, so drop dependents first on a re-run
DROP FUNCTION IF EXISTS gen.fn_RandNormal, gen.fn_RandBetween, gen.tvf_Rand8, gen.fn_Rand;
DROP TABLE IF EXISTS gen.Config, gen.Numbers, gen.GenerationLog, gen.MarketAnchor, gen.MarketMonth,
                     gen.Seasonality, gen.DivisionCity, gen.DivisionProfile, gen.FirstName, gen.LastName,
                     gen.StreetName, gen.CommunityWordA, gen.CommunityWordB, gen.VendorPrefix, gen.VendorTradeWord,
                     gen.SeriesProfile;
GO

/* ------------------------------ Configuration ------------------------------ */
CREATE TABLE gen.Config (
    ConfigKey   varchar(40)   NOT NULL CONSTRAINT PK_GenConfig PRIMARY KEY,
    ConfigValue nvarchar(100) NOT NULL,
    Description nvarchar(300) NOT NULL
);
INSERT gen.Config VALUES
 ('Seed',          N'20261201',   N'Project-wide random seed. Change it to generate a different (but statistically similar) company.'),
 ('DataStartDate', N'2020-01-01', N'First month of sales history.'),
 ('DataEndDate',   N'2026-11-30', N'As-of date of the generated source snapshot (data is "current" through this date).'),
 ('CompanyName',   N'Havenmark Homes, Inc.', N'Fictional company name. Any resemblance to a real company is coincidental.');

CREATE TABLE gen.GenerationLog (
    LogID        int IDENTITY(1,1) CONSTRAINT PK_GenerationLog PRIMARY KEY,
    StepName     varchar(80)  NOT NULL,
    TargetTable  varchar(80)  NULL,
    RowsAffected int          NULL,
    StartedAt    datetime2(3) NOT NULL,
    EndedAt      datetime2(3) NOT NULL CONSTRAINT DF_GenerationLog_EndedAt DEFAULT (SYSDATETIME())
);

/* Tally table 0..99,999 (set-based row generation without loops) */
CREATE TABLE gen.Numbers (n int NOT NULL CONSTRAINT PK_GenNumbers PRIMARY KEY);
;WITH d AS (SELECT v FROM (VALUES (0),(1),(2),(3),(4),(5),(6),(7),(8),(9)) x(v))
INSERT gen.Numbers (n)
SELECT a.v + 10*b.v + 100*c.v + 1000*e.v + 10000*f.v
FROM d a CROSS JOIN d b CROSS JOIN d c CROSS JOIN d e CROSS JOIN d f;
GO

/* --------------------------- Random functions ------------------------------ */
CREATE OR ALTER FUNCTION gen.fn_Rand (@Seed int, @Stream int, @Key bigint)
RETURNS float
WITH SCHEMABINDING
AS
BEGIN
    /* Deterministic uniform value in [0, 1) */
    RETURN CAST(CAST(CAST(HASHBYTES('SHA2_256', CONCAT(@Seed, ':', @Stream, ':', @Key)) AS binary(4)) AS bigint) AS float)
           / 4294967296.0E0;
END;
GO

CREATE OR ALTER FUNCTION gen.fn_RandNormal (@Seed int, @Stream int, @Key bigint)
RETURNS float
WITH SCHEMABINDING
AS
BEGIN
    /* Approximately standard-normal (mean 0, sd 1) via the Irwin-Hall sum of four
       uniforms.  Bounded to about +/-3.46 sd, which avoids absurd outliers. */
    RETURN ( gen.fn_Rand(@Seed, @Stream, @Key)          + gen.fn_Rand(@Seed, @Stream + 7919,  @Key)
           + gen.fn_Rand(@Seed, @Stream + 15887, @Key)  + gen.fn_Rand(@Seed, @Stream + 23869, @Key) - 2.0E0 )
           / 0.5773502691896258E0;
END;
GO

/* Eight independent uniforms from ONE hash. Scalar fn_Rand costs ~10 microseconds
   per call (mostly HASHBYTES), so steps that need several random values per row
   use this inline TVF instead: CROSS APPLY gen.tvf_Rand8(@Seed, <stream>, <key>). */
CREATE OR ALTER FUNCTION gen.tvf_Rand8 (@Seed int, @Stream int, @Key bigint)
RETURNS TABLE
WITH SCHEMABINDING
AS
RETURN
    SELECT CAST(CAST(SUBSTRING(h.H,  1, 4) AS bigint) AS float) / 4294967296.0E0 AS U1,
           CAST(CAST(SUBSTRING(h.H,  5, 4) AS bigint) AS float) / 4294967296.0E0 AS U2,
           CAST(CAST(SUBSTRING(h.H,  9, 4) AS bigint) AS float) / 4294967296.0E0 AS U3,
           CAST(CAST(SUBSTRING(h.H, 13, 4) AS bigint) AS float) / 4294967296.0E0 AS U4,
           CAST(CAST(SUBSTRING(h.H, 17, 4) AS bigint) AS float) / 4294967296.0E0 AS U5,
           CAST(CAST(SUBSTRING(h.H, 21, 4) AS bigint) AS float) / 4294967296.0E0 AS U6,
           CAST(CAST(SUBSTRING(h.H, 25, 4) AS bigint) AS float) / 4294967296.0E0 AS U7,
           CAST(CAST(SUBSTRING(h.H, 29, 4) AS bigint) AS float) / 4294967296.0E0 AS U8
    FROM (SELECT HASHBYTES('SHA2_256', CONCAT(@Seed, ':', @Stream, ':', @Key)) AS H) AS h;
GO

CREATE OR ALTER FUNCTION gen.fn_RandBetween (@Seed int, @Stream int, @Key bigint, @Min int, @Max int)
RETURNS int
WITH SCHEMABINDING
AS
BEGIN
    /* Deterministic integer uniformly distributed in [@Min, @Max] */
    RETURN @Min + CAST(FLOOR(gen.fn_Rand(@Seed, @Stream, @Key) * (@Max - @Min + 1)) AS int);
END;
GO

/* ----------------------- Macro market scenario ----------------------------- */
CREATE TABLE gen.MarketAnchor (
    Metric     varchar(30)   NOT NULL,
    AnchorDate date          NOT NULL,
    Value      decimal(10,4) NOT NULL,
    CONSTRAINT PK_MarketAnchor PRIMARY KEY (Metric, AnchorDate)
);
INSERT gen.MarketAnchor (Metric, AnchorDate, Value) VALUES
 -- Home price index (Jan-2020 = 1.00): boom 2020-22, plateau/dip 2023, modest growth after
 ('PriceIndex','2018-01-01',0.94),('PriceIndex','2019-01-01',0.97),('PriceIndex','2020-01-01',1.00),('PriceIndex','2020-07-01',1.02),
 ('PriceIndex','2021-01-01',1.07),('PriceIndex','2021-07-01',1.17),('PriceIndex','2022-01-01',1.27),('PriceIndex','2022-06-01',1.38),
 ('PriceIndex','2022-12-01',1.36),('PriceIndex','2023-06-01',1.33),('PriceIndex','2023-12-01',1.34),('PriceIndex','2024-06-01',1.36),
 ('PriceIndex','2024-12-01',1.37),('PriceIndex','2025-06-01',1.39),('PriceIndex','2025-12-01',1.40),('PriceIndex','2026-06-01',1.42),
 ('PriceIndex','2026-12-01',1.43),('PriceIndex','2027-12-01',1.46),
 -- Buyer demand index (1.00 = normal): COVID dip, 2020-21 surge, late-2022 rate shock, recovery
 ('SalesIndex','2018-01-01',0.95),('SalesIndex','2020-01-01',1.00),('SalesIndex','2020-03-01',0.95),('SalesIndex','2020-04-01',0.55),
 ('SalesIndex','2020-05-01',0.80),('SalesIndex','2020-07-01',1.30),('SalesIndex','2021-01-01',1.35),('SalesIndex','2021-06-01',1.25),
 ('SalesIndex','2022-01-01',1.20),('SalesIndex','2022-05-01',1.00),('SalesIndex','2022-09-01',0.62),('SalesIndex','2022-12-01',0.60),
 ('SalesIndex','2023-03-01',0.90),('SalesIndex','2023-08-01',0.88),('SalesIndex','2023-11-01',0.75),('SalesIndex','2024-03-01',1.00),
 ('SalesIndex','2024-12-01',0.95),('SalesIndex','2025-06-01',0.98),('SalesIndex','2025-12-01',0.97),('SalesIndex','2026-06-01',1.02),
 ('SalesIndex','2026-12-01',1.00),('SalesIndex','2027-12-01',1.00),
 -- Base probability that a new contract eventually cancels
 ('CancelRate','2018-01-01',0.10),('CancelRate','2020-01-01',0.10),('CancelRate','2020-04-01',0.16),('CancelRate','2020-07-01',0.08),
 ('CancelRate','2021-01-01',0.06),('CancelRate','2021-12-01',0.07),('CancelRate','2022-04-01',0.11),('CancelRate','2022-08-01',0.24),
 ('CancelRate','2022-11-01',0.26),('CancelRate','2023-03-01',0.15),('CancelRate','2023-09-01',0.12),('CancelRate','2024-06-01',0.10),
 ('CancelRate','2025-06-01',0.10),('CancelRate','2026-06-01',0.09),('CancelRate','2027-12-01',0.09),
 -- Average incentive (discount) as % of gross price
 ('IncentivePct','2018-01-01',0.020),('IncentivePct','2020-01-01',0.020),('IncentivePct','2020-06-01',0.025),('IncentivePct','2021-01-01',0.008),
 ('IncentivePct','2021-12-01',0.004),('IncentivePct','2022-05-01',0.010),('IncentivePct','2022-10-01',0.045),('IncentivePct','2023-03-01',0.060),
 ('IncentivePct','2023-10-01',0.065),('IncentivePct','2024-06-01',0.050),('IncentivePct','2025-06-01',0.042),('IncentivePct','2026-06-01',0.038),
 ('IncentivePct','2027-12-01',0.035),
 -- Construction cost index (Jan-2020 = 1.00) incl. the 2021 lumber spike
 ('CostIndex','2018-01-01',0.95),('CostIndex','2020-01-01',1.00),('CostIndex','2020-08-01',1.04),('CostIndex','2021-03-01',1.15),
 ('CostIndex','2021-06-01',1.24),('CostIndex','2021-09-01',1.18),('CostIndex','2022-03-01',1.25),('CostIndex','2022-08-01',1.27),
 ('CostIndex','2023-03-01',1.22),('CostIndex','2023-12-01',1.23),('CostIndex','2024-12-01',1.26),('CostIndex','2025-12-01',1.29),
 ('CostIndex','2026-12-01',1.32),('CostIndex','2027-12-01',1.34),
 -- Supply-chain / labor pressure on construction schedules (1.00 = normal)
 ('CycleTimeFactor','2018-01-01',1.00),('CycleTimeFactor','2020-01-01',1.00),('CycleTimeFactor','2020-09-01',1.10),
 ('CycleTimeFactor','2021-06-01',1.35),('CycleTimeFactor','2022-03-01',1.45),('CycleTimeFactor','2022-09-01',1.35),
 ('CycleTimeFactor','2023-06-01',1.15),('CycleTimeFactor','2024-01-01',1.05),('CycleTimeFactor','2024-12-01',1.00),
 ('CycleTimeFactor','2027-12-01',1.00),
 -- Share of starts the builder begins as spec (no buyer yet)
 ('SpecShare','2018-01-01',0.30),('SpecShare','2020-01-01',0.30),('SpecShare','2021-01-01',0.25),('SpecShare','2022-01-01',0.35),
 ('SpecShare','2022-09-01',0.45),('SpecShare','2023-06-01',0.55),('SpecShare','2024-06-01',0.55),('SpecShare','2025-06-01',0.50),
 ('SpecShare','2026-06-01',0.48),('SpecShare','2027-12-01',0.45),
 -- 30-year mortgage rate scenario (%), used for context in analytics
 ('MortgageRate','2018-01-01',4.00),('MortgageRate','2019-01-01',4.40),('MortgageRate','2019-12-01',3.70),('MortgageRate','2020-12-01',2.70),
 ('MortgageRate','2021-12-01',3.10),('MortgageRate','2022-06-01',5.50),('MortgageRate','2022-10-01',6.90),('MortgageRate','2023-10-01',7.60),
 ('MortgageRate','2024-06-01',6.90),('MortgageRate','2024-09-01',6.10),('MortgageRate','2025-01-01',6.90),('MortgageRate','2025-09-01',6.30),
 ('MortgageRate','2026-06-01',6.10),('MortgageRate','2026-12-01',6.00),('MortgageRate','2027-12-01',5.90);

CREATE TABLE gen.MarketMonth (
    MonthStart      date  NOT NULL CONSTRAINT PK_MarketMonth PRIMARY KEY,
    PriceIndex      float NOT NULL,
    SalesIndex      float NOT NULL,
    CancelRate      float NOT NULL,
    IncentivePct    float NOT NULL,
    CostIndex       float NOT NULL,
    CycleTimeFactor float NOT NULL,
    SpecShare       float NOT NULL,
    MortgageRate    float NOT NULL
);

/* Linear interpolation between anchors for every month Jan-2018 .. Dec-2027 */
;WITH months AS (SELECT DATEADD(MONTH, n, CAST('2018-01-01' AS date)) AS MonthStart FROM gen.Numbers WHERE n < 120),
metrics AS (SELECT DISTINCT Metric FROM gen.MarketAnchor),
v AS (
    SELECT m.MonthStart, x.Metric,
           CASE WHEN nx.AnchorDate IS NULL OR nx.AnchorDate = pv.AnchorDate THEN CAST(pv.Value AS float)
                ELSE CAST(pv.Value AS float) + CAST(nx.Value - pv.Value AS float)
                     * DATEDIFF(DAY, pv.AnchorDate, m.MonthStart) / DATEDIFF(DAY, pv.AnchorDate, nx.AnchorDate) END AS Value
    FROM months m CROSS JOIN metrics x
    OUTER APPLY (SELECT TOP (1) a.AnchorDate, a.Value FROM gen.MarketAnchor a
                 WHERE a.Metric = x.Metric AND a.AnchorDate <= m.MonthStart ORDER BY a.AnchorDate DESC) pv
    OUTER APPLY (SELECT TOP (1) a.AnchorDate, a.Value FROM gen.MarketAnchor a
                 WHERE a.Metric = x.Metric AND a.AnchorDate >= m.MonthStart ORDER BY a.AnchorDate ASC) nx
)
INSERT gen.MarketMonth
SELECT MonthStart,
       MAX(CASE WHEN Metric = 'PriceIndex'      THEN Value END),
       MAX(CASE WHEN Metric = 'SalesIndex'      THEN Value END),
       MAX(CASE WHEN Metric = 'CancelRate'      THEN Value END),
       MAX(CASE WHEN Metric = 'IncentivePct'    THEN Value END),
       MAX(CASE WHEN Metric = 'CostIndex'       THEN Value END),
       MAX(CASE WHEN Metric = 'CycleTimeFactor' THEN Value END),
       MAX(CASE WHEN Metric = 'SpecShare'       THEN Value END),
       MAX(CASE WHEN Metric = 'MortgageRate'    THEN Value END)
FROM v GROUP BY MonthStart;

/* Spring selling season seasonality (multiplier on buyer demand) */
CREATE TABLE gen.Seasonality (MonthNo tinyint NOT NULL CONSTRAINT PK_Seasonality PRIMARY KEY, SalesFactor float NOT NULL);
INSERT gen.Seasonality VALUES (1,0.85),(2,1.00),(3,1.18),(4,1.22),(5,1.15),(6,1.05),(7,1.00),(8,0.95),(9,0.92),(10,0.92),(11,0.80),(12,0.70);
GO

/* ------------------------- Division profiles ------------------------------- */
CREATE TABLE gen.DivisionProfile (
    DivisionID        smallint     NOT NULL CONSTRAINT PK_DivisionProfile PRIMARY KEY,
    DivisionCode      char(3)      NOT NULL,
    DivisionName      nvarchar(60) NOT NULL,
    RegionID          tinyint      NOT NULL,
    MarketCity        nvarchar(50) NOT NULL,
    StateCode         char(2)      NOT NULL,
    TimeZone          varchar(30)  NOT NULL,
    EstablishedDate   date         NOT NULL,
    PriceIndex        float        NOT NULL,   -- regional price level vs. national
    CostIndex         float        NOT NULL,   -- regional construction cost level
    LotCostBase       int          NOT NULL,   -- typical finished-lot cost (Jan-2020 $)
    PermitCostBase    int          NOT NULL,   -- typical permits & fees per home
    BuildDaysBase     int          NOT NULL,   -- standard build schedule (days) for a 2,400 sf Classic home
    WinterRisk        float        NOT NULL,   -- extra delay probability Dec-Feb
    StormRisk         float        NOT NULL,   -- extra delay probability Jun-Oct (rain/hurricane/monsoon)
    DemandFactor      float        NOT NULL,   -- relative buyer demand
    SeasonalAmplitude float        NOT NULL,   -- 1 = full spring seasonality, 0.5 = milder (FL/AZ)
    CommunityCount    tinyint      NOT NULL,
    AreaCode          char(3)      NOT NULL
);
INSERT gen.DivisionProfile VALUES
 ( 1,'HOU',N'Houston',1,N'Houston','TX','Central','2008-03-01',0.95,0.95, 55000,11000,150,0.00,0.10,1.15,0.9,7,'281'),
 ( 2,'DFW',N'Dallas-Fort Worth',1,N'Dallas','TX','Central','2009-06-01',1.08,1.00, 70000,13000,155,0.03,0.04,1.15,1.0,8,'972'),
 ( 3,'AUS',N'Austin',1,N'Austin','TX','Central','2011-02-01',1.22,1.03, 85000,14000,155,0.01,0.03,1.10,1.0,6,'512'),
 ( 4,'SAT',N'San Antonio',1,N'San Antonio','TX','Central','2013-09-01',0.86,0.94, 50000,10000,150,0.01,0.03,1.00,1.0,6,'210'),
 ( 5,'ATL',N'Atlanta',2,N'Atlanta','GA','Eastern','2010-05-01',1.02,0.98, 65000,12000,160,0.02,0.05,1.05,1.0,7,'770'),
 ( 6,'CLT',N'Charlotte',2,N'Charlotte','NC','Eastern','2012-04-01',1.04,0.99, 68000,12000,160,0.03,0.05,1.05,1.0,6,'704'),
 ( 7,'RDU',N'Raleigh',2,N'Raleigh','NC','Eastern','2014-01-01',1.10,1.00, 72000,12500,160,0.03,0.05,1.05,1.0,6,'919'),
 ( 8,'BNA',N'Nashville',2,N'Nashville','TN','Central','2015-07-01',1.15,1.02, 80000,13000,160,0.04,0.04,1.05,1.0,6,'615'),
 ( 9,'TPA',N'Tampa',3,N'Tampa','FL','Eastern','2012-10-01',1.08,1.01, 75000,15000,150,0.00,0.12,1.10,0.5,6,'813'),
 (10,'MCO',N'Orlando',3,N'Orlando','FL','Eastern','2013-03-01',1.05,1.00, 72000,15000,150,0.00,0.11,1.05,0.5,6,'407'),
 (11,'JAX',N'Jacksonville',3,N'Jacksonville','FL','Eastern','2016-08-01',0.93,0.96, 58000,13000,150,0.00,0.10,1.00,0.5,6,'904'),
 (12,'SRQ',N'Sarasota',3,N'Sarasota','FL','Eastern','2018-02-01',1.18,1.04, 90000,16000,155,0.00,0.12,0.95,0.5,5,'941'),
 (13,'DEN',N'Denver',4,N'Denver','CO','Mountain','2011-09-01',1.32,1.10,110000,22000,175,0.10,0.02,1.00,1.0,6,'303'),
 (14,'PHX',N'Phoenix',4,N'Phoenix','AZ','Mountain','2010-11-01',1.12,1.00, 80000,14000,150,0.00,0.03,1.10,0.5,7,'480'),
 (15,'SLC',N'Salt Lake City',4,N'Salt Lake City','UT','Mountain','2015-04-01',1.28,1.08,100000,18000,175,0.12,0.01,1.00,1.0,5,'801'),
 (16,'BOI',N'Boise',4,N'Boise','ID','Mountain','2017-05-01',1.10,1.04, 75000,15000,170,0.10,0.01,1.05,1.0,5,'208'),
 (17,'IND',N'Indianapolis',5,N'Indianapolis','IN','Eastern','2012-06-01',0.84,0.95, 45000, 9000,165,0.10,0.03,0.90,1.0,6,'317'),
 (18,'CMH',N'Columbus',5,N'Columbus','OH','Eastern','2014-09-01',0.90,0.97, 50000,10000,165,0.10,0.03,0.95,1.0,6,'614'),
 (19,'MCI',N'Kansas City',5,N'Kansas City','MO','Central','2016-03-01',0.88,0.96, 48000,10000,165,0.09,0.03,0.90,1.0,5,'816'),
 (20,'OKC',N'Oklahoma City',5,N'Oklahoma City','OK','Central','2018-09-01',0.78,0.92, 38000, 8000,155,0.06,0.05,0.85,1.0,5,'405');

CREATE TABLE gen.DivisionCity (
    DivisionID smallint     NOT NULL,
    CitySeq    tinyint      NOT NULL,
    CityName   nvarchar(50) NOT NULL,
    StateCode  char(2)      NOT NULL,
    ZipPrefix  char(3)      NOT NULL,
    CONSTRAINT PK_DivisionCity PRIMARY KEY (DivisionID, CitySeq)
);
INSERT gen.DivisionCity VALUES
 (1,1,N'Katy','TX','774'),(1,2,N'Cypress','TX','774'),(1,3,N'Pearland','TX','775'),(1,4,N'Conroe','TX','773'),
 (2,1,N'Frisco','TX','750'),(2,2,N'McKinney','TX','750'),(2,3,N'Prosper','TX','750'),(2,4,N'Fort Worth','TX','761'),
 (3,1,N'Round Rock','TX','786'),(3,2,N'Georgetown','TX','786'),(3,3,N'Leander','TX','786'),(3,4,N'Kyle','TX','786'),
 (4,1,N'New Braunfels','TX','781'),(4,2,N'Boerne','TX','780'),(4,3,N'Schertz','TX','781'),(4,4,N'San Antonio','TX','782'),
 (5,1,N'Alpharetta','GA','300'),(5,2,N'Cumming','GA','300'),(5,3,N'Canton','GA','301'),(5,4,N'McDonough','GA','302'),
 (6,1,N'Huntersville','NC','280'),(6,2,N'Concord','NC','280'),(6,3,N'Mooresville','NC','281'),(6,4,N'Matthews','NC','281'),
 (7,1,N'Cary','NC','275'),(7,2,N'Apex','NC','275'),(7,3,N'Wake Forest','NC','275'),(7,4,N'Holly Springs','NC','275'),
 (8,1,N'Franklin','TN','370'),(8,2,N'Murfreesboro','TN','371'),(8,3,N'Spring Hill','TN','371'),(8,4,N'Gallatin','TN','370'),
 (9,1,N'Riverview','FL','335'),(9,2,N'Wesley Chapel','FL','335'),(9,3,N'Lutz','FL','335'),(9,4,N'Brandon','FL','335'),
 (10,1,N'Winter Garden','FL','347'),(10,2,N'Clermont','FL','347'),(10,3,N'St. Cloud','FL','347'),(10,4,N'Sanford','FL','327'),
 (11,1,N'St. Johns','FL','320'),(11,2,N'Ponte Vedra','FL','320'),(11,3,N'Yulee','FL','320'),(11,4,N'Orange Park','FL','320'),
 (12,1,N'Lakewood Ranch','FL','342'),(12,2,N'Venice','FL','342'),(12,3,N'North Port','FL','342'),(12,4,N'Bradenton','FL','342'),
 (13,1,N'Aurora','CO','800'),(13,2,N'Castle Rock','CO','801'),(13,3,N'Erie','CO','805'),(13,4,N'Parker','CO','801'),
 (14,1,N'Gilbert','AZ','852'),(14,2,N'Queen Creek','AZ','851'),(14,3,N'Buckeye','AZ','853'),(14,4,N'Peoria','AZ','853'),
 (15,1,N'Lehi','UT','840'),(15,2,N'Herriman','UT','840'),(15,3,N'South Jordan','UT','840'),(15,4,N'Eagle Mountain','UT','840'),
 (16,1,N'Meridian','ID','836'),(16,2,N'Nampa','ID','836'),(16,3,N'Eagle','ID','836'),(16,4,N'Kuna','ID','836'),
 (17,1,N'Fishers','IN','460'),(17,2,N'Carmel','IN','460'),(17,3,N'Westfield','IN','460'),(17,4,N'Noblesville','IN','460'),
 (18,1,N'Dublin','OH','430'),(18,2,N'Delaware','OH','430'),(18,3,N'Powell','OH','430'),(18,4,N'Hilliard','OH','430'),
 (19,1,N'Overland Park','KS','662'),(19,2,N'Lee''s Summit','MO','640'),(19,3,N'Olathe','KS','660'),(19,4,N'Liberty','MO','640'),
 (20,1,N'Edmond','OK','730'),(20,2,N'Norman','OK','730'),(20,3,N'Moore','OK','731'),(20,4,N'Yukon','OK','730');
GO

/* ------------------------------ Word lists --------------------------------- */
CREATE TABLE gen.FirstName (ID int IDENTITY(1,1) PRIMARY KEY, Name nvarchar(30) NOT NULL);
INSERT gen.FirstName (Name) VALUES
 (N'James'),(N'Mary'),(N'Michael'),(N'Patricia'),(N'Robert'),(N'Jennifer'),(N'John'),(N'Linda'),(N'David'),(N'Elizabeth'),
 (N'William'),(N'Barbara'),(N'Richard'),(N'Susan'),(N'Joseph'),(N'Jessica'),(N'Thomas'),(N'Sarah'),(N'Christopher'),(N'Karen'),
 (N'Daniel'),(N'Lisa'),(N'Matthew'),(N'Nancy'),(N'Anthony'),(N'Betty'),(N'Mark'),(N'Sandra'),(N'Donald'),(N'Margaret'),
 (N'Steven'),(N'Ashley'),(N'Andrew'),(N'Kimberly'),(N'Paul'),(N'Emily'),(N'Joshua'),(N'Donna'),(N'Kenneth'),(N'Michelle'),
 (N'Kevin'),(N'Carol'),(N'Brian'),(N'Amanda'),(N'George'),(N'Melissa'),(N'Timothy'),(N'Deborah'),(N'Ronald'),(N'Stephanie'),
 (N'Jason'),(N'Rebecca'),(N'Edward'),(N'Sharon'),(N'Jeffrey'),(N'Laura'),(N'Ryan'),(N'Cynthia'),(N'Jacob'),(N'Amy'),
 (N'Gary'),(N'Kathleen'),(N'Nicholas'),(N'Angela'),(N'Eric'),(N'Shirley'),(N'Jonathan'),(N'Brenda'),(N'Stephen'),(N'Emma'),
 (N'Larry'),(N'Anna'),(N'Justin'),(N'Pamela'),(N'Scott'),(N'Nicole'),(N'Brandon'),(N'Samantha'),(N'Benjamin'),(N'Katherine'),
 (N'Samuel'),(N'Christine'),(N'Gregory'),(N'Helen'),(N'Alexander'),(N'Debra'),(N'Patrick'),(N'Rachel'),(N'Frank'),(N'Carolyn'),
 (N'Raymond'),(N'Janet'),(N'Jack'),(N'Maria'),(N'Dennis'),(N'Olivia'),(N'Jerry'),(N'Heather'),(N'Tyler'),(N'Diane'),
 (N'Aaron'),(N'Julie'),(N'Jose'),(N'Joyce'),(N'Adam'),(N'Victoria'),(N'Nathan'),(N'Ruth'),(N'Henry'),(N'Virginia'),
 (N'Zachary'),(N'Lauren'),(N'Douglas'),(N'Kelly'),(N'Peter'),(N'Christina'),(N'Kyle'),(N'Joan'),(N'Noah'),(N'Evelyn'),
 (N'Ethan'),(N'Judith'),(N'Jeremy'),(N'Megan'),(N'Walter'),(N'Andrea'),(N'Christian'),(N'Cheryl'),(N'Keith'),(N'Hannah'),
 (N'Priya'),(N'Wei'),(N'Mohammed'),(N'Aisha'),(N'Carlos'),(N'Sofia'),(N'Diego'),(N'Mei'),(N'Arjun'),(N'Fatima'),
 (N'Luis'),(N'Ana'),(N'Hiroshi'),(N'Yuki'),(N'Omar'),(N'Leila'),(N'Andre'),(N'Jamal'),(N'Keisha'),(N'Malik'),
 (N'Rosa'),(N'Miguel'),(N'Elena'),(N'Dmitri'),(N'Nadia'),(N'Kwame'),(N'Amara'),(N'Ravi'),(N'Anjali'),(N'Linh'),
 (N'Javier'),(N'Camila'),(N'Mateo'),(N'Valentina'),(N'Hassan'),(N'Zainab'),(N'Jin'),(N'Hana'),(N'Gabriel'),(N'Grace'),
 (N'Logan'),(N'Amber'),(N'Elijah'),(N'Isabella'),(N'Mason'),(N'Brittany'),(N'Dylan'),(N'Madison'),(N'Jordan'),(N'Abigail');

CREATE TABLE gen.LastName (ID int IDENTITY(1,1) PRIMARY KEY, Name nvarchar(30) NOT NULL);
INSERT gen.LastName (Name) VALUES
 (N'Smith'),(N'Johnson'),(N'Williams'),(N'Brown'),(N'Jones'),(N'Garcia'),(N'Miller'),(N'Davis'),(N'Rodriguez'),(N'Martinez'),
 (N'Hernandez'),(N'Lopez'),(N'Gonzalez'),(N'Wilson'),(N'Anderson'),(N'Thomas'),(N'Taylor'),(N'Moore'),(N'Jackson'),(N'Martin'),
 (N'Lee'),(N'Perez'),(N'Thompson'),(N'White'),(N'Harris'),(N'Sanchez'),(N'Clark'),(N'Ramirez'),(N'Lewis'),(N'Robinson'),
 (N'Walker'),(N'Young'),(N'Allen'),(N'King'),(N'Wright'),(N'Scott'),(N'Torres'),(N'Nguyen'),(N'Hill'),(N'Flores'),
 (N'Green'),(N'Adams'),(N'Nelson'),(N'Baker'),(N'Hall'),(N'Rivera'),(N'Campbell'),(N'Mitchell'),(N'Carter'),(N'Roberts'),
 (N'Gomez'),(N'Phillips'),(N'Evans'),(N'Turner'),(N'Diaz'),(N'Parker'),(N'Cruz'),(N'Edwards'),(N'Collins'),(N'Reyes'),
 (N'Stewart'),(N'Morris'),(N'Morales'),(N'Murphy'),(N'Cook'),(N'Rogers'),(N'Gutierrez'),(N'Ortiz'),(N'Morgan'),(N'Cooper'),
 (N'Peterson'),(N'Bailey'),(N'Reed'),(N'Kelly'),(N'Howard'),(N'Ramos'),(N'Kim'),(N'Cox'),(N'Ward'),(N'Richardson'),
 (N'Watson'),(N'Brooks'),(N'Chavez'),(N'Wood'),(N'James'),(N'Bennett'),(N'Gray'),(N'Mendoza'),(N'Ruiz'),(N'Hughes'),
 (N'Price'),(N'Alvarez'),(N'Castillo'),(N'Sanders'),(N'Patel'),(N'Myers'),(N'Long'),(N'Ross'),(N'Foster'),(N'Jimenez'),
 (N'Powell'),(N'Jenkins'),(N'Perry'),(N'Russell'),(N'Sullivan'),(N'Bell'),(N'Coleman'),(N'Butler'),(N'Henderson'),(N'Barnes'),
 (N'Fisher'),(N'Vasquez'),(N'Simmons'),(N'Romero'),(N'Jordan'),(N'Patterson'),(N'Alexander'),(N'Hamilton'),(N'Graham'),(N'Reynolds'),
 (N'Griffin'),(N'Wallace'),(N'Moreno'),(N'West'),(N'Cole'),(N'Hayes'),(N'Bryant'),(N'Herrera'),(N'Gibson'),(N'Ellis'),
 (N'Tran'),(N'Medina'),(N'Aguilar'),(N'Stevens'),(N'Murray'),(N'Ford'),(N'Castro'),(N'Marshall'),(N'Owens'),(N'Harrison'),
 (N'Fernandez'),(N'Woods'),(N'Washington'),(N'Kennedy'),(N'Wells'),(N'Vargas'),(N'Henry'),(N'Chen'),(N'Freeman'),(N'Webb'),
 (N'Tucker'),(N'Guzman'),(N'Burns'),(N'Crawford'),(N'Olson'),(N'Simpson'),(N'Porter'),(N'Hunter'),(N'Gordon'),(N'Mendez'),
 (N'Silva'),(N'Shaw'),(N'Snyder'),(N'Mason'),(N'Dixon'),(N'Munoz'),(N'Hunt'),(N'Hicks'),(N'Holmes'),(N'Palmer'),
 (N'Shah'),(N'Singh'),(N'Wang'),(N'Zhang'),(N'Liu'),(N'Park'),(N'Khan'),(N'Ali'),(N'Okafor'),(N'Mensah'),
 (N'Haddad'),(N'Nakamura'),(N'Tanaka'),(N'Ivanov'),(N'Kowalski'),(N'Novak'),(N'Rossi'),(N'Costa'),(N'Pereira'),(N'Santos');

CREATE TABLE gen.StreetName (ID int IDENTITY(1,1) PRIMARY KEY, Name nvarchar(30) NOT NULL);
INSERT gen.StreetName (Name) VALUES
 (N'Amber Sky'),(N'Bluebell'),(N'Cedar Bluff'),(N'Copper Ridge'),(N'Dove Hollow'),(N'Eagle Crest'),(N'Fernwood'),(N'Golden Meadow'),
 (N'Harvest Moon'),(N'Hidden Spring'),(N'Indigo Trail'),(N'Juniper Bend'),(N'Kestrel'),(N'Lantern Light'),(N'Live Oak'),(N'Maple Leaf'),
 (N'Misty Glen'),(N'Morning Dew'),(N'North Star'),(N'Oak Shadow'),(N'Painted Sky'),(N'Pebble Creek'),(N'Prairie Rose'),(N'Quail Run'),
 (N'Rain Lily'),(N'Red Fox'),(N'Ridge Top'),(N'River Birch'),(N'Rolling Hills'),(N'Saddle Brook'),(N'Sage Brush'),(N'Silver Leaf'),
 (N'Sky Harbor'),(N'Spring Valley'),(N'Stone Gate'),(N'Summer Breeze'),(N'Sun Dance'),(N'Thistle Down'),(N'Timber Wolf'),(N'Twin Creeks'),
 (N'Valley View'),(N'Whispering Pines'),(N'Wild Iris'),(N'Willow Bend'),(N'Windy Hill'),(N'Winter Wheat'),(N'Yellow Pine'),(N'Autumn Ridge'),
 (N'Blue Heron'),(N'Canyon Creek'),(N'Deer Path'),(N'Falcon Ridge'),(N'Garden Gate'),(N'Hawk Hollow'),(N'Ivy Glen'),(N'Lark Meadow'),
 (N'Mesa Verde'),(N'Orchard Hill'),(N'Primrose'),(N'Sandpiper');

CREATE TABLE gen.CommunityWordA (WordID int IDENTITY(1,1) PRIMARY KEY, Word nvarchar(20) NOT NULL);
INSERT gen.CommunityWordA (Word) VALUES
 (N'Willow'),(N'Cypress'),(N'Stone'),(N'Cedar'),(N'Maple'),(N'Briar'),(N'Fox'),(N'Eagle'),(N'Heron'),(N'Laurel'),
 (N'Magnolia'),(N'Sage'),(N'Silver'),(N'Copper'),(N'Amber'),(N'Juniper'),(N'Hawthorne'),(N'Meadow'),(N'Prairie'),(N'Timber'),
 (N'Aspen'),(N'Bluff'),(N'Canyon'),(N'Harbor'),(N'Highland'),(N'Lake'),(N'Mill'),(N'Oak'),(N'Pine'),(N'River'),
 (N'Saddle'),(N'Shadow'),(N'Spring'),(N'Sun'),(N'Thistle'),(N'Trail'),(N'Wind'),(N'Wild'),(N'Hidden'),(N'Grand');

CREATE TABLE gen.CommunityWordB (WordID int IDENTITY(1,1) PRIMARY KEY, Word nvarchar(20) NOT NULL);
INSERT gen.CommunityWordB (Word) VALUES
 (N'Creek'),(N'Ridge'),(N'Crossing'),(N'Hollow'),(N'Park'),(N'Trails'),(N'Landing'),(N'Estates'),(N'Reserve'),(N'Point'),
 (N'Meadows'),(N'Bend'),(N'Springs'),(N'Village'),(N'Heights'),(N'Farms'),(N'Grove'),(N'Preserve'),(N'Commons'),(N'Vista');

CREATE TABLE gen.VendorPrefix (ID int IDENTITY(1,1) PRIMARY KEY, Word nvarchar(20) NOT NULL);
INSERT gen.VendorPrefix (Word) VALUES
 (N'Apex'),(N'Summit'),(N'Keystone'),(N'Lone Pine'),(N'BlueLine'),(N'TrueLevel'),(N'Ironwood'),(N'Redstone'),(N'Pioneer'),(N'Heritage'),
 (N'Precision'),(N'Allied'),(N'Cornerstone'),(N'Frontier'),(N'Granite'),(N'Liberty'),(N'Meridian'),(N'NorthPoint'),(N'Pinnacle'),(N'Prairie'),
 (N'Reliable'),(N'Sterling'),(N'Superior'),(N'Tri-County'),(N'Vanguard'),(N'Western'),(N'Evergreen'),(N'Benchmark'),(N'Crestview'),(N'Bluestem');

CREATE TABLE gen.VendorTradeWord (ID int IDENTITY(1,1) PRIMARY KEY, CostCode char(4) NOT NULL, Word nvarchar(40) NOT NULL);
INSERT gen.VendorTradeWord (CostCode, Word) VALUES
 ('3000',N'Concrete'),('3000',N'Foundations'),('3000',N'Excavation & Concrete'),('3000',N'Site Works'),
 ('4000',N'Framing'),('4000',N'Framers'),('4000',N'Structural Framing'),('4000',N'Carpentry'),
 ('5000',N'Roofing'),('5000',N'Exteriors'),('5000',N'Roofing & Siding'),('5000',N'Masonry & Stone'),
 ('6000',N'Plumbing'),('6000',N'Electric'),('6000',N'Mechanical'),('6000',N'HVAC & Plumbing'),
 ('7000',N'Drywall'),('7000',N'Interiors'),('7000',N'Flooring'),('7000',N'Paint & Finish'),
 ('8000',N'Design Installations'),('8000',N'Custom Interiors'),('8000',N'Home Technologies'),('8000',N'Outdoor Living');
GO

/* Product-series parameters (Jan-2020 national dollars; regional and market
   indexes are applied on top). */
CREATE TABLE gen.SeriesProfile (
    Series            varchar(20) NOT NULL CONSTRAINT PK_SeriesProfile PRIMARY KEY,
    PricePerSqFt      float NOT NULL,
    CostPerSqFt       float NOT NULL,   -- vertical construction cost (excludes land and permits)
    BuildFactor       float NOT NULL,   -- schedule length relative to a Classic home
    BuyerOptionsMin   tinyint NOT NULL,
    BuyerOptionsMax   tinyint NOT NULL,
    OptionPriceFactor float NOT NULL,   -- bigger homes = bigger rooms = pricier upgrades
    LotSizeMin        int NOT NULL,
    LotSizeMax        int NOT NULL
);
INSERT gen.SeriesProfile VALUES
 ('Townhome', 150, 85, 0.95, 3,  6, 1.10,  1800,  3200),
 ('Classic',  135, 78, 1.00, 4,  9, 1.30,  6000, 10000),
 ('Signature',140, 83, 1.10, 5, 11, 1.45,  7500, 12500),
 ('Estate',   165, 99, 1.30, 7, 15, 1.70, 14000, 30000),
 ('Villa',    155, 87, 0.97, 4,  8, 1.25,  5000,  8000);
GO

/* Quick sanity output */
SELECT 'Numbers' AS Item, COUNT(*) AS Rows FROM gen.Numbers
UNION ALL SELECT 'MarketMonth', COUNT(*) FROM gen.MarketMonth
UNION ALL SELECT 'DivisionProfile', COUNT(*) FROM gen.DivisionProfile
UNION ALL SELECT 'Communities planned', SUM(CommunityCount) FROM gen.DivisionProfile
UNION ALL SELECT 'FirstName', COUNT(*) FROM gen.FirstName
UNION ALL SELECT 'LastName', COUNT(*) FROM gen.LastName;
SELECT CAST(gen.fn_Rand(20261201, 1, 1) AS decimal(12,10)) AS Rand_1_1, CAST(gen.fn_Rand(20261201, 1, 2) AS decimal(12,10)) AS Rand_1_2,
       CAST(gen.fn_RandNormal(20261201, 1, 1) AS decimal(12,6)) AS Normal_1_1;
GO
